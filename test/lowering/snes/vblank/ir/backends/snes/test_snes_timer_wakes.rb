# frozen_string_literal: true

require "test_helper"

# A game whose sound driver names a timer (`sound_driver interrupts_per_second:`) plays on the Super
# Nintendo's sound program, which wakes on its own timer at that rate and not at each vertical blank
# (SNES::Runtime::SoundProgram), as the console's own drivers did (fullsnes, "SNES APU SPC700 I/O
# Ports", timer 0). Played in bsnes through SNES::CheckedRun, it agrees with the interpreter's
# sound program (Reference::SoundProgram), which wakes at the timer's exact moments.
class TestSNESTimerWakes < Minitest::Test
  SNES = VBlank::IR::Backends::SNES
  Score = VBlank::Audio::Score

  # Timer 0 on the sound unit counts 8000 a second, so a divider of 96 wakes 83 and a third a second.
  WAKES = Rational(8000, 96)

  private def chime(key, length: 4)
    Score.new(tempo: 150, ticks_per_beat: 24, length: length, plays_once: true,
              parts: [Score::Part.new(notes: [Score::Note.new(at: 0, key: key), Score::Note.new(at: 1, key: :C5)])])
  end

  # Two effects asked for on different passes, on a driver with a timer of its own.
  private def effects_game(low_every: 9, high_every: 14, **driver)
    effects = { low: chime(:C4), high: chime(:G5, length: 6) }
    VBlank.game("TIMER EFFECTS", consoles: %i[snes]) do
      screen :bitmap
      enable_sound
      sound_driver(interrupts_per_second: WAKES, **driver)
      list = sound_effects :sfx, effects
      count = var(:count, 0)
      game_loop do
        list.play :low if count % low_every == 3
        list.play :high if count % high_every == 5
        count = count + 1
        wait_vblank
      end
    end
  end

  # The effects are played by the sound unit's program, which wakes on its timer, and every one the
  # game asks for sounds as the interpreter's does: the notes it logs, in the same order.
  def test_effects_on_the_drivers_timer_agree_with_the_interpreter
    program = effects_game.program(console: :snes)
    assert SNES.new.build(program).built.runtime.key?(SNES::Runtime::SoundProgram::PASS_BITS), "on the sound program"

    run = SNES::CheckedRun.new.run(program, frames: 400)
    notes = run.audio.select { |entry| entry.first == :sound_effect }

    assert_operator notes.size, :>=, 4, "the effects asked for sound"
  end

  # Long enough for the ask and the sound unit's wake to fall on each side of a blank, and for an effect
  # to end in the wake another's step is due: the logs still agree.
  def test_effects_agree_over_thousands_of_frames_as_the_timer_drifts_against_the_blank
    program = effects_game.program(console: :snes)

    run = SNES::CheckedRun.new.run(program, frames: 3000)

    assert_operator run.audio.count { |entry| entry.first == :sound_effect }, :>=, 500
  end

  # Its wakes come from the timer, not the blank: over a stretch of frames the unit has woken as often
  # as the interpreter's timeline says, to within the one a blank can split. The last pass is read as the
  # blank after it begins, so the count is the timeline's at that blank.
  # A wake that falls at a blank is taken in the same way whatever the game asks and however
  # often: the blank's mark goes out at a moment of its own, before the game's work in the blank.
  # The timeline puts a wake within two samples of a blank first at frame 3225, so these play past it,
  # on request rhythms that put one or two asks in a pass.
  def test_effects_agree_past_the_first_wake_that_falls_at_a_blank_on_other_request_rhythms
    [[7, 11], [5, 13], [4, 7]].each do |low_every, high_every|
      program = effects_game(low_every: low_every, high_every: high_every).program(console: :snes)

      run = SNES::CheckedRun.new.run(program, frames: 3400)

      assert_operator run.audio.count { |entry| entry.first == :sound_effect }, :>=, 500, "every #{low_every} and #{high_every}"
    end
  end

  # A request whose blank falls within a fraction of a sample of a wake may be taken in by that wake or the one
  # after, and the checker accepts either for that request. On the rhythm 7/11 the first one the lag leaves split
  # is at frame 4940.
  def test_a_request_at_a_wake_may_be_taken_in_by_the_wake_before_or_after
    program = effects_game(low_every: 7, high_every: 11).program(console: :snes)

    run = SNES::CheckedRun.new.run(program, frames: 5200)

    assert_operator run.audio.count { |entry| entry.first == :sound_effect }, :>=, 700
  end

  # A song on the driver's timer walks one of its ticks each time its own tempo count comes round, between the
  # effects that outrank it and the rest, as the interpreter does (Reference::Player#timer_wake).
  private def song_game(volume: false, tempo: 120, silent: false, **driver)
    tune = Score.new(tempo: tempo, ticks_per_beat: 24, length: 96, priority: 5,
                     parts: [Score::Part.new(notes: %i[C4 E4 G4 C5 G4 E4].each_with_index.map { |key, i| Score::Note.new(at: i * 16, key: key, length: 12) }),
                             Score::Part.new(notes: %i[C3 G3].each_with_index.map { |key, i| Score::Note.new(at: i * 48, key: key, length: 40) })])
    quick = Score.new(tempo: 200, ticks_per_beat: 24, length: 48, priority: 5, plays_once: false,
                      parts: [Score::Part.new(notes: %i[A4 E5 A5 E5].each_with_index.map { |key, i| Score::Note.new(at: i * 12, key: key, length: 6) })])
    effects = { low: chime(:C4), high: chime(:G5, length: 6) }
    VBlank.game("TIMER SONG", consoles: %i[snes]) do
      screen :bitmap
      enable_sound
      sound_driver interrupts_per_second: WAKES, silent_music_stops_ticks: silent, **driver
      list = sound_effects :sfx, effects
      music = songs(:music, [tune, quick])
      count = var(:count, 0)
      music.play 0
      game_loop do
        music.play 1 if count == 300
        music.play 0 if count == 700
        (music_volume(silent ? 0 : 50) if count == 200; music_volume 100 if count == 450) if volume
        list.play :low if count % 37 == 3
        list.play :high if count % 53 == 5
        count = count + 1
        wait_vblank
      end
    end
  end

  # An effect asked for waits for the effects' next tick to key (`effects_start: :on_next_tick`), as in the
  # interpreter (Reference::Player#effects_starting), and one asked twice before it is heard once.
  def test_effects_that_start_on_the_next_tick_agree_with_the_interpreter
    program = effects_game(effects_start: :on_next_tick).program(console: :snes)
    assert SNES.new.build(program).built.runtime.key?(SNES::Runtime::SoundProgram::PASS_BITS), "on the sound program"

    run = SNES::CheckedRun.new.run(program, frames: 1200)

    assert_operator run.audio.count { |entry| entry.first == :sound_effect }, :>=, 100
  end

  # A song's start sets the effects' count to the driver's figure (`tick_count_at_song_start:`), which the count
  # adds until it comes round, so an effect's ticks after a song starts or switches fall where the interpreter's
  # do (Reference::Player#step_tempo_counts).
  def test_effects_agree_when_a_song_start_sets_their_count
    tune = Score.new(tempo: 120, ticks_per_beat: 24, length: 96, priority: 5,
                     parts: [Score::Part.new(notes: %i[C4 E4].each_with_index.map { |key, i| Score::Note.new(at: i * 48, key: key, length: 40) })])
    run_of_six = Score.new(tempo: 150, ticks_per_beat: 24, length: 6, plays_once: true,
                           parts: [Score::Part.new(notes: %i[C4 E4 G4 C5 G4 E4].each_with_index.map { |key, at| Score::Note.new(at: at, key: key) })])
    effects = { low: chime(:C4), high: chime(:G5, length: 6), run: run_of_six }
    program = VBlank.game("TIMER START", consoles: %i[snes]) do
      screen :bitmap
      enable_sound
      sound_driver(interrupts_per_second: WAKES, tick_count_at_song_start: Rational(1, 3))
      list = sound_effects :sfx, effects
      music = songs(:music, [tune, tune])
      count = var(:count, 0)
      game_loop do
        music.play 0 if count == 2
        music.play 1 if count == 150
        music.play 0 if count == 250
        list.play :run if [2, 150, 250, 253].include?(count)
        list.play :low if count % 9 == 3
        list.play :high if count % 14 == 5
        count = count + 1
        wait_vblank
      end
    end.program(console: :snes)
    assert SNES.new.build(program).built.runtime.key?(SNES::Runtime::SoundProgram::PASS_BITS), "on the sound program"

    run = SNES::CheckedRun.new.run(program, frames: 700)

    assert_operator run.audio.count { |entry| entry.first == :sound_effect }, :>=, 40
  end

  # A driver that names where its timer's first wake falls (`first_wake_at:`) has the program's timer start there,
  # not one wake after the first blank: here ninety-eight counts of the timer after the third blank, which the
  # program starts its timer at, and then the wakes follow at the driver's rate as the interpreter's do. The timer counts in
  # steps of an eighth of a millisecond, on a grid of its own, so the program's first wake falls on that grid within
  # a few samples of the moment named. The checker takes the first wake from the tick the sound unit found
  # (HeadlessRun#measured_first_wake) and plays the interpreter from there.
  def test_effects_agree_when_the_timer_starts_at_the_drivers_own_first_wake
    console = effects_game.program(console: :snes).described_console
    first = (Rational(3 * console.cycles_a_frame, console.cycles_a_second)) + Rational(98, 8000)
    program = effects_game(first_wake_at: first).program(console: :snes)
    assert SNES.new.build(program).built.runtime.key?(SNES::Runtime::SoundProgram::PASS_BITS), "on the sound program"

    run = SNES::CheckedRun.new.run(program, frames: 1500)

    assert_operator run.audio.count { |entry| entry.first == :sound_effect }, :>=, 100
  end

  # The ask for an effect falls a little over one sample before a wake, so the program's mailbox has not
  # delivered it by then and takes it in at the wake after, which the stamps of the words and the tick bear out
  # (CheckedRun#words_bear_out?).
  def test_effects_agree_when_the_timer_starts_at_the_second_blank
    console = effects_game.program(console: :snes).described_console
    first = (Rational(2 * console.cycles_a_frame, console.cycles_a_second)) + Rational(100, 8000)
    program = effects_game(first_wake_at: first).program(console: :snes)
    assert SNES.new.build(program).built.runtime.key?(SNES::Runtime::SoundProgram::PASS_BITS), "on the sound program"

    run = SNES::CheckedRun.new.run(program, frames: 700)

    assert_operator run.audio.count { |entry| entry.first == :sound_effect }, :>=, 100
  end

  # The first wake falls three blanks and 102 timer counts in, a moment the checker's old fixed allowance did not
  # cover. The checker reads each word the console sends and each timer tick the sound unit finds from the
  # emulator's stamps (SNES::SoundStamps), so a request taken in by the wake next to the interpreter's is accepted
  # where the stamps show a tick fell between the first word being read and the wake, and only there.
  def test_effects_agree_when_the_timer_starts_a_hundred_and_two_counts_after_the_third_blank
    console = effects_game.program(console: :snes).described_console
    first = (Rational(3 * console.cycles_a_frame, console.cycles_a_second)) + Rational(102, 8000)
    program = effects_game(first_wake_at: first).program(console: :snes)

    run = SNES::CheckedRun.new.run(program, frames: 1500)

    assert_operator run.audio.count { |entry| entry.first == :sound_effect }, :>=, 100
  end

# The first wake falls five blanks and 60 timer counts in: the checker holds it by the same stamps.
  def test_effects_agree_when_the_timer_starts_sixty_counts_after_the_fifth_blank
    console = effects_game.program(console: :snes).described_console
    first = (Rational(5 * console.cycles_a_frame, console.cycles_a_second)) + Rational(60, 8000)
    program = effects_game(first_wake_at: first).program(console: :snes)

    run = SNES::CheckedRun.new.run(program, frames: 1500)

    assert_operator run.audio.count { |entry| entry.first == :sound_effect }, :>=, 100
  end

  def test_a_song_walks_on_the_timer_beside_effects
    program = song_game.program(console: :snes)
    assert SNES.new.build(program).built.runtime.key?(SNES::Runtime::SoundProgram::PASS_BITS), "on the sound program"

    run = SNES::CheckedRun.new.run(program, frames: 1000)

    assert_operator run.audio.count { |entry| entry.first == :note }, :>=, 100
  end

  def test_the_sound_unit_wakes_as_often_as_the_timer_ticks
    program = effects_game.program(console: :snes)
    run = SNES::CheckedRun.new.run(program, frames: 60)
    timeline = VBlank::IR::SoundTimeline.of(program, program.described_console)
    expected = timeline.wakes_before(timeline.blank(61))

    assert_in_delta expected, run.wakes_finished, 1
    refute_in_delta 60, run.wakes_finished, 4, "not one a blank"
  end

  # The music volume a pass leaves is picked up by the wake after the pass (Reference::SoundProgram, :level), so the
  # notes of a song on the timer sound at it, as the interpreter's do.
  def test_a_song_on_the_timer_follows_the_music_volume_as_the_interpreter_does
    program = song_game(volume: true).program(console: :snes)
    assert SNES.new.build(program).built.runtime.key?(SNES::Runtime::SoundProgram::PASS_BITS), "on the sound program"

    run = SNES::CheckedRun.new.run(program, frames: 1000)

    assert_operator run.audio.count { |entry| entry.first == :note }, :>=, 100
  end

  # A song that ticks once in several wakes still gives its held notes a new music volume on the wakes between
  # its ticks, as the interpreter does (Reference::Player#timer_wake).
  def test_a_slow_song_on_the_timer_gives_held_notes_the_new_volume_on_a_wake_with_no_tick
    program = song_game(volume: true, tempo: 30).program(console: :snes)

    run = SNES::CheckedRun.new.run(program, frames: 700)

    assert_operator run.audio.count { |entry| entry.first == :note }, :>=, 5
  end

  # A driver whose tick stops while the music is at volume 0 (`silent_music_stops_ticks: true`) stands its counts still
  # then: the song stands where it was and the effects wait for the music to be heard again, as the interpreter's
  # wakes do (Reference::Player#timer_wake).
  def test_the_counts_stand_still_while_the_music_is_silent_as_the_interpreter_has_it
    program = song_game(volume: true, silent: true).program(console: :snes)
    assert SNES.new.build(program).built.runtime.key?(SNES::Runtime::SoundProgram::PASS_BITS), "on the sound program"

    run = SNES::CheckedRun.new.run(program, frames: 1000)

    assert_operator run.audio.count { |entry| entry.first == :note }, :>=, 100
  end
  # Effects counted on the song's tempo (`effects_tempo: :song`) and keyed only on a tick
  # (`effects_start: :on_next_tick`): the song's own count is the tick an ask waits for
  # (Reference::Player#step_tempo_counts, #effects_starting).
  def test_effects_on_the_songs_tempo_that_start_on_the_next_tick_agree_with_the_interpreter
    program = song_game(effects_tempo: :song, effects_start: :on_next_tick).program(console: :snes)
    assert SNES::Lowering::Sound.timer_on_program?(program), "on the sound program"
    assert SNES.new.build(program).built.runtime.key?(SNES::Runtime::SoundProgram::PASS_BITS), "on the sound program"

    run = SNES::CheckedRun.new.run(program, frames: 1500)

    assert_operator run.audio.count { |entry| entry.first == :sound_effect }, :>=, 20
  end

  # The same where the music is silent and the tick stops: the song's count stands still and the effects wait.
  def test_effects_on_the_songs_tempo_stand_still_while_the_music_is_silent_as_the_interpreter_has_it
    program = song_game(volume: true, silent: true, effects_tempo: :song).program(console: :snes)
    assert SNES::Lowering::Sound.timer_on_program?(program), "on the sound program"
    assert SNES.new.build(program).built.runtime.key?(SNES::Runtime::SoundProgram::PASS_BITS), "on the sound program"

    run = SNES::CheckedRun.new.run(program, frames: 1000)

    assert_operator run.audio.count { |entry| entry.first == :sound_effect }, :>=, 10
  end

  # A driver that keeps the last request, its effects on the song's tempo.
  def test_effects_on_the_songs_tempo_agree_when_the_driver_keeps_the_last_request
    program = song_game(effects_tempo: :song, keeps_last_request: true).program(console: :snes)
    assert SNES::Lowering::Sound.timer_on_program?(program), "on the sound program"
    assert SNES.new.build(program).built.runtime.key?(SNES::Runtime::SoundProgram::PASS_BITS), "on the sound program"

    run = SNES::CheckedRun.new.run(program, frames: 1000)

    assert_operator run.audio.count { |entry| entry.first == :sound_effect }, :>=, 20
  end

  # Forty effects asked in one pass, over the wake's bound (EffectWakeCost.passing_over, which also keeps the build from
  # capping them at once), keep one wake going into the
  # next tick, so that tick is found some samples late. A game with no recorded parts is held to the timer's own few
  # samples of lateness (CheckedRun::TICK_FOUND_LATE_SAMPLES), which that is over. +envelope+ gives a recorded song
  # part its shape, which makes the blank's work on its places dearest.
  private def overrun_program(recorded: false, envelope: nil, effects_asked: 40, **driver)
    effects = (0...effects_asked).to_h { |n| [:"e#{n}", chime(:C5, length: 4)] }
    part = Score::Part.new(plays: :pluck, envelope: envelope, notes: (0...6).map { |i| Score::Note.new(at: i * 16, key: :C4, length: 12) })
    song = Score.new(tempo: 120, ticks_per_beat: 24, length: 96, plays_once: false, priority: 5, parts: [part])
    VBlank.game("OVERRUN", consoles: %i[snes]) do
      screen :bitmap
      enable_sound
      sound_driver interrupts_per_second: WAKES, **driver
      instrument :pluck, pcm: [50, -50] * 400, rate: 8000, note: :C4
      sfx = sound_effects :sfx, effects
      music = songs :music, [song] if recorded
      pass = var :pass, 0
      game_loop do
        pass += 1
        music.play 0 if recorded && pass == 2
        effects.each_key { |name| sfx.play name } if pass == 30
        wait_vblank
      end
    end.then { |game| SNES::EffectWakeCost.passing_over { game.program(console: :snes) } } # the build would cap the effects at once
  end

  private def assert_overrun_found_by_the_clock(program)
    failure = assert_raises(VBlank::IR::Backends::RunComparison::Disagreement) do
      SNES::EffectWakeCost.passing_over { SNES::CheckedRun.new.run(program, frames: 60) }
    end
    assert_match(/samples after the driver's clock/, failure.message)
  end

  def test_a_wake_that_runs_into_the_next_tick_is_found_in_a_game_with_no_recorded_parts
    assert_overrun_found_by_the_clock(overrun_program)
  end

  # The blank's work on the places keeps a tick from being found only for the time it runs, so it does not cover a wake
  # that overruns in a game with recorded parts, shaped or not.
  def test_a_wake_that_runs_into_the_next_tick_is_found_in_a_game_with_recorded_parts
    assert_overrun_found_by_the_clock(overrun_program(recorded: true))
  end

  def test_a_wake_that_runs_into_the_next_tick_is_found_in_a_game_with_a_shaped_recorded_part
    assert_overrun_found_by_the_clock(overrun_program(recorded: true, envelope: { decay: 0.1, sustain: 0.5, release: 0.05 }))
  end

  # A pass whose wake is not read is let go only where that wake began within the blank's work of
  # a blank (CheckedRun#wake_delayed_by_blank_work?). Here the wake overruns and begins far from
  # one: with the clock check off, so that it is not the one to fail, the unread pass fails the
  # run (26 effects overrun by one pass, whose next wake is read).
  def test_an_unread_pass_after_a_wake_that_overruns_fails_the_run
    clock_unchecked = Class.new(SNES::CheckedRun) do
      private def off_clock_ticks_difference(_program) = nil
    end
    # Counted effects: 24 to 29 of them overrun by the one pass this needs. 30 take more than a
    # whole frame, which another check finds first, and 30 laid on the wakes leave none unread.
    program = overrun_program(recorded: true, envelope: { decay: 0.1, sustain: 0.5, release: 0.05 }, effects_asked: 26, tick_count_at_song_start: 0)

    failure = assert_raises(VBlank::IR::Backends::RunComparison::Disagreement) do
      SNES::EffectWakeCost.passing_over { clock_unchecked.new.run(program, frames: 60) }
    end
    assert_match(/was not read/, failure.message)
  end

  # A song of 30 notes a second on a driver waking at 8000/133: a tick falls just as the blank that
  # asks for the song comes, where the sound program once took the blank without the song.
  def test_a_song_asked_as_a_tick_falls_at_the_blank_agrees
    ticks = 30
    score = VBlank::Audio::Score.new(
      tempo: ticks, ticks_per_beat: 60, length: ticks, plays_once: true,
      parts: [VBlank::Audio::Score::Part.new(notes: Array.new(ticks) { |at| VBlank::Audio::Score::Note.new(at: at, key: %i[C4 E4 G4][at % 3], length: 1) })]
    )
    game = VBlank.game("TICKSWAKE", consoles: %i[snes]) do
      screen :bitmap
      enable_sound
      sound_driver interrupts_per_second: Rational(8000, 133)
      music = songs :music, { tune: score }
      game_loop { music.play :tune }
    end
    run = SNES::CheckedRun.new.run(game.program(console: :snes), frames: 90)

    assert_equal ticks, run.audio.count { |entry| entry[0] == :note }
  end
end
