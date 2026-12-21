# frozen_string_literal: true

require "test_helper"

# How long the Z80's wake runs when it takes a request to play or stop a song (a song switch), and
# how late its writes come, in games whose sound program has no bytes to spare: sound effects, a
# music volume or recordings. Only the wake that takes the request is held to the retail driver's
# song start (Runtime::ClockDriver::SONG_REQUEST_WAKE_TSTATES, and the lateness of a wake that loads
# an instrument, Z80WakeOrder); every other wake keeps the limits of an ordinary tick.
class TestGenesisZ80SongRequestWake < Minitest::Test
  Genesis = VBlank::IR::Backends::Genesis
  Driver = Genesis::Runtime::ClockDriver
  Order = Genesis::Z80WakeOrder
  Score = VBlank::Audio::Score

  KINDS = %i[effects music_volume recording].freeze
  OWN_SOUNDS = [nil, :wave, :beep, :noise].freeze
  RATES = [50, 100].freeze
  PCM = (0...6000).map { |index| ((index * 5) % 251) - 128 }.freeze
  PSG_LOUDNESS = 0x9F

  private def note(at, key, length = 1, **options) = Score::Note.new(at: at, key: key, length: length, **options)

  private def ruler = (0...40).map { |tick| note(tick, tick.even? ? :C5 : :D5, 1, volume: 5) }

  private def score_with(second) = Score.new(tempo: 60, ticks_per_beat: 24, length: 40, plays_once: true, parts: [Score::Part.new(notes: ruler), second])

  private def first_song(kind)
    return score_with(Score::Part.new(plays: :voice, notes: [note(2, :C4, 8), note(14, :C4, 6)])) if kind == :recording

    score_with(Score::Part.new(notes: (0..9).map { |step| note(step * 4, :C4, 4, volume: 9) }))
  end

  private def second_song = score_with(Score::Part.new(notes: (0..9).map { |step| note(step * 4, :E4, 4, volume: 9) }))

  private def effect
    hits = Score::Part.new(plays: :noise, decay: :none, notes: (0...10).map { |tick| note(tick, :C4, 1, volume: 12) })
    Score.new(tempo: 60, ticks_per_beat: 24, length: 10, plays_once: true, priority: 3, parts: [hits])
  end

  # Songs [first, second] with the second played on +switch_at+, in a game that also has what
  # +kind+ names (a sound effect played on pass 8, the music volume set on pass 4, a recording
  # in the first song), and the own sound (:wave, :beep, :noise or nil) made on pass 6.
  private def switch_program(kind, own, switch_at, wakes)
    first = first_song(kind)
    second = second_song
    own_effect = effect
    game = VBlank.game("Z80 SONG REQUEST", consoles: %i[genesis]) do
      enable_sound
      sound_driver interrupts_per_second: wakes
      sample :voice, pcm: PCM, rate: 13_317 if kind == :recording
      effects = sound_effects :sfx, { hit: own_effect } if kind == :effects
      tunes = songs :music, [first, second]
      count = 0
      game_loop do
        tunes.play 0 if count == 2
        tunes.play 1 if count == switch_at
        music_volume 60 if kind == :music_volume && count == 4
        effects.play :hit if kind == :effects && count == 8
        wave :sawtooth, :C4, volume: :full if own == :wave && count == 6
        beep 880, decay: :fast if own == :beep && count == 6
        noise :explosion if own == :noise && count == 6
        count += 1
        wait_vblank
      end
    end
    game.program(console: :genesis)
  end

  private def built(kind, &run) = Driver.with_clock_driver_built(plays_songs: true, holds_voices: kind == :effects, &run)

  private def wake_order_of(kind, program, frames:)
    log = built(kind) { Genesis::HeadlessRun.new.run(program, frames: frames) }.z80_log
    Order.new(moments: [], overflows: [], arrivals: log.arrivals, blanks: [])
  end

  # A sound effect and a wave in one pass are refused when the game is built at 50 wakes a second.
  COMBINATIONS = KINDS.product(OWN_SOUNDS, RATES).reject { |kind, own, wakes| kind == :effects && own == :wave && wakes == 50 }.freeze

  COMBINATIONS.each do |kind, own, wakes|
    name = "#{kind}_with_#{own || :no}_own_sound_at_#{wakes}_wakes_a_second"

    define_method("test_every_wake_of_a_song_switch_is_within_its_bound_in_a_game_with_#{name}") do
      late = (3..56).filter_map do |at|
        difference = wake_order_of(kind, switch_program(kind, own, at, wakes), frames: 75).long_wake_difference
        "switch on pass #{at}: #{difference}" if difference
      end

      assert_empty late
    end

    # The notes match the interpreter's at every pass, and no write is later than the retail driver
    # makes it (the checked run holds both).
    # A noise beside a music volume disagrees with the interpreter with no switch at all (tracked
    # on its own), so that pair is left out here.
    next if kind == :music_volume && own == :noise

    define_method("test_the_checked_run_passes_a_song_switch_in_a_game_with_#{name}") do
      (3..40).each { |at| built(kind) { Genesis::CheckedRun.new.run(switch_program(kind, own, at, wakes), frames: 75) } }
    end
  end

  def test_the_song_request_wake_is_longer_than_a_tick_and_taken_from_the_retail_driver
    assert_equal 61_089, Driver::SONG_REQUEST_WAKE_TSTATES
    assert_operator Driver::SONG_REQUEST_WAKE_TSTATES, :>, Driver::COMPILE_TICK_P95_TSTATES
  end

  # --- the checker, on a made-up log ---

  OVERFLOW = 1_000_000

  # One wake from the overflow on, of +tstates+ T-states, with a request taken in it where asked,
  # +request_after+ cycles after the wake is entered.
  private def order_with_wake(tstates, request: false, request_after: 50)
    entered = OVERFLOW + 100
    arrivals = [Order::Arrival.new(:wake, entered)]
    arrivals << Order::Arrival.new(:song_request, entered + request_after) if request
    arrivals << Order::Arrival.new(:wake_returns, entered + (tstates * Driver::CYCLES_A_TSTATE))
    Order.new(moments: [OVERFLOW], overflows: [OVERFLOW], arrivals: arrivals, blanks: [])
  end

  private def loudness_late_by(cycles) = [[:psg, 0, PSG_LOUDNESS, OVERFLOW + cycles]]

  def test_a_request_wake_may_be_as_long_as_the_song_start_and_no_longer
    assert_nil order_with_wake(Driver::SONG_REQUEST_WAKE_TSTATES, request: true).long_wake_difference
    assert_match(/took #{Driver::SONG_REQUEST_WAKE_TSTATES + 1} T-states/, order_with_wake(Driver::SONG_REQUEST_WAKE_TSTATES + 1, request: true).long_wake_difference)
  end

  def test_a_wake_with_no_request_may_be_as_long_as_a_tick_and_no_longer
    assert_nil order_with_wake(Driver::COMPILE_TICK_P95_TSTATES).long_wake_difference
    assert_match(/took #{Driver::COMPILE_TICK_P95_TSTATES + 1} T-states/, order_with_wake(Driver::COMPILE_TICK_P95_TSTATES + 1).long_wake_difference)
  end

  def test_a_write_in_a_wake_with_no_request_is_held_to_the_retail_ticks_lateness
    order = order_with_wake(1_000)

    assert_nil order.key_write_lateness_difference(loudness_late_by(Order::PSG_VOLUME_LATE_BY_MOST))
    assert_match(/loudness/, order.key_write_lateness_difference(loudness_late_by(Order::PSG_VOLUME_LATE_BY_MOST + 1)))
  end

  def test_a_write_in_the_request_wake_is_held_to_the_lateness_of_a_wake_that_loads
    order = order_with_wake(30_000, request: true)

    assert_nil order.key_write_lateness_difference(loudness_late_by(Order::PSG_VOLUME_AFTER_LOAD_LATE_BY_MOST))
    assert_match(/request to play or stop a song/, order.key_write_lateness_difference(loudness_late_by(Order::PSG_VOLUME_AFTER_LOAD_LATE_BY_MOST + 1)))
  end

  def test_a_write_before_the_request_is_taken_in_the_same_wake_is_held_to_a_ticks_lateness
    late = loudness_late_by(Order::PSG_VOLUME_LATE_BY_MOST + 1)
    request_later = order_with_wake(30_000, request: true, request_after: 200_000)
    request_first = order_with_wake(30_000, request: true, request_after: 50)

    message = request_later.key_write_lateness_difference(late)

    assert_match(/loudness/, message)
    refute_match(/request/, message)
    assert_nil request_first.key_write_lateness_difference(late), "the same write after the request is taken counts as the request wake's"
  end
end
