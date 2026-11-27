# frozen_string_literal: true

require "test_helper"

# A sound effect whose ticks are a timer's. A cartridge's own sound engine often counts an effect on
# a timer of its sound chip's, not in frames: at 50 ticks a second a tick is a frame and a fifth, so
# its notes fall part way through frames and the frames between them are not all alike.
# `on_timer: true` on the effect's Score plays it that way.
class TestSoundEffectOnTimer < Minitest::Test
  Score = VBlank::Audio::Score
  Part = Score::Part
  Note = Score::Note

  RATE = 50 # ticks a second: a tempo of 125 at 24 ticks a beat
  NOTE_TICKS = [0, 3, 5, 8, 10].freeze # waits of 3 and 2 ticks, as a driver's script holds them
  PITCHES = [880, 659, 880, 659, 880].freeze # A5 and E5 in turn
  LENGTH = 20 # ticks
  FRAMES = 1200 # past the frames where exact fractions and the rounded step part
  ASKED_EVERY = 40 # passes, so each effect has ended before the next is asked for

  private def effect(on_timer: true, tempo: 125, ticks_per_beat: 24, interrupts: nil, **counts)
    notes = NOTE_TICKS.each_with_index.map { |at, n| Note.new(at: at, key: n.even? ? :A5 : :E5) }
    Score.new(tempo: tempo, ticks_per_beat: ticks_per_beat, length: LENGTH, plays_once: true, on_timer: on_timer,
              interrupts_per_second: interrupts, **counts, parts: [Part.new(notes: notes)])
  end

  # The game: the effect asked for in each pass whose count is +asked_on+ past a whole number of
  # ASKED_EVERY (the first pass's count is 0), and the frames the effect started on and its notes
  # sounded on, as [frame, pitch] read from the log.
  # With +songs_on+, a Hash of a pass's count to a tune's place in +tune_list+, that tune is asked for on that
  # pass, and on each count in +stops_on+ the game stops the music.
  private def played(score, asked_on:, frames: FRAMES, songs_on: {}, tune_list: TUNES, stops_on: [], player: game_player)
    b = Builder.new
    b.instance_eval do
      screen :bitmap
      enable_sound
      list = sound_effects :sfx, { chime: score }
      list_of_tunes = songs(:music, tune_list) unless songs_on.empty?
      count = var(:count, 0)
      game_loop do
        songs_on.each { |on, tune| list_of_tunes.play tune if count == on }
        stops_on.each { |on| stop_music if count == on }
        list.play :chime if count % ASKED_EVERY == asked_on
        count.store! count + 1
        wait_vblank
      end
    end
    b.finalize_program
    started = []
    notes = []
    logged = 0
    player.each_vblank do |frame|
      player.audio.drop(logged).each do |entry|
        started << frame if entry == [:sound_effect, :"sfx.chime"]
        notes << [frame, entry[2].round] if entry.first == :note && entry[1] == :"sfx.chime" && entry[2].positive?
      end
      logged = player.audio.size
    end
    # The interpreter by name plays the game as the console of the run, as the run's own player does.
    program = player.is_a?(Reference) && VBlank::Testing.console ? b.program.copy.tap { |p| p.console, p.variant = VBlank::Testing.console, VBlank::Testing.variant } : b.program
    player.run(program, frames: frames)
    [b.program, started, notes]
  end

  # Where each note of an effect on the timer is heard, wake by wake, is the sound program's
  # (test/interpreter/vblank/builder/test_sound_driver_moments.rb): this file keeps what the Score says.
  # 8000 / 0x60, a timer's divider worked out, is 83 and a third interrupts a second.
  INTERRUPTS = Rational(8000, 0x60)

  # Two tunes on the noise voice, which the effect does not play: 60 ticks a second and 30.
  TUNES = [Score.new(tempo: 150, length: 96, parts: [Part.new(plays: :noise, notes: [Note.new(at: 0, key: :C4)])]),
           Score.new(tempo: 75, length: 96, parts: [Part.new(plays: :noise, notes: [Note.new(at: 0, key: :C4)])])].freeze

  def test_every_effect_names_the_same_tick_count
    one = effect(interrupts: INTERRUPTS, tick_count_at_song_start: 255/256r)
    other = effect(interrupts: INTERRUPTS)
    error = assert_raises(ArgumentError) { Builder.new.instance_eval { sound_effects :sfx, { a: one, b: other } } }

    assert_match(/one count/, error.message)
  end

  def test_a_tick_count_of_a_whole_tick_is_refused
    error = assert_raises(ArgumentError) { effect(interrupts: INTERRUPTS, tick_count_at_song_start: 1).to_song }

    assert_match(/from 0 up to 1/, error.message)
  end

  def test_the_tunes_tempo_without_a_drivers_interrupt_is_refused
    error = assert_raises(ArgumentError) { effect(on_tune_tempo: true).to_song }

    assert_match(/interrupts_per_second/, error.message)
  end

  def test_an_interrupt_slower_than_the_ticks_is_refused
    error = assert_raises(ArgumentError) { effect(interrupts: 30).to_song }

    assert_match(/cannot tick more often/, error.message)
  end

  def test_every_effect_names_the_same_interrupt
    one = effect(interrupts: INTERRUPTS)
    other = effect
    error = assert_raises(ArgumentError) { Builder.new.instance_eval { sound_effects :sfx, { a: one, b: other } } }

    assert_match(/one interrupt/, error.message)
  end

  def test_an_effect_not_on_the_timer_counts_frames
    _, started, notes = played(effect(on_timer: false), asked_on: 0, frames: 30)

    # Ticks of a fiftieth of a second rounded to the nearest sixtieth, from the frame the ask is taken up.
    assert_equal [2], started
    assert_equal [2, 6, 8, 12, 14], notes.map(&:first)
  end

  def test_a_song_cannot_be_on_the_timer
    error = assert_raises(ArgumentError) { Builder.new.instance_eval { songs :music, [Score.new(on_timer: true, parts: [Part.new(notes: [])])] } }

    assert_match(/Only a sound effect/, error.message)
  end

  def test_every_effect_is_on_the_timer_or_none_is
    plain = effect(on_timer: false)
    timed = effect
    error = assert_raises(ArgumentError) { Builder.new.instance_eval { sound_effects :sfx, { a: plain, b: timed } } }

    assert_match(/all on the timer, or none is/, error.message)
  end

  def test_the_timer_ticks_at_one_rate
    timed = effect
    faster = effect(tempo: 150)
    error = assert_raises(ArgumentError) do
      Builder.new.instance_eval do
        sound_effects :sfx, { a: timed }
        sound_effects :more, { b: faster }
      end
    end

    assert_match(/ticks at one rate/, error.message)
    assert_match(/60 times a second.*50 times a second/, error.message)
  end

  def test_a_tempo_that_changes_cannot_be_on_the_timer
    error = assert_raises(ArgumentError) { effect(tempo: [[0, 125], [5, 150]]).to_song }

    assert_match(/tempo that changes/, error.message)
  end

  # The songs keep time on the driver's interrupt, and a song is laid out as it is declared.
  def test_an_effects_interrupt_cannot_come_after_the_songs
    timed = effect(interrupts: INTERRUPTS)
    error = assert_raises(ArgumentError) do
      Builder.new.instance_eval do
        songs :music, TUNES
        sound_effects :sfx, { a: timed }
      end
    end

    assert_match(/Declare the sound effects before the songs/, error.message)
  end

  def test_an_effect_on_the_timer_cannot_start_this_frame
    score = effect
    error = assert_raises(ArgumentError) { Builder.new.instance_eval { sound_effects(:sfx, { a: score }).play(:a, this_frame: true) } }

    assert_match(/next frame's sound/, error.message)
  end
end
