# frozen_string_literal: true

require "test_helper"

# `music_volume` with the Z80 playing the songs (Runtime::ClockPlayer). The game's music volume
# reaches the Z80 as a request at the end of a pass, like a play or a hold, and takes effect on the
# first wake at or after the blank that ends the pass (Reference::SoundProgram, the :level request).
# On that wake every voice holding a note takes the new level, in the order the voices first held
# one (Reference::Player#apply_music_volume): a square voice by its loudness, an FM voice by the
# levels of its carrier operators (ChipWrites.fm_carrier_levels), each logged as
# [:loudness, channel, volume]. A note struck afterwards sounds at the level, and a note that
# changes by itself (a fall, a fade, a slide) is left alone until its next note
# (IR::Tunes.changes_by_itself?).
#
# The checked run holds the chips to the log; what is tested here is the log itself, the wake each
# level takes effect on, and what the chips hold at the end.
class TestGenesisZ80SongLevel < Minitest::Test
  Genesis = VBlank::IR::Backends::Genesis
  Driver = Genesis::Runtime::ClockDriver
  Score = VBlank::Audio::Score
  Chip = Genesis::ChipWrites
  FMInstrument = VBlank::Audio::FMInstrument

  WAKES = 50
  FRAMES = 110
  MELODY = %i[C4 E4 G4 B4].freeze

  private def note(at, key, length = 1, **options) = Score::Note.new(at: at, key: key, length: length, **options)

  private def organ = FMInstrument.new(algorithm: 7, lfo_speed: 3, operators: [{ multiple: 1 }, { multiple: 2, total_level: 10 },
                                                                               { multiple: 4, total_level: 20 }, { multiple: 8, total_level: 30 }])

  private def bell = FMInstrument.new(algorithm: 4, feedback: 3, operators: [{ multiple: 1, attack: 31, decay: 8, sustain_level: 6, release: 7 },
                                                                            { multiple: 14, total_level: 30, attack: 31, decay: 12 },
                                                                            { multiple: 1, attack: 31, decay: 6, release: 7 },
                                                                            { multiple: 2, total_level: 25, attack: 31, decay: 10, detune: 3 }])

  # Two square parts that hold long notes, so a level change finds them sounding.
  private def square_score(length: 40)
    melody = (0...(length / 8)).map { |step| note(step * 8, MELODY.fetch(step % 4), 8, volume: 9 + step) }
    second = (0...(length / 5)).map { |step| note(1 + (step * 5), MELODY.fetch((step + 1) % 4), 4, volume: 12) }
    Score.new(tempo: 60, ticks_per_beat: 24, length: length, plays_once: true,
              parts: [Score::Part.new(notes: melody), Score::Part.new(notes: second)])
  end

  private def noise_score
    Score.new(tempo: 60, ticks_per_beat: 24, length: 40, plays_once: true,
              parts: [Score::Part.new(notes: [note(0, :C4, 40, volume: 12)]),
                      Score::Part.new(plays: :noise, decay: :none, notes: (0...10).map { |step| note(step * 4, :A5, 2, volume: 6 + step) })])
  end

  private def fm_score
    Score.new(tempo: 60, ticks_per_beat: 24, length: 40, plays_once: true,
              parts: [Score::Part.new(plays: bell, notes: [note(0, :C4, 14, volume: 12), note(16, :E4, 20, volume: 8)]),
                      Score::Part.new(plays: organ, notes: [note(2, :C3, 10, volume: 15), note(14, :G3, 10, instrument: bell, volume: 11)]),
                      Score::Part.new(notes: [note(0, :G4, 40, volume: 10)])])
  end

  private def fall_score
    Score.new(tempo: 60, ticks_per_beat: 24, length: 40, plays_once: true,
              parts: [Score::Part.new(notes: [note(1, :A4, 12, volume: 15, fall: { steps: 4, every: 2, after: 3 }), note(20, :A4, 10, volume: 14, fall: { steps: 3, every: 2, after: 2 })]),
                      Score::Part.new(notes: [note(0, :C4, 40, volume: 12)])])
  end

  private def fade_score
    Score.new(tempo: 60, ticks_per_beat: 24, length: 40, plays_once: true,
              parts: [Score::Part.new(plays: :noise, decay: :fast, volume: 15, notes: [note(1, :A5, 14, volume: 15), note(22, :A5, 10, volume: 12)]),
                      Score::Part.new(notes: [note(0, :C4, 40, volume: 12)])])
  end

  # The game plays the first song on its third pass and sets the music volume as +levels+ says: a
  # percentage for each pass number, or a block of the pass number for a volume that moves every
  # pass. +hold_at+ and +release_at+ hold the music.
  private def program_of(score, levels: { 10 => 50, 24 => 100 }, hold_at: nil, release_at: nil, silent_stops: false, &moving)
    mover = moving
    game = VBlank.game("Z80 LEVEL", consoles: %i[genesis]) do
      enable_sound
      sound_driver interrupts_per_second: WAKES, silent_music_stops_ticks: silent_stops
      tunes = songs :music, [score]
      count = 0
      game_loop do
        tunes.play 0 if count == 2
        hold_music if count == hold_at
        release_music if count == release_at
        music_volume levels.fetch(count) if levels.key?(count)
        music_volume mover.call(count) if mover && count >= 2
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

  private def assert_logs_alike(score, at_least: 20, **options, &moving)
    program = program_of(score, **options, &moving)
    z80 = z80_log(program)
    interpreter = interpreter_log(program)

    assert_operator z80.size, :>=, at_least
    assert_equal interpreter.first(z80.size), z80.first(interpreter.size)
    z80
  end

  private def loudnesses(log) = log.select { |entry| entry.first == :loudness }

  def test_a_level_change_during_square_notes_logs_what_the_interpreter_logs
    z80 = assert_logs_alike(square_score)

    assert_includes loudnesses(z80).map(&:last), 4
  end

  def test_a_level_change_during_noise_hits_logs_what_the_interpreter_logs
    z80 = assert_logs_alike(noise_score)

    assert_operator loudnesses(z80).count { |entry| entry[1] == Genesis::ChipWrites::NOISE_VOICE + 1 }, :>=, 4
  end

  def test_a_level_change_during_fm_notes_logs_what_the_interpreter_logs
    z80 = assert_logs_alike(fm_score)

    assert_operator loudnesses(z80).count { |entry| Genesis::ChipWrites.fm_channel?(entry[1]) }, :>=, 4
  end

  # A level that is nought and then comes back: the voices are logged at nought, not skipped.
  def test_a_level_of_nought_and_back_logs_what_the_interpreter_logs
    z80 = assert_logs_alike(square_score, levels: { 8 => 0, 20 => 100 })

    assert_includes loudnesses(z80).map(&:last), 0
  end

  def test_music_volume_while_the_music_is_held_logs_what_the_interpreter_logs
    z80 = assert_logs_alike(square_score, hold_at: 6, release_at: 40, levels: { 10 => 50, 24 => 25 })
    unheld = z80_log(program_of(square_score, levels: { 10 => 50, 24 => 25 }))

    assert_operator z80.size, :<, unheld.size
  end

  def test_a_music_fade_out_and_in_logs_what_the_interpreter_logs
    assert_logs_alike(square_score, levels: {}, at_least: 30) { |pass| ((pass - 4) % 40) < 20 ? [100 - ((pass - 4) % 20 * 5), 0].max : [(pass - 4) % 20 * 5, 100].min }
  end

  def test_a_music_fade_over_fm_and_noise_logs_what_the_interpreter_logs
    [fm_score, noise_score].each do |score|
      assert_logs_alike(score, levels: {}, at_least: 30) { |pass| [100 - (pass * 3), 0].max }
    end
  end

  # A fall's or a fade's note is left alone by a level change until the part's next note.
  def test_a_level_change_during_a_fall_logs_what_the_interpreter_logs
    z80 = assert_logs_alike(fall_score, levels: { 12 => 50, 26 => 100 }, at_least: 15)

    assert_operator loudnesses(z80).size, :>=, 4
  end

  def test_a_level_change_during_a_fade_logs_what_the_interpreter_logs
    assert_logs_alike(fade_score, levels: { 12 => 50, 26 => 100 })
  end

  def test_a_song_started_after_the_level_is_set_plays_at_it
    program = program_of(square_score, levels: { 0 => 25 })

    assert_logs_alike(square_score, levels: { 0 => 25 })
    assert_equal [:loudness, 1, 2], loudnesses(z80_log(program)).first.first(3)
  end

  def test_the_checked_run_passes_games_that_change_the_music_volume
    [square_score, noise_score, fm_score, fall_score, fade_score].each do |score|
      run = Driver.with_clock_driver_built(plays_songs: true) { Genesis::CheckedRun.new.run(program_of(score, levels: { 12 => 50, 26 => 100 }), frames: FRAMES) }

      assert_operator loudnesses(run.z80_log.entries).size, :>=, 4
    end
  end

  def test_the_checked_run_passes_a_music_fade_and_a_hold
    run = Driver.with_clock_driver_built(plays_songs: true) do
      Genesis::CheckedRun.new.run(program_of(fm_score, levels: {}, hold_at: 14, release_at: 30) { |pass| [100 - (pass * 2), 0].max }, frames: FRAMES)
    end

    assert_operator loudnesses(run.z80_log.entries).size, :>=, 8
  end

  # A level taken a few passes late is a different song.
  def test_a_level_a_few_passes_late_is_not_the_interpreters_song
    z80 = z80_log(program_of(square_score, levels: { 10 => 50 }))

    refute_equal interpreter_log(program_of(square_score, levels: { 30 => 50 })).first(z80.size), z80
  end

  private def fading_level(pass, behind: 0, step: 4) = [100 - ((pass - behind) * step), 0].max

  # A music fade that is a pass behind the interpreter's, or whose step is one off, logs other
  # volumes.
  def test_a_music_fade_a_pass_late_is_not_the_interpreters_song
    z80 = z80_log(program_of(square_score, levels: {}) { |pass| fading_level(pass) })

    refute_equal interpreter_log(program_of(square_score, levels: {}) { |pass| fading_level(pass, behind: 1) }).first(z80.size), z80
  end

  def test_a_music_fade_a_step_wrong_is_not_the_interpreters_song
    z80 = z80_log(program_of(fm_score, levels: {}) { |pass| fading_level(pass) })

    refute_equal interpreter_log(program_of(fm_score, levels: {}) { |pass| fading_level(pass, step: 5) }).first(z80.size), z80
  end

  # The chips hold the level: a square voice's loudness for a sounding note and an FM voice's
  # carriers, which the checked run reads at the end of each pass.
  private def checked_run_with_chip_reads_changed(score, &change)
    run = Class.new(Genesis::CheckedRun) { define_method(:chip_reads) { super().map(&change) } }
    Driver.with_clock_driver_built(plays_songs: true) { run.new.run(program_of(score, levels: { 12 => 50, 26 => 100 }), frames: FRAMES) }
  end

  def test_a_square_voice_one_step_off_the_level_is_named_by_the_checked_run
    register = Chip.psg_volume_register(0)
    changed = false
    failure = assert_raises(VBlank::IR::Backends::RunComparison::Disagreement) do
      checked_run_with_chip_reads_changed(square_score) do |logged, (psg, fm)|
        next [logged, [psg, fm]] if changed || psg[register] == 0x0F

        changed = true
        [logged, [psg.dup.tap { |registers| registers[register] = (registers[register] + 1) & 0x0F }, fm]]
      end
    end

    assert changed
    assert_match(/holds/, failure.message)
  end

  # An FM voice whose level went to a different operator than a carrier is not the level's.
  def test_an_fm_voice_with_a_non_carrier_level_changed_is_named_by_the_checked_run
    changed = false
    carrier = Chip.fm_register(Chip::OPERATOR_LEVEL, 0, Chip::OPERATOR_PLACES[3])
    failure = assert_raises(VBlank::IR::Backends::RunComparison::Disagreement) do
      checked_run_with_chip_reads_changed(fm_score) do |logged, (psg, fm)|
        next [logged, [psg, fm]] if changed || logged < 30 # after the level has reached the voices

        changed = true
        copy = fm.dup
        copy.setbyte(carrier, (copy.getbyte(carrier) + 4) & 0x7F)
        [logged, [psg, copy]]
      end
    end

    assert changed
    assert_match(/holds/, failure.message)
  end

  # A note that falls, struck below the full level, starts from the attenuation of its volume at the
  # level (the [:loudness ...] the interpreter logs after it) and drops from there; the checked run
  # holds the voice to that (ChipWrites.falling_after).
  private def slow_fall_score
    Score.new(tempo: 60, ticks_per_beat: 24, length: 30, plays_once: true,
              parts: [Score::Part.new(notes: [note(1, :A4, 20, volume: 12, fall: { steps: 3, every: 6, after: 12 })]),
                      Score::Part.new(notes: [note(0, :C4, 30, volume: 12)])])
  end

  def test_the_checked_run_holds_a_fall_struck_at_a_reduced_level_to_the_level
    [slow_fall_score, fall_score, fade_score].each do |score|
      run = Driver.with_clock_driver_built(plays_songs: true) { Genesis::CheckedRun.new.run(program_of(score, levels: { 0 => 50, 40 => 25 }), frames: FRAMES) }

      assert_includes loudnesses(run.z80_log.entries).map(&:last), 6
    end
  end

  # The nearest wrong player: the voice struck at the volume as written, not at the level.
  def test_a_fall_that_starts_at_the_unscaled_attenuation_is_named_by_the_checked_run
    register = Chip.psg_volume_register(0)
    unscaled = Chip::ATTENUATION.fetch(12)
    scaled = Chip::ATTENUATION.fetch(6)
    changed = false
    failure = assert_raises(VBlank::IR::Backends::RunComparison::Disagreement) do
      run = Class.new(Genesis::CheckedRun) do
        define_method(:chip_reads) do
          super().map do |logged, (psg, fm)|
            next [logged, [psg, fm]] unless !changed && psg[register] == scaled

            changed = true
            [logged, [psg.dup.tap { |registers| registers[register] = unscaled }, fm]]
          end
        end
      end
      Driver.with_clock_driver_built(plays_songs: true) { run.new.run(program_of(slow_fall_score, levels: { 0 => 50 }), frames: FRAMES) }
    end

    assert changed
    assert_match(/falling voice/, failure.message)
  end

  # A note that names its own attenuation keeps it at the full level, and takes the level's
  # volume below it.
  def test_the_checked_run_holds_a_note_that_names_an_attenuation_to_the_level
    score = Score.new(tempo: 60, ticks_per_beat: 24, length: 30, plays_once: true,
                      parts: [Score::Part.new(notes: [note(1, :A4, 8, attenuation: 5), note(12, :A4, 10, attenuation: 3, fall: { steps: 2, every: 4, after: 4 })]),
                              Score::Part.new(notes: [note(0, :C4, 30, volume: 12)])])
    [{ 0 => 100 }, { 0 => 50 }, { 0 => 100, 10 => 25 }].each do |levels|
      Driver.with_clock_driver_built(plays_songs: true) { Genesis::CheckedRun.new.run(program_of(score, levels: levels), frames: FRAMES) }
    end
  end

  # `silent_music_stops_ticks: true`: while the game's music volume is nought the song's count
  # stands still, so the tune stops where it is and carries on when the volume comes back
  # (Reference::Player#step_tempo_counts).
  def test_a_silent_music_that_stops_the_ticks_logs_what_the_interpreter_logs
    z80 = assert_logs_alike(square_score, levels: { 8 => 0, 30 => 100 }, silent_stops: true)
    running = z80_log(program_of(square_score, levels: { 8 => 0, 30 => 100 }))

    refute_equal running, z80
  end

  def test_the_checked_run_passes_a_silent_music_that_stops_the_ticks
    Driver.with_clock_driver_built(plays_songs: true) do
      Genesis::CheckedRun.new.run(program_of(fm_score, levels: { 8 => 0, 30 => 100 }, silent_stops: true), frames: FRAMES)
    end
  end

  # A game that does not ask for it keeps counting at nought.
  def test_a_music_that_does_not_stop_the_ticks_keeps_counting_at_nought
    program = program_of(square_score, levels: { 8 => 0, 30 => 100 })

    assert_equal interpreter_log(program).first(20), z80_log(program).first(20)
  end

  # A note that swells in under the music volume (IR::Tunes::Swell): struck at the volume at the
  # level, counted a wake at a time, held at the loudest the level allows and swelling on again
  # where
  # the level rises (Reference::Player#step_swells). The log names each hold and each strike.
  private def swell_score
    Score.new(tempo: 60, ticks_per_beat: 24, length: 40, plays_once: true,
              parts: [Score::Part.new(swell: :fast, notes: [note(0, :C4, 14, volume: 3), note(16, :E4, 10, volume: 0), note(28, :G4, 10, volume: 15)]),
                      Score::Part.new(notes: [note(0, :C4, 40, volume: 12)])])
  end

  def test_a_swelling_note_under_the_music_volume_logs_what_the_interpreter_logs
    [{ 0 => 50 }, { 0 => 100 }, { 6 => 50, 14 => 100, 30 => 25 }, { 4 => 0, 12 => 100 }].each do |levels|
      z80 = assert_logs_alike(swell_score, levels: levels, at_least: 10)

      assert_operator loudnesses(z80).size, :>=, 3
    end
  end

  def test_the_checked_run_holds_a_swelling_note_under_the_music_volume_to_the_interpreter
    [{ 0 => 50 }, { 6 => 50, 14 => 100, 30 => 25 }].each do |levels|
      Driver.with_clock_driver_built(plays_songs: true) { Genesis::CheckedRun.new.run(program_of(swell_score, levels: levels), frames: FRAMES) }
    end
  end

  # Both square voices swelling at once, at different rates and holding at the level at different
  # moments: each voice's swell is its own record, so one that steps the other's bytes, or none, is
  # a different log.
  private def two_swells_score
    Score.new(tempo: 60, ticks_per_beat: 24, length: 40, plays_once: true,
              parts: [Score::Part.new(swell: :fast, notes: [note(0, :C4, 14, volume: 3), note(16, :E4, 10, volume: 0)]),
                      Score::Part.new(swell: :slow, notes: [note(2, :G4, 12, volume: 1), note(18, :A4, 12, volume: 6)])])
  end

  def test_a_swell_on_each_square_voice_logs_what_the_interpreter_logs
    [{ 0 => 50 }, { 6 => 50, 14 => 100, 30 => 25 }].each do |levels|
      z80 = assert_logs_alike(two_swells_score, levels: levels, at_least: 10)

      assert_equal [1, 2], z80.select { |entry| entry.first == :loudness }.map { |entry| entry[1] }.uniq.sort
    end
  end

  def test_the_checked_run_holds_a_swell_on_each_square_voice_to_the_interpreter
    [{ 0 => 50 }, { 6 => 50, 14 => 100, 30 => 25 }].each do |levels|
      Driver.with_clock_driver_built(plays_songs: true) { Genesis::CheckedRun.new.run(program_of(two_swells_score, levels: levels), frames: FRAMES) }
    end
  end

  # A swell climbing a wake late (a tick's wake, not each wake's) is a different count.
  def test_a_swell_on_the_wrong_wake_is_named_by_the_checked_run
    register = Chip.psg_volume_register(0)
    changed = false
    failure = assert_raises(VBlank::IR::Backends::RunComparison::Disagreement) do
      run = Class.new(Genesis::CheckedRun) do
        define_method(:chip_reads) do
          super().map do |logged, (psg, fm)|
            next [logged, [psg, fm]] if changed || psg[register] == Chip::SILENT || psg[register] == 0

            changed = true
            [logged, [psg.dup.tap { |registers| registers[register] = (registers[register] + 2) & 0x0F }, fm]]
          end
        end
      end
      Driver.with_clock_driver_built(plays_songs: true) { run.new.run(program_of(swell_score, levels: { 0 => 100 }), frames: FRAMES) }
    end

    assert changed
    assert_match(/voice/, failure.message)
  end

  # One long note swelling in from nothing, so the whole climb is on the chip when each pass ends:
  # the loudness at every read says how many 256ths of a 64th were counted a wake, down to the low
  # byte of Tunes::COUNTED_A_FRAME. A rate a few 256ths off climbs a wake early or late somewhere
  # along the way.
  private def long_swell_score(step)
    Score.new(tempo: 60, ticks_per_beat: 24, length: 44, plays_once: true,
              parts: [Score::Part.new(swell: step, notes: [note(0, :C4, 44, volume: 0)]),
                      Score::Part.new(notes: [note(0, :C4, 44, volume: 12)])])
  end

  def test_the_checked_run_holds_a_long_swell_to_the_interpreters_rate_at_every_step
    [1, 2, 3, 5, 7].each do |step|
      run = Driver.with_clock_driver_built(plays_songs: true) { Genesis::CheckedRun.new.run(program_of(long_swell_score(step), levels: { 0 => 100 }), frames: FRAMES) }

      assert_operator run.z80_log.entries.size, :>=, 2
    end
  end

  def test_a_note_that_swells_and_slides_under_the_music_volume_is_still_refused
    score = Score.new(tempo: 60, ticks_per_beat: 24, length: 8, plays_once: true,
                      parts: [Score::Part.new(swell: :fast, slide_down: :fast, notes: [note(0, :C4, 4, volume: 5)])])
    error = assert_raises(Genesis::Lowering::NotMadeYet) do
      Driver.with_clock_driver_built(plays_songs: true) { Genesis::HeadlessRun.new.run(program_of(score), frames: 10) }
    end

    assert_match(/swells and slides/, error.message)
  end
end
