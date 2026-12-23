# frozen_string_literal: true

require "test_helper"
require "sound_moments_game"

# `this_frame: true` on a sound driver's timer: the request is stamped at the moment of the call,
# and the first of the timer's wakes after that moment takes it up. A request the pass sent with no
# `this_frame:` is still stamped at the blank that ends the pass.
class TestSoundThisFrameOnTheTimer < Minitest::Test
  Reference = VBlank::IR::Backends::Reference
  Score = VBlank::Audio::Score

  # More than four wakes a frame, with no wake on any blank the tests ask at.
  FASTER = Rational(30, 7)

  # The loop's pass whose count is 3 starts at the fourth blank (SoundMomentsGame).
  ASKING_PASS = 3
  STARTS_AT = ASKING_PASS + 1
  JUST_IN = STARTS_AT + Rational(1, 1000) # past the wake on the blank that starts the pass

  private def effect
    Score.new(tempo: 125, ticks_per_beat: 24, length: 2, plays_once: true,
              parts: [Score::Part.new(plays: :noise, notes: [Score::Note.new(at: 0, key: :A5, length: 1)])])
  end

  # A game on a timer of +wakes+ wakes a frame that does, in the pass whose count is ASKING_PASS,
  # what +asks+ names in order. :plain and :now are the one effect without and with `this_frame:`,
  # :bell another, sent plainly, and :bell_at_row the same sent at a row; :song and :plain_song
  # the tune with and without it; :stop and :quieter the music stopped and its volume turned
  # down. :quieter_before turns it down a pass earlier.
  private def program(asks, wakes:, **driver)
    console = VBlank::Console.described(:ps1)
    rate = Rational(console.cycles_a_second, console.cycles_a_frame) * wakes
    tune = SoundMomentsGame.tune
    sounds = { chime: effect, bell: effect }
    builder = VBlank::Builder.new(options: VBlank::Cartridge::Options.new(console: :ps1))
    builder.instance_eval do
      enable_sound
      sound_driver interrupts_per_second: rate, **driver
      music = songs :music, [tune]
      sfx = sound_effects :sfx, sounds
      count = var(:count, 0)
      game_loop do
        music_volume 40 if asks.include?(:quieter_before) && count == ASKING_PASS - 1
        asks.each do |ask|
          music.play 0, this_frame: true if ask == :song && count == ASKING_PASS
          music.play 0 if ask == :plain_song && count == ASKING_PASS
          stop_music if ask == :stop && count == ASKING_PASS
          music_volume 40 if ask == :quieter && count == ASKING_PASS
          sfx.play :chime if ask == :plain && count == ASKING_PASS
          sfx.play :chime, this_frame: true if ask == :now && count == ASKING_PASS
          sfx.play :bell if ask == :bell && count == ASKING_PASS
          sfx.play :bell, sent_after_rows: 0 if ask == :bell_at_row && count == ASKING_PASS
        end
        count = count + 1
        wait_vblank
      end
    end
    builder.finalize_program
    builder.program
  end

  # The wake and moment of each entry of kind +kind+, the calls made at +called+ (in frames).
  private def taken_up(program, kind, called: [])
    player = Reference.new.move_sound_calls(called).run(program, frames: 30)
    player.timed_audio.select { |timed| timed.entry.first == kind }.map { |timed| [timed.wake&.number, timed.moment] }
  end

  # The wake and moment of each note of the song.
  private def song_notes(program)
    Reference.new.run(program, frames: 30).timed_audio
             .select { |timed| timed.entry.first == :note && timed.entry[1].start_with?("music") }
             .map { |timed| [timed.wake&.number, timed.moment] }
  end

  # The number of the first timer wake at or after +frames+, and its moment.
  private def first_wake_after(program, frames)
    timeline = VBlank::IR::SoundTimeline.of(program)
    number = (1..).find { |n| timeline.timer_wake(n) >= timeline.blank(frames) }
    [number, timeline.timer_wake(number)]
  end

  # A console that starts the sound at the call takes the music volume set by then with it, so the
  # wakes after the call, in the pass still, play at that volume.
  def test_the_volume_a_call_was_made_with_stays_with_it
    %i[genesis gba dos].each do |name|
      console = VBlank::Console.described(name)
      rate = Rational(console.cycles_a_second, console.cycles_a_frame) * FASTER
      tune = SoundMomentsGame.tune(ticks_per_beat: 96)
      made = VBlank.game("VOLUME", consoles: [name]) do
        enable_sound
        sound_driver interrupts_per_second: rate
        music = songs :music, [tune]
        count = var(:count, 0)
        game_loop do
          music.play 0 if count == 1
          if count == 8
            music_volume 0
            music.play 0, this_frame: true
          end
          count += 1
          wait_vblank
        end
      end.program(console: name)
      called = 9 + Rational(1, 100)
      player = Reference.new.move_sound_calls([called]).run(made, frames: 20)
      after = player.timed_audio.select { |timed| timed.entry.first == :loudness && timed.moment > called * console.cycles_a_frame }

      refute_empty after, name.to_s
      assert_equal [0], after.map { |timed| timed.entry.last }.uniq, "#{name}: every loudness after the call"
    end
  end

  # Several wakes to a frame, so the wake that takes the call up is neither the one before the
  # call nor the one on the blank that ends the pass.
  def test_an_effect_is_taken_up_by_the_first_wake_after_the_call
    made = program(%i[now], wakes: FASTER)
    called = STARTS_AT + Rational(3, 5)

    assert_equal [first_wake_after(made, called)], taken_up(made, :sound_effect, called: [called])
  end

  # A song starts on a tick after the wake that takes it up, so it is held to calls around that
  # wake: one just before it starts as this call does, and one at its very moment, which a console
  # measures after the wake has run, starts later.
  def test_a_song_is_taken_up_by_the_first_wake_after_the_call
    made = program(%i[song], wakes: FASTER)
    called = STARTS_AT + Rational(3, 5)
    wake = first_wake_after(made, called).last / VBlank::Console.described(:ps1).cycles_a_frame
    heard = ->(at) { taken_up(made, :voice, called: [at]).first.first }

    assert_equal heard.call(wake - Rational(1, 1000)), heard.call(called), "the wake that takes it up is the one after the call"
    assert_operator heard.call(wake), :>, heard.call(called), "a call once that wake has run is heard later"
  end

  # The call comes in the third frame of a pass that goes on, at the rate the console's driver
  # wakes at.
  def test_a_call_frames_into_a_pass_is_taken_up_by_the_first_wake_after_it
    made = program(%i[now], wakes: 1)
    called = STARTS_AT + Rational(13, 5)

    assert_equal [first_wake_after(made, called)], taken_up(made, :sound_effect, called: [called])
  end

  # A call no checker measured is made at the blank that starts its pass.
  def test_a_call_with_no_moment_is_at_the_blank_that_starts_its_pass
    made = program(%i[now], wakes: FASTER)

    assert_equal [first_wake_after(made, STARTS_AT)], taken_up(made, :sound_effect)
  end

  # The wake on the blank a pass starts at has run before any of the pass's code, so it does not
  # take a call: the next one does, at the console's own rate of a wake a frame, as it takes a
  # plain request.
  def test_the_wake_on_the_blank_that_starts_the_pass_does_not_take_the_call
    %i[now plain].each do |ask|
      made = program([ask], wakes: 1)
      timeline = VBlank::IR::SoundTimeline.of(made)
      assert_equal timeline.blank(STARTS_AT), timeline.timer_wake(STARTS_AT - 1), "a wake on that blank"

      assert_equal [[STARTS_AT, timeline.blank(STARTS_AT + 1)]], taken_up(made, :sound_effect), ask.to_s
    end
  end

  # The call takes with it what its pass sent before it, in the order sent, so a stop before a
  # song does not end it.
  def test_a_stop_sent_before_the_call_is_heard_before_it
    at_each_rate do |wakes|
      stopped_first = program(%i[stop song], wakes: wakes)

      assert_equal song_notes(program(%i[song], wakes: wakes)), taken_up(stopped_first, :note)
      refute_empty taken_up(stopped_first, :note)
    end
  end

  def test_a_song_and_a_stop_sent_before_the_call_go_with_it_in_order
    at_each_rate do |wakes|
      assert_empty song_notes(program(%i[plain_song stop now], wakes: wakes))
    end
  end

  # What is sent after the call waits for the pass's end, as before.
  def test_a_stop_sent_after_the_call_waits_for_the_end_of_the_pass
    at_each_rate do |wakes|
      made = program(%i[song stop], wakes: wakes)
      ends = VBlank::IR::SoundTimeline.of(made).blank(STARTS_AT + 1)
      assert taken_up(made, :note).all? { |_, moment| moment <= ends + VBlank::Console.described(:ps1).cycles_a_frame }
    end
  end

  def test_an_effect_sent_plainly_before_the_call_is_heard_with_it
    at_each_rate do |wakes|
      wake = first_wake_after(program(%i[now], wakes: wakes), JUST_IN)

      assert_equal [wake, wake], taken_up(program(%i[bell now], wakes: wakes), :sound_effect)
    end
  end

  def test_an_effect_sent_after_the_call_is_heard_at_the_end_of_the_pass
    at_each_rate do |wakes|
      made = program(%i[now bell], wakes: wakes)

      assert_equal [first_wake_after(made, JUST_IN), first_wake_after(made, STARTS_AT + 1)],
                   taken_up(made, :sound_effect)
    end
  end

  def test_a_volume_set_before_the_call_is_heard_with_it
    at_each_rate do |wakes|
      entries = lambda do |asks|
        Reference.new.run(program(asks, wakes: wakes), frames: 30).timed_audio
                 .map { |timed| [timed.wake&.number, timed.entry] }
      end

      assert_equal entries.(%i[quieter_before song]), entries.(%i[quieter song])
      refute_equal entries.(%i[song]), entries.(%i[quieter song])
    end
  end

  # A call with no measured moment is at the blank that starts its pass, and comes after what is
  # sent at row 0, the same moment: a driver that keeps the last request keeps the call's.
  def test_a_call_comes_after_a_request_at_row_nought
    at_each_rate do |wakes|
      [%i[now bell_at_row], %i[bell_at_row now]].each do |asks|
        made = program(asks, wakes: wakes, keeps_last_request: true)
        heard = Reference.new.run(made, frames: 30).heard_effects

        assert_equal [:"sfx.chime"], heard.map(&:name), asks.inspect
      end
    end
  end

  private def at_each_rate
    [1, FASTER].each { |wakes| yield wakes }
  end
end
