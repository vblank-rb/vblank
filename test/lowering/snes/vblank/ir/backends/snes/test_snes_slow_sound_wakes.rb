# frozen_string_literal: true

require "test_helper"
require "stringio"

# A Super Nintendo game on a sound driver's timer whose dearest wake, by the build's sum
# (SNES::EffectWakeCost), does not end inside one tick of the timer. A wake that runs long makes
# the sound late: each effect asked once is still played. So the game builds, and the build warns.
class TestSNESSlowSoundWakes < Minitest::Test
  SNES = VBlank::IR::Backends::SNES
  Score = VBlank::Audio::Score
  WAKES = Rational(8000, 96)
  ASKED_AT = 30

  # +count+ effects of one held note on +parts+ recorded parts, all asked on one pass, with at most +limit+ of them
  # running at once where it is named.
  private def game(count:, limit: nil, parts: 1)
    notes = [Score::Note.new(at: 0, key: :C5, length: 3)]
    effects = (0...count).to_h do |number|
      [:"e#{number}", Score.new(tempo: 120, parts: Array.new(parts) { Score::Part.new(plays: :organ, notes: notes) })]
    end
    cap = limit ? { effects_at_once: limit } : {}
    VBlank.game("SLOW WAKES", consoles: %i[snes]) do
      screen :bitmap
      sound_driver interrupts_per_second: WAKES, **cap
      instrument :organ, pcm: [50, -50] * 400, rate: 8000, note: :C4, holds_from: 0
      sfx = sound_effects :sfx, effects
      pass = 0
      game_loop do
        pass += 1
        effects.each_key { |name| sfx.play name } if pass == ASKED_AT
        wait_vblank
      end
    end
  end

  private def warnings(program)
    backend = SNES.new
    backend.build(program)
    backend.findings.select { |finding| finding.check == :snes_slow_sound_wake }
  end

  # The longest wake of +built+ in ticks of its timer, by the sound program's phase marks.
  private def longest_wake_in_ticks(built, frames: 90)
    rom = SNES::Runtime::SoundProgram.marking_phases do
      built.build_rom(console: :snes, out: StringIO.new, err: StringIO.new, profile: false, from_cache: false)
    end
    path = File.join(Dir.mktmpdir, "marked.sfc")
    rom.write(path)
    clock = SNES::Runtime::SoundProgram.timer_clock(built.program(console: :snes))
    tick = clock.target * SNES::EffectWakeCost::CYCLES_A_COUNT / SNES::EffectWakeCost::CYCLES_A_SAMPLE.to_f
    wake_lengths_in_samples(path, frames).max / tick
  end

  private def wake_lengths_in_samples(path, frames)
    VBlank::Diagnostics::Emulator.load_snes!
    phases = SNES::Runtime::SoundProgram::PHASES.invert
    probe = VBlank::Playthroughs::Probe.new(path)
    probe.watch_sound
    lengths = []
    began = nil
    frames.times do
      probe.step(1)
      probe.sound_writes.each do |write|
        next unless write.chip == :dsp && write.address == SNES::Runtime::SoundProgram::PHASE_MARK
        next if phases[write.value].to_s.start_with?("blank_")

        began ||= write.sample.to_f
        next unless phases[write.value] == :wake_ended

        lengths << (write.sample.to_f - began)
        began = nil
      end
    end
    lengths
  end

  # What +run+ played: the effects asked and the notes struck, each by name. A note's rest is
  # logged later, at a wake this test does not wait for.
  private def played(run)
    run.audio.select { |entry| entry.first == :sound_effect || (entry.first == :note && entry[2].positive?) }.sort_by(&:inspect)
  end

  private def assert_every_effect_plays(count, past_ticks:)
    built = game(count: count, limit: count)
    program = built.program(console: :snes)

    assert_operator longest_wake_in_ticks(built), :>, past_ticks, "the case this test is about"
    cartridge = SNES::HeadlessRun.new.run(program, frames: 200)
    answer = VBlank::IR::Backends::Reference.new.run(program, frames: 200)

    assert_equal count, played(cartridge).count { |entry| entry.first == :sound_effect }
    assert_equal played(answer), played(cartridge)
  end

  def test_every_effect_asked_plays_where_a_wake_runs_past_one_tick
    assert_every_effect_plays(16, past_ticks: 1)
  end

  def test_every_effect_asked_plays_where_a_wake_runs_past_two_ticks
    assert_every_effect_plays(40, past_ticks: 2)
  end

  def test_a_cap_the_game_names_over_what_fits_is_kept_and_warned_about
    program = game(count: 16, limit: 12).program(console: :snes)
    most = SNES::EffectWakeCost.most_at_once_that_fits(program)
    found = warnings(program)

    assert_equal 12, VBlank::IR::Tunes.effects_at_once(program)
    assert_equal [:warning], found.map(&:severity)
    assert_match(/can fall behind/, found.first.message)
    assert_match(/About #{most} at once/, found.first.message)
    assert_match(/`effects_at_once: #{most}` can hold that/, found.first.message)
  end

  def test_a_game_where_not_one_effect_fits_builds_with_no_cap_and_says_so
    program = game(count: 10, parts: 8).program(console: :snes)

    assert_nil VBlank::IR::Tunes.effects_at_once(program)
    message = warnings(program).first.message

    assert_match(/can fall behind when much plays at once/, message)
    refute_match(/effects_at_once|stays? in time/, message, "no cap is known to help")
  end

  # A song on +parts+ recorded parts and no effects, on a driver waking +rate+ times a second.
  # +rate+ nil for a driver the game gives no rate.
  private def song_game(parts:, rate:)
    notes = [Score::Note.new(at: 0, key: :C4, length: 1), Score::Note.new(at: 1, key: :E4, length: 1)]
    tune = Score.new(tempo: 120, parts: Array.new(parts) { Score::Part.new(plays: :organ, notes: notes) })
    VBlank.game("SLOW SONG", consoles: %i[snes]) do
      screen :bitmap
      rate ? sound_driver(interrupts_per_second: rate) : sound_driver
      instrument :organ, pcm: [50, -50] * 400, rate: 8000, note: :C4, holds_from: 0
      music = songs :music, { tune: tune }
      pass = 0
      game_loop do
        pass += 1
        music.play :tune if pass == ASKED_AT
        wait_vblank
      end
    end
  end

  def test_songs_too_dear_for_the_rate_name_it_and_a_slower_one
    message = warnings(song_game(parts: 8, rate: Rational(8000, 48)).program(console: :snes)).first.message

    assert_match(/`interrupts_per_second:` 166\.7/, message)
    assert_match(/A slower rate/, message)
  end

  def test_songs_too_dear_for_the_consoles_own_rate_name_no_rate_the_game_did_not_write
    message = warnings(song_game(parts: 8, rate: nil).program(console: :snes)).first.message

    assert_match(/can fall behind/, message)
    refute_match(/\d/, message)
  end

  # A game that names no rate: a song of three or +fourth+ four parts that fades out and in where
  # +fade+, and +effects+ effects, each asked on the passes +asked+ answers true for.
  private def plain_driver_game(effects:, asked:, fourth: false, fade: true)
    notes = [Score::Note.new(at: 0, key: :C5, length: 3)]
    chimes = (0...effects).to_h { |number| [:"e#{number}", Score.new(tempo: 120, parts: [Score::Part.new(notes: notes)])] }
    VBlank.game("PLAIN WAKES", consoles: %i[snes]) do
      screen :bitmap
      sound_driver
      song(:tune) do
        tempo 150
        voice(:lead) { decay :slow; note :C4, :quarter; note :E4, :quarter }
        voice(:second) { note :G4, :quarter; note :C5, :quarter }
        voice(:bass, plays: :wave) { note :C3, :half }
        voice(:drum, plays: :noise) { note :C3, :quarter; note :C3, :quarter } if fourth
      end
      sfx = sound_effects :sfx, chimes
      play_song :tune
      pass = 0
      game_loop do
        pass += 1
        if fade
          fade_music_out frames: 40 if pass == 30
          fade_music_in frames: 40 if pass == 75
        end
        chimes.each_key { |name| sfx.play name } if asked.call(pass)
      end
    end
  end

  # The cartridge plays +built+ as the interpreter does, each wake on the driver's clock.
  private def assert_wakes_keep_time(built, frames:)
    assert_operator longest_wake_in_ticks(built, frames: frames), :<, 1.0
    SNES::CheckedRun.new.run(built.program(console: :snes), frames: frames)
  end

  # The song's beat is 24 frames, so effects asked every thirteenth pass come at every place in it.
  def test_the_consoles_own_rate_keeps_four_parts_with_effects_asked_all_through_the_beat
    assert_wakes_keep_time(plain_driver_game(effects: 6, fourth: true, asked: ->(pass) { (pass % 13).zero? }), frames: 340)
  end

  def test_the_consoles_own_rate_keeps_four_parts_with_an_effect_asked_on_every_pass
    assert_wakes_keep_time(plain_driver_game(effects: 1, fourth: true, asked: ->(pass) { pass.between?(20, 56) }), frames: 90)
  end

  def test_the_consoles_own_rate_keeps_three_parts_with_six_effects_asked_on_every_pass
    assert_wakes_keep_time(plain_driver_game(effects: 6, asked: ->(pass) { pass.between?(20, 56) }), frames: 90)
  end

  # No part here has notes on neighbouring ticks, and no two wakes in a row tick the song, so no
  # wake both plays a part and reads it, and the build's sum does not warn of a game whose wakes
  # keep time.
  def test_a_game_whose_parts_have_no_notes_on_neighbouring_ticks_is_not_warned_about
    built = plain_driver_game(effects: 3, fade: false, asked: ->(pass) { pass == ASKED_AT })
    program = built.program(console: :snes)

    assert_empty warnings(program)
    assert_wakes_keep_time(built, frames: 90)
  end

  # A song on two parts, and one effect written at 960 ticks a second, asked every thirteenth
  # pass, on a driver the game gives no rate.
  private def fast_effect_game
    notes = [Score::Note.new(at: 0, key: :C5, length: 3), Score::Note.new(at: 6, key: :E5, length: 3)]
    zap = Score.new(tempo: 960 * 60 / 24, plays_once: true, parts: [Score::Part.new(notes: notes)])
    VBlank.game("FAST EFFECT", consoles: %i[snes]) do
      screen :bitmap
      sound_driver
      song(:tune) do
        tempo 150
        voice(:lead) { note :C4, :eighth; note :E4, :eighth }
        voice(:second) { note :G4, :eighth; note :C5, :eighth }
      end
      sfx = sound_effects :sfx, { zap: zap }
      play_song :tune
      pass = 0
      game_loop do
        pass += 1
        sfx.play :zap if (pass % 13).zero?
      end
    end
  end

  def test_an_effect_written_faster_than_the_consoles_own_rate_keeps_the_wakes_in_time
    assert_wakes_keep_time(fast_effect_game, frames: 90)
  end

  # Two songs in turn, each on four parts with a note on every tick, so a wake that plays the
  # parts reads them all again for the next.
  private def every_tick_game
    keys = %i[C4 E4 G4 C5]
    tunes = %i[first second].each_with_index.to_h do |name, turn|
      parts = %i[tone tone wave noise].each_with_index.map do |kind, number|
        note = Score::Note.new(at: 0, key: keys[(turn + number) % 4], length: 1)
        Score::Part.new(notes: [note], **(kind == :tone ? {} : { plays: kind }))
      end
      [name, Score.new(tempo: 150, ticks_per_beat: 4, parts: parts)]
    end
    VBlank.game("EVERY TICK", consoles: %i[snes]) do
      screen :bitmap
      sound_driver interrupts_per_second: Rational(8000, 49)
      music = songs :music, tunes
      music.play :first
      pass = 0
      game_loop do
        pass += 1
        music.play :second if pass % 22 == 11
        music.play :first if (pass % 22).zero?
      end
    end
  end

  def test_parts_with_a_note_on_every_tick_are_warned_about_where_their_reads_overrun_the_wake
    assert_match(/can fall behind/, warnings(every_tick_game.program(console: :snes)).first&.message.to_s)
  end

  # Six effects started again on every pass, over four parts, can still run past a period of the
  # console's own rate. The build says the sound can fall behind.
  def test_the_dearest_plain_game_is_still_warned_about
    program = plain_driver_game(effects: 6, fourth: true, asked: ->(pass) { pass.between?(20, 56) }).program(console: :snes)

    assert_match(/can fall behind/, warnings(program).first.message)
  end

  def test_a_game_that_fits_is_not_warned_about_and_the_sum_changes_none_of_its_bytes
    built = game(count: 3)
    program = built.program(console: :snes)
    unchecked = SNES::EffectWakeCost.passing_over { SNES.new.build(built.program(console: :snes)) }

    assert_empty warnings(program)
    assert_equal unchecked.bytes, SNES.new.build(program).bytes
  end
end
