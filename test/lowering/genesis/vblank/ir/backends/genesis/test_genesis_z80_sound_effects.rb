# frozen_string_literal: true

require "test_helper"

# Named sound effects with the Z80 playing the songs (Runtime::ClockEffects): each asked for
# effect starts at its wake, sounds above or below the song by its rank, cuts the one of its group
# that is sounding or does not play when it has the lower priority, and lets its voices go at its
# end. The Z80's sound log must equal the interpreter's, and the checked run (the chip's writes
# against what the log means) must pass. A game with sound effects is built with holds_voices.
class TestGenesisZ80SoundEffects < Minitest::Test
  Genesis = VBlank::IR::Backends::Genesis
  Driver = Genesis::Runtime::ClockDriver
  Score = VBlank::Audio::Score

  WAKES = 50
  FRAMES = 140

  private def note(at, key, length = 1, **options) = Score::Note.new(at: at, key: key, length: length, **options)

  private def part(*notes, **options) = Score::Part.new(notes: notes, **options)

  # A song with a note on the first square voice from tick 0 for +length+ ticks and a ruler on the
  # second.
  # A song whose lead sounds a new note every +every+ ticks, each wobbling, so the song sets a
  # wobble again and again.
  private def song_of_wobbling_notes(length: 60, every: 6)
    wobble = { depth: :wide, speed: :fast, after: 1 }
    lead = part(*(0...(length / every)).map { |number| note(number * every, number.even? ? :C4 : :E4, every - 1) }, volume: 8, vibrato: wobble)
    Score.new(tempo: 60, ticks_per_beat: 24, length: length, plays_once: true, parts: [lead, part(note(0, :G4, length - 2, volume: 5))])
  end

  private def song(length: 60, priority: 0, wobble: false)
    lead = wobble ? part(note(0, :C4, length - 2), volume: 8, vibrato: { depth: :wide, speed: :fast, after: 1 }) : part(note(0, :C4, length - 2), volume: 8)
    ruler = part(*(0...length).map { |tick| note(tick, tick.even? ? :E5 : :F5, 1, volume: 5) })
    Score.new(tempo: 60, ticks_per_beat: 24, length: length, plays_once: true, priority: priority, parts: [lead, ruler])
  end

  # An effect with a note of +length+ ticks on each of its parts' voices, `squares` first square
  # voices.
  private def effect(key: :A5, length: 6, parts: 1, priority: 0, group: nil, noise: false, volume: 12, **part_options)
    squares = Array.new(parts) { part(note(0, key, length - 1, volume: volume), note(length - 1, :C6, 1, volume: volume), **part_options) }
    squares << part(note(1, :C4, 2, volume: volume), plays: :noise, decay: :none) if noise
    Score.new(tempo: 60, ticks_per_beat: 24, length: length, plays_once: true, priority: priority, group: group, parts: squares)
  end

  # An effect whose first part is the noise voice's, so the voices it holds were first held noise,
  # then square: the order it
  # logs them in as it ends.
  private def noise_then_square
    Score.new(tempo: 60, ticks_per_beat: 24, length: 6, plays_once: true, parts: [part(note(0, :C4, 6, volume: 12), plays: :noise, decay: :none), part(note(0, :A4, 6, volume: 12))])
  end

  # Plays +effects+ (a hash, the first played first) at the ticks of +asks+ (which effect from
  # which count), over the song (or none) started at count 2.
  private def program_of(effects:, asks:, song: nil, holds_at: nil)
    tune = song
    game = VBlank.game("Z80 EFFECTS", consoles: %i[genesis]) do
      enable_sound
      sound_driver interrupts_per_second: WAKES
      tunes = songs :music, [tune] if tune
      sfx = sound_effects :sfx, effects
      count = 0
      game_loop do
        tunes.play 0 if tune && count == 2
        hold_music if holds_at && count == holds_at
        asks.each { |at, name| sfx.play name if count == at }
        count += 1
        wait_vblank
      end
    end
    game.program(console: :genesis)
  end

  private def z80_log(program) = Driver.with_clock_driver_built(plays_songs: true, holds_voices: true) { Genesis::HeadlessRun.new.run(program, frames: FRAMES) }.z80_log.entries

  private def interpreter_log(program) = Reference.new.run(program, frames: FRAMES).audio

  private def assert_plays_as_the_interpreter(program, at_least: 8)
    z80 = z80_log(program)
    interpreter = interpreter_log(program)

    assert_operator z80.size, :>=, at_least
    assert_equal interpreter.first(z80.size), z80.first(interpreter.size)
  end

  private def assert_checked_run_passes(program)
    Driver.with_clock_driver_built(plays_songs: true, holds_voices: true) { Genesis::CheckedRun.new.run(program, frames: FRAMES) }
  end

  def test_an_effect_alone_starts_sounds_and_lets_its_voice_go_as_the_interpreter_does
    program = program_of(effects: { hit: effect }, asks: { 6 => :hit })

    assert_plays_as_the_interpreter(program)
    assert_includes z80_log(program), [:sound_effect, :"sfx.hit"]
    assert_includes z80_log(program), [:note, :"sfx.hit", 0]
  end

  def test_the_checked_run_passes_an_effect_alone
    assert_checked_run_passes(program_of(effects: { hit: effect }, asks: { 6 => :hit }))
  end
  # Each case: a name, and a program that both players must play alike, and the checked run.
  private def case_program(name)
    case name
    when :over_the_songs_note then program_of(effects: { hit: effect }, song: song, asks: { 10 => :hit })
    when :on_both_squares then program_of(effects: { hit: effect(parts: 2) }, song: song, asks: { 10 => :hit })
    when :with_a_noise_part then program_of(effects: { boom: effect(noise: true) }, song: song, asks: { 8 => :boom })
    when :asked_again then program_of(effects: { hit: effect(length: 12) }, song: song, asks: { 8 => :hit, 14 => :hit })
    when :priorities
      program_of(effects: { low: effect(key: :A4, length: 14), high: effect(key: :G5, length: 6, priority: 3) }, song: song, asks: { 8 => :low, 11 => :high })
    when :group_cut
      program_of(effects: { low: effect(key: :A4, length: 14, group: :voice), high: effect(key: :G5, length: 6, priority: 3, group: :voice) }, song: song, asks: { 8 => :low, 11 => :high })
    when :group_refused
      program_of(effects: { low: effect(key: :A4, length: 6, group: :voice), high: effect(key: :G5, length: 14, priority: 3, group: :voice) }, song: song, asks: { 8 => :high, 11 => :low })
    when :over_a_wobble then program_of(effects: { hit: effect }, song: song(wobble: true), asks: { 10 => :hit })
    when :song_sets_while_yielding
      program_of(effects: { shake: effect(length: 30, vibrato: { depth: :slight, speed: :slow, after: 2 }) }, song: song_of_wobbling_notes, asks: { 8 => :shake })
    when :held_tune_beside_a_wobbling_effect
      program_of(effects: { shake: effect(length: 30, vibrato: { depth: :wide, speed: :fast, after: 1 }) }, song: song_of_wobbling_notes, asks: { 12 => :shake }, holds_at: 8)
    when :noise_first then program_of(effects: { boom: noise_then_square }, asks: { 4 => :boom })
    when :no_song then program_of(effects: { hit: effect(parts: 2, noise: true) }, asks: { 4 => :hit, 9 => :hit })
    end
  end

  CASES = %i[over_the_songs_note on_both_squares with_a_noise_part asked_again priorities group_cut group_refused over_a_wobble no_song noise_first song_sets_while_yielding held_tune_beside_a_wobbling_effect].freeze

  # With no song to run past the end of the run, the whole log is the interpreter's, effect's end
  # and all.
  WHOLE_LOG_CASES = %i[no_song noise_first].freeze

  CASES.each do |name|
    define_method(:"test_#{name}_logs_what_the_interpreter_logs") do
      program = case_program(name)
      z80 = z80_log(program)
      interpreter = interpreter_log(program)

      assert_operator z80.size, :>=, 8
      assert_equal interpreter.first(z80.size), z80.first(interpreter.size)
      assert_equal interpreter, z80 if WHOLE_LOG_CASES.include?(name)
    end
  end

  # Every case is held to the retail driver's lateness for a PSG write by the checked run.
  CHECKED_CASES = CASES

  CHECKED_CASES.each do |name|
    define_method(:"test_the_checked_run_passes_#{name}") { assert_checked_run_passes(case_program(name)) }
  end
  # The entry and a part's bytes are read straight where they are not on the window's last page, and
  # by
  # :fetch there; a player built to read every block by :fetch (+slow_reads+) must make the same
  # log.
  %i[over_the_songs_note on_both_squares no_song].each do |name|
    define_method(:"test_reading_every_effect_by_fetch_logs_what_the_interpreter_logs_in_#{name}") do
      program = case_program(name)
      z80 = Driver.with_clock_driver_built(plays_songs: true, holds_voices: true, slow_reads: true) { Genesis::HeadlessRun.new.run(program, frames: FRAMES) }.z80_log.entries
      interpreter = interpreter_log(program)

      assert_operator z80.size, :>=, 8
      assert_equal interpreter.first(z80.size), z80.first(interpreter.size)
    end
  end

  # --- What a game with sound effects costs the Z80 ---

  # The T-states of each wake of the run, from its entry to its return, on the emulator's clock.
  private def wake_tstates(program)
    log = Driver.with_clock_driver_built(plays_songs: true, holds_voices: true, z80_log: true) { Genesis::HeadlessRun.new.run(program, frames: FRAMES) }.z80_log
    log.arrivals.each_index.filter_map do |at|
      next unless log.arrivals[at].kind == :wake

      ended = log.arrivals.drop(at + 1).find { |arrival| arrival.kind == :wake_returns }
      (ended.cycle - log.arrivals[at].cycle) / Driver::CYCLES_A_TSTATE if ended
    end
  end

  CASES.each do |name|
    define_method(:"test_no_wake_of_#{name}_takes_more_than_compiles_95th_percentile_tick") do
      assert_operator wake_tstates(case_program(name)).max, :<=, Driver::COMPILE_TICK_P95_TSTATES
    end
  end

  # The latest a PSG voice's loudness was written after its wake's overflow (cycles, on the
  # emulator's clock), in a game with sound effects, against the retail sound driver's 95th
  # percentile (Z80WakeOrder::PSG_VOLUME_LATE_BY_MOST, measured in Genesis Plus GX over the retail
  # driver's title tune). The figures are what this build makes, held with no slack so a change
  # that makes a write later fails even while it is under that bound.
  #
  # With a three-part song and an effect that is never asked for, the claim of each note and the
  # passes over the effects cost what 84,531 (the same song in a game with no effects) became.
  # Where an effect sounds over the song: one part, and two parts on both square voices; the
  # effects that start on a wake where the song also plays, that cut another, or have three parts,
  # are over the bound (see CHECKED_CASES).
  OUR_LATEST_PSG_VOLUME_WITH_EFFECTS = { unplayed: 97_806, over_the_songs_note: 116_115, on_both_squares: 149_835 }.freeze

  private def three_part_song
    Score.new(tempo: [[0, 60], [4, 120]], ticks_per_beat: 24, length: 8, loop_from: 2,
              parts: [Score::Part.new(notes: [note(0, :C4, 2), note(4, :E4, 1, volume: 7)]),
                      Score::Part.new(notes: [note(1, :G4, 3), note(5, :G4, 1, volume: 7), note(6, :A4, 1)]),
                      Score::Part.new(plays: :noise, decay: :none, notes: [note(1, :A5), note(3, :A5, 1, volume: 9)])])
  end

  private def latest_psg_volume_cycles(program, frames)
    run = Driver.with_clock_driver_built(plays_songs: true, holds_voices: true) { Genesis::HeadlessRun.new.run(program, frames: frames) }
    log = run.z80_log
    order = Genesis::Z80WakeOrder.new(moments: [], overflows: log.overflows, arrivals: [], blanks: [])
    order.key_write_lateness(run.sound_clock.sound_writes, starts: log.arrivals.first.cycle).map(&:late_by).max.round
  end

  private def unplayed_program
    tune = three_part_song
    unplayed = effect
    VBlank.game("Z80 EFFECT COST", consoles: %i[genesis]) do
      enable_sound
      sound_driver interrupts_per_second: WAKES
      tunes = songs :music, [tune]
      sound_effects :sfx, { chime: unplayed }
      count = 0
      game_loop do
        tunes.play 0 if count == 2
        count += 1
        wait_vblank
      end
    end.program(console: :genesis)
  end

  def test_a_game_with_effects_that_plays_none_writes_no_later_than_today
    assert_equal OUR_LATEST_PSG_VOLUME_WITH_EFFECTS.fetch(:unplayed), latest_psg_volume_cycles(unplayed_program, 120)
    assert_operator OUR_LATEST_PSG_VOLUME_WITH_EFFECTS.fetch(:unplayed), :<=, Genesis::Z80WakeOrder::PSG_VOLUME_LATE_BY_MOST
  end

  %i[over_the_songs_note on_both_squares].each do |name|
    define_method(:"test_an_effect_#{name}_writes_no_later_than_today_and_under_the_retail_bound") do
      latest = latest_psg_volume_cycles(case_program(name), FRAMES)

      assert_equal OUR_LATEST_PSG_VOLUME_WITH_EFFECTS.fetch(name), latest
      assert_operator latest, :<=, Genesis::Z80WakeOrder::PSG_VOLUME_LATE_BY_MOST
    end
  end

  # --- The table the player reads ---

  def test_the_table_has_each_effect_in_the_order_of_its_rank_with_its_group_priority_and_slots
    low = effect(key: :A4, group: :voice)
    high = effect(key: :G5, parts: 2, priority: 3, group: :voice)
    program = program_of(effects: { low: low, high: high }, song: song, asks: {})
    table = Genesis::Z80SongTable.new(program).data { |_entry| 7 }
    word = ->(at) { table[at] | (table[at + 1] << 8) }
    entries = word.call(Genesis::Z80SongTable::EFFECTS_PLACE_AT)
    first = table[entries, Genesis::Z80SongTable::EFFECT_ENTRY_BYTES]
    second = table[entries + Genesis::Z80SongTable::EFFECT_ENTRY_BYTES, Genesis::Z80SongTable::EFFECT_ENTRY_BYTES]

    assert_equal [1, 3, 2], [first[Genesis::Z80SongTable::EFFECT_GROUP_AT], first[Genesis::Z80SongTable::EFFECT_PRIORITY_AT], first[Genesis::Z80SongTable::EFFECT_PARTS_AT]], "the higher priority effect is first"
    assert_equal [1, 0, 1], [second[Genesis::Z80SongTable::EFFECT_GROUP_AT], second[Genesis::Z80SongTable::EFFECT_PRIORITY_AT], second[Genesis::Z80SongTable::EFFECT_PARTS_AT]]
    assert_equal Genesis::Runtime::ClockPlayer::EFFECT_CHANNEL_BASE & 0xFF, first[Genesis::Z80SongTable::EFFECT_SLOT_AT]
    assert_equal (Genesis::Runtime::ClockPlayer::EFFECT_CHANNEL_BASE & 0xFF) + (2 * Genesis::Runtime::ClockPlayer::CHANNEL_BYTES), second[Genesis::Z80SongTable::EFFECT_SLOT_AT]
    assert_operator word.call(Genesis::Z80SongTable::EFFECT_LISTS_PLACE_AT), :>, entries
  end

  def test_a_game_whose_effects_have_more_parts_than_the_player_has_room_for_is_refused_in_plain_words
    program = program_of(effects: { big: effect(parts: 2), bigger: effect(parts: 2), most: effect(parts: 2, noise: true) }, asks: {})
    error = assert_raises(Genesis::Lowering::NotMadeYet) { Genesis::Z80SongTable.new(program).data }

    assert_includes error.message, "parts in all"
  end
end
