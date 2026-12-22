# frozen_string_literal: true

require "test_helper"

# A note that falls in loudness by a set number of attenuation steps every tick (`fall:` on a Score::Note), as
# a retail sound driver lets a note decay or release. It costs a song one note, where one note for each tick of
# the fall costs a note for every step. The interpreter holds the fall in the voice entry of its sound log
# (IR::Tunes.voice_entry), and Audio::NoteFall says where the voice is after each frame. The Genesis plays it:
# test/lowering/genesis/vblank/ir/backends/genesis/test_genesis_song_falls.rb.
class TestNoteFall < Minitest::Test
  Score = VBlank::Audio::Score
  NoteFall = VBlank::Audio::NoteFall

  # 54 ticks a second, so a tick is 10/9 of a frame.
  TEMPO = 3240

  private def score(note, plays: nil)
    Score.new(tempo: TEMPO, ticks_per_beat: 1, length: 20, plays_once: true,
              parts: [Score::Part.new(notes: [note], plays: plays)])
  end

  private def note(**said) = Score::Note.new(at: 0, key: :A4, volume: 15, **said)

  private def fall_of(song) = song[:voices].first.events.first[VBlank::Audio::Music::Part::FALL_SLOT]

  private def game_of(song)
    b = VBlank::Builder.new
    b.instance_eval do
      screen :bitmap
      enable_sound
      music = songs :music, [song]
      game_loop do
        music.play 0
        wait_vblank
      end
    end
    b.finalize_program
    b.program
  end

  def test_a_note_carries_its_fall_in_256ths_of_a_frame
    fall = fall_of(score(note(fall: { steps: 4, every: 1 })).to_song)

    assert_equal 4, fall.steps
    assert_equal 284, fall.every # 10/9 of a frame
    assert_equal 284, fall.after # the first drop is one every in
  end

  def test_the_first_drop_can_come_later
    fall = fall_of(score(note(fall: { steps: 2, every: 1, after: 3 })).to_song)

    assert_equal 853, fall.after # 30/9 of a frame
    assert_equal 284, fall.every
  end

  def test_a_note_that_falls_logs_its_fall_with_its_voice
    song = score(note(fall: { steps: 4, every: 1 }))
    audio = Reference.new.run(game_of(song), frames: 6).audio
    voice = audio.find { |entry| entry.first == :voice && entry[3].positive? }

    assert_equal fall_of(song.to_song), voice[10]
  end

  def test_a_note_that_does_not_fall_logs_the_voice_entry_it_always_did
    voice = Reference.new.run(game_of(score(note)), frames: 6).audio.find { |entry| entry.first == :voice && entry[3].positive? }

    assert_equal 5, voice.size
  end

  # A note struck at attenuation 0 that drops 4 every tick of 10/9 of a frame: the drop that is due at 10/9
  # of a frame is the one nearest frame 1, the next at 20/9 is frame 2, then 30/9 (frame 3), 40/9 (frame 4).
  def test_the_attenuation_each_frame_after_the_strike
    fall = fall_of(score(note(fall: { steps: 4, every: 1 })).to_song)

    assert_equal [0, 4, 8, 12, 15, 15], (0..5).map { |frames| fall.attenuation_at(0, frames) }
  end

  def test_a_fall_waits_before_its_first_drop
    fall = fall_of(score(note(fall: { steps: 1, every: 1, after: 3 })).to_song)

    assert_equal [0, 0, 0, 1, 2, 2, 3], (0..6).map { |frames| fall.attenuation_at(0, frames) }
  end

  # A wake of 3/5 of a frame, and drops due at 1, 2 and 3 frames: the wakes nearest are 2 (6/5 of a
  # frame), 3 (9/5) and 5 (3).
  def test_on_a_sound_timer_each_step_is_on_the_wake_nearest_its_time
    fall = NoteFall.new(steps: 4, after: 256, every: 256)

    assert_equal [0, 0, 4, 8, 8, 12], (0..5).map { |wakes| fall.attenuation_after_wakes(0, wakes, Rational(3, 5)) }
  end

  # A drop due at a frame and a half, half way between two wakes a frame apart.
  def test_a_step_half_way_between_two_wakes_is_on_the_earlier
    fall = NoteFall.new(steps: 4, after: 384, every: 256)

    assert_equal [0, 4], (0..1).map { |wakes| fall.attenuation_after_wakes(0, wakes, 1r) }
  end

  def test_at_a_wake_a_frame_the_wakes_are_the_frames
    fall = NoteFall.new(steps: 1, after: 853, every: 569)

    assert_equal((0..40).map { |frames| fall.attenuation_at(3, frames) }, (0..40).map { |wakes| fall.attenuation_after_wakes(3, wakes, 1r) })
  end

  # A player that takes a wake at a time off a wait, keeping what is short of a 256th, stands where
  # the rule does after any number of wakes: no step is lost or moved by rounding.
  def test_a_wake_counted_in_whole_numbers_does_not_drift
    frames = Rational(715_909, 1_194_720)
    count = NoteFall.wake_count(frames)
    wait = -count.half_whole
    under = count.half_part

    1000.times do |wakes|
      assert_equal(-((wakes * frames) + (frames / 2)) * 256, wait - Rational(under, count.parts), "after #{wakes} wakes")
      under += count.part
      if under >= count.parts
        under -= count.parts
        wait -= 1
      end
      wait -= count.whole
    end
  end

  # The wake of a timer at 997/7 or 2997/50 wakes a second on the Genesis, in 60ths of a second:
  # the driver's wake is a whole number of 65535ths of a screen line there, so the fraction of a
  # 256th it takes needs more than 32 bits. A player adds a part and what is left over before it
  # compares them, so both together must stay inside 32 bits, and each wake stays within 2**-31
  # of a 256th of the exact one.
  def test_a_wake_whose_exact_count_does_not_fit_is_counted_by_the_nearest_that_does
    [Rational(6_588_157_584, 15_639_032_105), Rational(15_654_687_024, 15_639_032_105)].each do |frames|
      count = NoteFall.wake_count(frames)
      counted = count.whole + Rational(count.part, count.parts)
      half = count.half_whole + Rational(count.half_part, count.parts)

      assert_operator count.part + (count.parts - 1), :<, 2**32, "a part and what is left over fit for #{frames}"
      assert_operator count.half_part, :<, count.parts
      assert_operator (counted - (frames * 256)).abs, :<=, Rational(1, 2**31), "the wake of #{frames}"
      assert_equal counted, half * 2
    end
  end

  def test_a_fall_starts_from_the_attenuation_the_note_was_struck_at
    fall = NoteFall.new(steps: 4, after: 256, every: 256)

    assert_equal [3, 7, 11, 15], (0..3).map { |frames| fall.attenuation_at(3, frames) }
  end

  def test_a_fall_that_drops_to_silence_stays_there
    fall = NoteFall.new(steps: 15, after: 0, every: 256)

    assert_equal 15, fall.attenuation_at(0, 0)
    assert_equal 15, fall.attenuation_at(0, 9)
  end

  def test_a_fall_on_the_noise_voice_is_taken
    assert_equal 4, fall_of(score(note(fall: { steps: 4, every: 1 }), plays: :noise).to_song).steps
  end

  def test_steps_must_be_one_to_fifteen
    [0, 16, 2.5, nil].each do |steps|
      error = assert_raises(ArgumentError) { score(note(fall: { steps: steps, every: 1 })).to_song }

      assert_match(/steps/, error.message)
    end
  end

  def test_a_fall_needs_its_steps_and_its_every
    assert_raises(ArgumentError) { score(note(fall: { steps: 4 })).to_song }
    assert_raises(ArgumentError) { score(note(fall: 4)).to_song }
  end

  def test_a_fall_cannot_come_with_a_fade
    error = assert_raises(ArgumentError) { score(note(fall: { steps: 4, every: 1 }, decay: :slow)).to_song }

    assert_match(/fall/, error.message)
    assert_match(/decay/, error.message)
  end

  def test_the_wave_voice_cannot_fall
    error = assert_raises(ArgumentError) { score(note(fall: { steps: 4, every: 1 }), plays: :sine).to_song }

    assert_match(/square and noise/, error.message)
  end

  # A tick is 10/9 of a frame, so a note struck on tick 4 (frame 4.44, struck on frame 4) or tick 5 (frame 5.56, struck on
  # frame 6) is a little off its exact time, and every drop lands on the frame of the tick it falls on, as a note struck
  # there would be: counted from the note's exact time, not from the frame it rounded to.
  def test_each_drop_lands_on_the_frame_its_tick_does_where_the_note_is_struck_off_its_exact_time
    timing = Score::Timing.new(Score.new(tempo: TEMPO, ticks_per_beat: 1, parts: []))
    [4, 5, 7].each do |tick|
      song = Score.new(tempo: TEMPO, ticks_per_beat: 1, length: 40, plays_once: true,
                       parts: [Score::Part.new(notes: [Score::Note.new(at: tick, key: :A4, volume: 15, fall: { steps: 4, every: 1 })])])
      fall = fall_of(song.to_song)
      struck = timing.at(tick)
      wanted = (1..3).map { |drop| timing.at(tick + drop) - struck }
      heard = (1..3).map { |drop| (0..10).find { |frames| fall.attenuation_at(0, frames) >= 4 * drop } }

      assert_equal wanted, heard, "a note struck on tick #{tick}"
    end
  end

  def test_a_wait_too_long_for_a_player_is_refused
    error = assert_raises(ArgumentError) { score(note(fall: { steps: 4, every: 400 })).to_song }

    assert_match(/frames/, error.message)
  end

  # What a player that counts the ticks as written holds a note to (the Genesis's checked run):
  # the interpreter's frames, at tempos where a tick is longer and shorter than a frame, agree
  # with it, and a fall a tick early or late, a step short or 5% fast does not.
  [30, 54, 60, 100, 130, 140].each do |ticks_a_second|
    define_method(:"test_counted_in_ticks_at_#{ticks_a_second}_a_second_a_wrong_fall_is_told_apart") do
      frames_per_tick = Rational(60, ticks_a_second)
      fall = NoteFall.in_frames({ steps: 1, every: 7, after: 9 }, at: 0, timing: timing_at(ticks_a_second), where: "a note")
      ticks = 0..120
      right = ticks.map { |tick| fall.attenuation_at_tick(0, tick) }

      # The interpreter makes each drop on the frame the drop's tick comes on.
      (1..15).each do |drop|
        frame = (0..).find { |at| fall.attenuation_at(0, at) >= drop }

        assert_in_delta((9 + ((drop - 1) * 7)) * frames_per_tick, frame, 1, "drop #{drop}")
      end
      counted = ->(tick) { fall.attenuation_at_tick(0, tick) }
      wrong = { "a tick early" => ->(tick) { counted.call(tick + 1) }, "a tick late" => ->(tick) { counted.call(tick - 1) },
                "a step short" => ->(tick) { [counted.call(tick) - 1, 0].max }, "5% fast" => ->(tick) { counted.call((tick * 21) / 20) } }
      wrong.each { |name, played| refute_equal right, ticks.map(&played), name }
    end
  end

  # The timing of a Score at +ticks_a_second+ laid out a tick a frame, as its falls are timed.
  private def timing_at(ticks_a_second)
    Score::Timing.new(Score.new(tempo: ticks_a_second * 60, ticks_per_beat: 1, parts: [Score::Part.new(notes: [])]).one_tick_a_frame).falls
  end

  def test_a_float_tempo_is_one_fraction_to_every_reader
    score = Score.new(tempo: 204.8, ticks_per_beat: 24, parts: [Score::Part.new(notes: [])])

    assert_equal Rational(375, 512), Score::Timing.new(score).exactly_at(1)
  end
end
