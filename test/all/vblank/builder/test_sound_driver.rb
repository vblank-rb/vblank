# frozen_string_literal: true

require "test_helper"

# A game describes how its original's sound driver keeps time once, for every song and sound effect
# (`sound_driver`). What it names is refused here where it cannot be played; where each request is heard is
# the sound program's (test/all/vblank/builder/test_sound_driver_moments.rb).
class TestSoundDriver < Minitest::Test
  Score = VBlank::Audio::Score

  WAKES = Rational(8000, 0x60)

  private def notes = [Score::Note.new(at: 0, key: :A5), Score::Note.new(at: 3, key: :E5), Score::Note.new(at: 5, key: :A5)]

  private def tune = Score.new(tempo: 150, length: 96, parts: [Score::Part.new(plays: :noise, notes: [Score::Note.new(at: 0, key: :C4)])])

  # An effect of 50 ticks a second (tempo 125, 24 ticks a beat), or as +settings+ say.
  private def chime(**settings) = Score.new(tempo: 125, plays_once: true, parts: [Score::Part.new(notes: notes)], **settings)

  # The ArgumentError a game on the driver's +wakes+ with sound effects +effects+ raises as it is written.
  private def refusal(effects, wakes: WAKES)
    assert_raises(ArgumentError) do
      Builder.new.instance_eval do
        enable_sound
        sound_driver interrupts_per_second: wakes
        sound_effects :sfx, effects
      end
    end
  end

  def test_the_driver_is_described_once
    error = assert_raises(ArgumentError) do
      Builder.new.instance_eval do
        sound_driver interrupts_per_second: WAKES
        sound_driver interrupts_per_second: WAKES
      end
    end
    assert_match(/once/, error.message)
  end

  def test_the_driver_is_described_before_the_sound
    chime = Score.new(parts: [Score::Part.new(notes: notes)], plays_once: true)
    error = assert_raises(ArgumentError) do
      Builder.new.instance_eval do
        enable_sound
        sound_effects :sfx, { chime: chime }
        sound_driver interrupts_per_second: WAKES
      end
    end
    assert_match(/before/, error.message)
  end

  def test_what_the_driver_does_on_its_wakes_needs_the_wakes
    error = assert_raises(ArgumentError) { VBlank::Audio::SoundDriver.new(effects_start: :on_next_tick) }

    assert_match(/interrupts_per_second/, error.message)
  end

  def test_an_unknown_start_is_refused
    error = assert_raises(ArgumentError) { VBlank::Audio::SoundDriver.new(interrupts_per_second: WAKES, effects_start: :later) }

    assert_match(/on_next_tick/, error.message)
  end

  def test_a_tick_count_of_a_whole_tick_is_refused
    error = assert_raises(ArgumentError) { VBlank::Audio::SoundDriver.new(interrupts_per_second: WAKES, tick_count_at_song_start: 1) }

    assert_match(/from 0 up to 1/, error.message)
  end

  def test_a_timer_of_no_rate_is_refused
    error = assert_raises(ArgumentError) { VBlank::Audio::SoundDriver.new(interrupts_per_second: 0) }

    assert_match(/above nought/, error.message)
  end

  # Moments are exact, so a rate or a first wake with a decimal point, which is not, is refused.
  def test_a_timer_or_first_wake_with_a_decimal_point_is_refused
    rate = assert_raises(ArgumentError) { VBlank::Audio::SoundDriver.new(interrupts_per_second: 83.33) }
    first = assert_raises(ArgumentError) { VBlank::Audio::SoundDriver.new(interrupts_per_second: WAKES, first_wake_at: 0.5) }

    assert_match(/8000 \/ 96r/, rate.message)
    assert_match(/1 \/ 2r/, first.message)
  end

  # The tempo count adds its step on each wake, so an effect cannot tick more often than the driver wakes.
  def test_an_effect_ticking_faster_than_the_wakes_is_refused
    assert_match(/cannot tick as often/, refusal({ chime: chime }, wakes: 30).message)
  end

  # A tick on every wake is what a sound driver does, and the sound page allows it: an effect
  # ticking at exactly the wake rate builds.
  def test_an_effect_ticking_at_the_wake_rate_is_allowed
    Builder.new.instance_eval do
      enable_sound
      sound_driver interrupts_per_second: 50
      part = Score::Part.new(notes: [Score::Note.new(at: 0, key: :A5)])
      sound_effects :sfx, { chime: Score.new(tempo: 125, plays_once: true, parts: [part]) }
    end
  end

  # A song's ticks are walked on the wakes too, so a song cannot tick more often than the
  # driver wakes.
  # A tempo change inside the song counts, and a tick rate equal to the wakes is allowed.
  def test_a_song_ticking_faster_than_the_wakes_is_refused
    song_on = lambda do |wakes, song|
      Builder.new.instance_eval do
        enable_sound
        sound_driver interrupts_per_second: wakes
        songs :music, { tune: song }
      end
    end
    error = assert_raises(ArgumentError) { song_on.call(30, tune) }

    assert_match(/Song :tune of :music ticks 60 times a second.*wakes 30 times a second/m, error.message)
    assert_match(/interrupts_per_second/, error.message)
    assert_raises(ArgumentError) { song_on.call(WAKES, Score.new(tempo: [[0, 100], [8, 300]], length: 96, parts: tune.parts)) }
    song_on.call(60, tune)
    song_on.call(WAKES, tune)
  end

  # The driver keeps one tempo count for its effects.
  def test_the_effects_tick_at_one_rate
    assert_match(/ticks at one rate/, refusal({ a: chime, b: chime(tempo: 150) }).message)
  end

  def test_an_effect_whose_tempo_changes_is_refused_on_the_timer
    assert_match(/tempo that changes/, refusal({ chime: chime(tempo: [[0, 125], [3, 150]]) }).message)
  end

  def test_an_effect_on_the_timer_cannot_start_this_frame
    effect = chime
    error = assert_raises(ArgumentError) do
      Builder.new.instance_eval do
        enable_sound
        sound_driver interrupts_per_second: WAKES
        sound_effects(:sfx, { a: effect }).play(:a, this_frame: true)
      end
    end
    assert_match(/next wake/, error.message)
  end

  def test_a_row_is_a_number_from_nought_and_not_this_frame_too
    chime = Score.new(parts: [Score::Part.new(notes: notes)], plays_once: true)
    [[-1, false], [2, true]].each do |row, this_frame|
      error = assert_raises(ArgumentError) do
        Builder.new.instance_eval do
          enable_sound
          list = sound_effects :sfx, { chime: chime }
          list.play :chime, sent_after_rows: row, this_frame: this_frame
        end
      end
      assert_match(/sent_after_rows/, error.message)
    end
  end

  # Row 0 is the first row of the vertical blank, as good a row as any other.
  def test_a_request_at_row_nought_builds_a_tree_any_build_can_take
    chime = Score.new(parts: [Score::Part.new(notes: notes)], plays_once: true)
    tunes = [tune]
    b = Builder.new
    b.instance_eval do
      enable_sound
      sound_driver interrupts_per_second: WAKES
      list = sound_effects :sfx, { chime: chime }
      music = songs :music, tunes
      list.play :chime, sent_after_rows: 0
      music.play 0, sent_after_rows: 0
    end
    b.finalize_program

    VBlank::IR::Verifier.verify!(b.program)
  end

  def test_a_music_fade_at_a_row_is_refused
    error = assert_raises(ArgumentError) do
      Builder.new.instance_eval do
        enable_sound
        fade_music_out frames: 30, sent_after_rows: 10
      end
    end
    assert_match(/one frame/, error.message)
  end
end
