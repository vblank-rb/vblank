# frozen_string_literal: true

require "test_helper"

# `hold_music` and `release_music` with the Z80 playing the songs (Runtime::ClockPlayer). A held
# tune stays where it is: its frame does not move, no note of it starts, and the wobbles and the
# tone shapes of its voices stop (Reference::Player#hold, #play_song_frame, #held_still?). What
# the console counts by itself carries on: the tempo count, the slides, the falls and the fades
# of notes already sounding (the 68000 player's own hold leaves them alone too,
# Runtime::Music#emit_tune_hold). The request travels from the 68000 to the Z80's ring like a
# play or a stop and takes effect on the first wake at or after its blank. The checked run holds
# the chips to the interpreter's log; what is tested here is the log itself, and which wake the
# hold and the release take effect on.
class TestGenesisZ80SongHold < Minitest::Test
  Genesis = VBlank::IR::Backends::Genesis
  Driver = Genesis::Runtime::ClockDriver
  Score = VBlank::Audio::Score

  WAKES = 50
  FRAMES = 110
  MELODY = %i[C4 E4 G4 B4].freeze

  private def note(at, key, length = 1, **options) = Score::Note.new(at: at, key: key, length: length, **options)

  private def ruler(length) = (0...length).map { |tick| note(tick, tick.even? ? :C5 : :D5, 1, volume: 5) }

  # A melody and a ruler that sounds a note on every tick, on two square voices.
  private def plain_score(length: 40)
    melody = (0...(length / 2)).map { |step| note(step * 2, MELODY.fetch(step % 4), 2, volume: 9) }
    Score.new(tempo: 60, ticks_per_beat: 24, length: length, plays_once: true,
              parts: [Score::Part.new(notes: melody), Score::Part.new(notes: ruler(length))])
  end

  private def wobble_score
    Score.new(tempo: 60, ticks_per_beat: 24, length: 40, plays_once: true,
              parts: [Score::Part.new(notes: [note(1, :C4, 30)], vibrato: { depth: :wide, speed: :fast, after: 1 }, volume: 8),
                      Score::Part.new(notes: ruler(40))])
  end

  private def shape_score
    Score.new(tempo: 60, ticks_per_beat: 24, length: 40, plays_once: true,
              parts: [Score::Part.new(notes: [note(1, :C4, 30)], duty: %i[half quarter eighth half], volume: 8),
                      Score::Part.new(notes: ruler(40))])
  end

  private def slide_score
    Score.new(tempo: 60, ticks_per_beat: 24, length: 40, plays_once: true,
              parts: [Score::Part.new(notes: [note(1, :C4, 30)], slide_down: :fast, volume: 8), Score::Part.new(notes: ruler(40))])
  end

  private def fall_score
    Score.new(tempo: 60, ticks_per_beat: 24, length: 40, plays_once: true,
              parts: [Score::Part.new(notes: [note(1, :A4, 30, volume: 15, fall: { steps: 4, every: 2, after: 3 })]), Score::Part.new(notes: ruler(40))])
  end

  private def fade_score
    Score.new(tempo: 60, ticks_per_beat: 24, length: 40, plays_once: true,
              parts: [Score::Part.new(plays: :noise, decay: :fast, volume: 15, notes: [note(1, :A5, 30, volume: 15)]), Score::Part.new(notes: ruler(40))])
  end

  # The game holds the music on pass +hold_at+ and releases it on +release_at+ (nil: never).
  private def program_of(score, hold_at: 10, release_at: 24)
    game = VBlank.game("Z80 HOLD", consoles: %i[genesis]) do
      enable_sound
      sound_driver interrupts_per_second: WAKES
      tunes = songs :music, [score]
      count = 0
      game_loop do
        tunes.play 0 if count == 2
        hold_music if count == hold_at
        release_music if count == release_at
        count += 1
        wait_vblank
      end
    end
    game.program(console: :genesis)
  end

  private def z80_log(program, frames: FRAMES)
    Driver.with_clock_driver_built(plays_songs: true) { Genesis::HeadlessRun.new.run(program, frames: frames) }.z80_log.entries
  end

  private def interpreter_log(program, frames: FRAMES) = Reference.new.run(program, frames: frames).audio

  private def assert_logs_alike(score, at_least: 20, **holds)
    program = program_of(score, **holds)
    z80 = z80_log(program)
    interpreter = interpreter_log(program)

    assert_operator z80.size, :>=, at_least
    assert_equal interpreter.first(z80.size), z80.first(interpreter.size)
    z80
  end

  def test_a_held_song_logs_what_the_interpreter_logs
    z80 = assert_logs_alike(plain_score)

    assert_operator z80.size, :<, z80_log(program_of(plain_score, hold_at: nil, release_at: nil)).size
  end

  # A hold that outlasts the song: nothing more is logged until it is released.
  def test_a_long_hold_logs_what_the_interpreter_logs
    z80 = assert_logs_alike(plain_score, hold_at: 8, release_at: 80)
    held = z80_log(program_of(plain_score, hold_at: 8, release_at: nil))

    assert_equal held, z80.first(held.size)
  end

  def test_a_held_song_never_released_stops_logging
    z80 = assert_logs_alike(plain_score, hold_at: 8, release_at: nil, at_least: 5)

    assert_operator z80.size, :<, 40
  end

  def test_a_song_released_in_the_pass_it_was_held_in_is_not_held
    assert_logs_alike(plain_score, hold_at: 10, release_at: 10)
  end

  def test_a_hold_during_a_wobble_freezes_the_wobble
    assert_logs_alike(wobble_score)
    z80 = assert_logs_alike(wobble_score, release_at: nil, at_least: 5)
    unheld = z80_log(program_of(wobble_score, hold_at: nil, release_at: nil))

    assert_operator z80.count { |entry| entry.first == :wobble }, :<, unheld.count { |entry| entry.first == :wobble }
  end

  def test_a_hold_during_the_tone_shapes_freezes_them
    assert_logs_alike(shape_score)
    z80 = assert_logs_alike(shape_score, release_at: nil, at_least: 5)
    unheld = z80_log(program_of(shape_score, hold_at: nil, release_at: nil))

    assert_operator z80.count { |entry| entry.first == :duty }, :<, unheld.count { |entry| entry.first == :duty }
  end

  def test_a_hold_during_a_slide_logs_what_the_interpreter_logs
    assert_logs_alike(slide_score)
  end

  def test_a_hold_during_a_fall_logs_what_the_interpreter_logs
    assert_logs_alike(fall_score)
  end

  def test_a_hold_during_a_fade_logs_what_the_interpreter_logs
    assert_logs_alike(fade_score)
  end

  def test_a_new_song_ends_the_hold
    game = VBlank.game("Z80 HOLD NEW", consoles: %i[genesis]) do
      enable_sound
      sound_driver interrupts_per_second: WAKES
      tunes = songs :music, [Score.new(tempo: 60, ticks_per_beat: 24, length: 20, plays_once: true, parts: [Score::Part.new(notes: (0...20).map { |tick| Score::Note.new(at: tick, key: :C5, length: 1) })]),
                             Score.new(tempo: 60, ticks_per_beat: 24, length: 20, plays_once: true, parts: [Score::Part.new(notes: (0...20).map { |tick| Score::Note.new(at: tick, key: :E5, length: 1) })])]
      count = 0
      game_loop do
        tunes.play 0 if count == 2
        hold_music if count == 8
        tunes.play 1 if count == 16
        count += 1
        wait_vblank
      end
    end
    program = game.program(console: :genesis)
    z80 = z80_log(program)

    assert_equal interpreter_log(program).first(z80.size), z80.first(interpreter_log(program).size)
    assert_operator z80.count { |entry| entry.first == :voice }, :>=, 20
  end

  # The hold takes effect on the wake the interpreter's does: a song held two passes later is a
  # different song.
  def test_a_hold_a_few_passes_late_is_not_the_interpreters_song
    z80 = z80_log(program_of(plain_score, hold_at: 10, release_at: 24))

    refute_equal interpreter_log(program_of(plain_score, hold_at: 12, release_at: 24)).first(z80.size), z80
  end

  def test_a_release_a_few_passes_late_is_not_the_interpreters_song
    z80 = z80_log(program_of(plain_score, hold_at: 10, release_at: 24))

    refute_equal interpreter_log(program_of(plain_score, hold_at: 10, release_at: 27)).first(z80.size), z80
  end

  def test_the_checked_run_passes_a_game_that_holds_and_releases
    run = Driver.with_clock_driver_built(plays_songs: true) { Genesis::CheckedRun.new.run(program_of(wobble_score), frames: FRAMES) }

    assert_operator run.z80_log.entries.size, :>=, 20
  end

  def test_the_checked_run_passes_a_hold_over_a_fall_and_a_fade
    [fall_score, fade_score, slide_score].each do |score|
      run = Driver.with_clock_driver_built(plays_songs: true) { Genesis::CheckedRun.new.run(program_of(score), frames: FRAMES) }

      assert_operator run.z80_log.entries.size, :>=, 10
    end
  end
end
