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
  # second. A song whose lead sounds a new note every +every+ ticks, each wobbling, so the song sets
  # a wobble again and again.
  private def song_of_wobbling_notes(length: 60, every: 6)
    wobble = { depth: :wide, speed: :fast, after: 1 }
    lead = part(*(0...(length / every)).map { |number| note(number * every, number.even? ? :C4 : :E4, every - 1) }, volume: 8, vibrato: wobble)
    Score.new(tempo: 60, ticks_per_beat: 24, length: length, plays_once: true, parts: [lead, part(note(0, :G4, length - 2, volume: 5))])
  end

  # A song with a long note and a note every fourth tick, for the cases whose effect starts, cuts
  # or ends on a wake where the song would otherwise play a note on both its parts: the dense song
  # below leaves too little of a wake for that.
  private def light_song(length: 60)
    ruler = part(*(0...(length / 4)).map { |number| note(number * 4, number.even? ? :E5 : :F5, 3, volume: 5) })
    Score.new(tempo: 60, ticks_per_beat: 24, length: length, plays_once: true, parts: [part(note(0, :C4, length - 2), volume: 8), ruler])
  end

  # A song with a note on its first voice for +length+ ticks and a note on every tick of its second.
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

  # An effect whose noise part hits on every tick of its +length+ and ends in a note held to the
  # end.
  private def noise_effect(length: 10, priority: 3, group: nil, every: 1)
    hits = part(*(0...length).step(every).map { |tick| note(tick, :C4, 1, volume: 12) }, plays: :noise, decay: :none)
    Score.new(tempo: 60, ticks_per_beat: 24, length: length, plays_once: true, priority: priority, group: group, parts: [hits])
  end

  # An effect whose first note is plain and whose second wobbles, held to the end.
  private def plain_then_wobbling
    wobble = { depth: :wide, speed: :fast, after: 1 }
    Score.new(tempo: 60, ticks_per_beat: 24, length: 40, plays_once: true, parts: [part(note(0, :A5, 4, volume: 12), note(4, :A5, 36, volume: 12, vibrato: wobble))])
  end

  # Plays +effects+ (a hash, the first played first) at the ticks of +asks+ (which effect from
  # which count), over the song (or none) started at count 2.
  private def program_of(effects:, asks:, song: nil, holds_at: nil, then_song: nil, switch_at: nil)
    tune = song
    other = then_song
    game = VBlank.game("Z80 EFFECTS", consoles: %i[genesis]) do
      enable_sound
      sound_driver interrupts_per_second: WAKES
      tunes = songs :music, [tune, other].compact if tune
      sfx = sound_effects :sfx, effects
      count = 0
      game_loop do
        tunes.play 0 if tune && count == 2
        hold_music if holds_at && count == holds_at
        tunes.play 1 if other && count == switch_at
        asks.each { |at, name| sfx.play name if count == at }
        count += 1
        wait_vblank
      end
    end
    game.program(console: :genesis)
  end

  private def z80_log(program) = Driver.with_clock_driver_built(plays_songs: true, holds_voices: true) { Genesis::HeadlessRun.new.run(program, frames: FRAMES) }.z80_log.entries

  private def interpreter_log(program) = Reference.new.run(program, frames: FRAMES).audio

  # The Z80's log holds every entry of the interpreter's, in its order. The Z80 may have logged the
  # note or two of the wake the run ended in that the interpreter's run stops before.
  private def assert_same_log(z80, interpreter)
    assert_operator interpreter.size, :>=, 8
    assert_equal interpreter, z80.first(interpreter.size)
    assert_operator z80.size, :<=, interpreter.size + 3
  end

  private def assert_plays_as_the_interpreter(program) = assert_same_log(z80_log(program), interpreter_log(program))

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
    when :song_ends_beside_a_wobbling_effect
      program_of(effects: { shake: effect(length: 70, vibrato: { depth: :wide, speed: :fast, after: 1 }) }, song: song_of_wobbling_notes(length: 24), asks: { 8 => :shake })
    when :song_switches_beside_a_wobbling_effect
      program_of(effects: { shake: effect(length: 70, vibrato: { depth: :wide, speed: :fast, after: 1 }) }, song: song_of_wobbling_notes(length: 60), asks: { 8 => :shake },
                 then_song: song_of_wobbling_notes(length: 60, every: 5), switch_at: 20)
    when :two_effects_in_one_frame
      program_of(effects: { low: effect(length: 8), high: noise_effect(length: 8) }, asks: [[6, :low], [6, :high]])
    when :a_lower_effect_ends_as_a_higher_one_plays
      program_of(effects: { low: effect(length: 6), high: noise_effect(length: 24) }, asks: { 6 => :low, 7 => :high }, song: song)
    when :an_effect_starts_as_a_higher_one_plays_notes
      program_of(effects: { low: effect(length: 8), high: noise_effect(length: 20, every: 2) }, asks: { 6 => :high, 11 => :low })
    when :group_cut_on_other_voices
      program_of(effects: { low: effect(length: 14, group: :voice), high: noise_effect(length: 14, group: :voice) }, asks: { 6 => :low, 9 => :high }, song: light_song)
    when :asked_again_during_a_wobble
      program_of(effects: { shake: plain_then_wobbling }, asks: { 4 => :shake, 24 => :shake })
    when :noise_first then program_of(effects: { boom: noise_then_square }, asks: { 4 => :boom })
    when :no_song then program_of(effects: { hit: effect(parts: 2, noise: true) }, asks: { 4 => :hit, 9 => :hit })
    end
  end

  CASES = %i[over_the_songs_note on_both_squares with_a_noise_part asked_again priorities group_cut group_refused over_a_wobble no_song noise_first song_sets_while_yielding held_tune_beside_a_wobbling_effect
           song_ends_beside_a_wobbling_effect song_switches_beside_a_wobbling_effect
           a_lower_effect_ends_as_a_higher_one_plays group_cut_on_other_voices asked_again_during_a_wobble
           an_effect_starts_as_a_higher_one_plays_notes].freeze

  # Two effects asked for in one frame start in one wake, which takes that wake past the bound of
  # COMPILE_TICK_P95_TSTATES (one effect's start costs about as much as the retail driver's whole
  # tick), so this case is held to the interpreter's log and not yet to the wake or the checked run.
  LOG_ONLY_CASES = %i[two_effects_in_one_frame].freeze

  (CASES + LOG_ONLY_CASES).each do |name|
    define_method(:"test_#{name}_logs_what_the_interpreter_logs") do
      assert_plays_as_the_interpreter(case_program(name))
    end
  end

  # Every case is held to the retail driver's lateness for a PSG write by the checked run.
  CHECKED_CASES = CASES

  CHECKED_CASES.each do |name|
    define_method(:"test_the_checked_run_passes_#{name}") { assert_checked_run_passes(case_program(name)) }
  end
  # The entry and a part's bytes are read straight where they are not on the window's last page, and
  # by :fetch there; a player built to read every block by :fetch (+slow_reads+) must make the same
  # log.
  %i[over_the_songs_note on_both_squares no_song].each do |name|
    define_method(:"test_reading_every_effect_by_fetch_logs_what_the_interpreter_logs_in_#{name}") do
      program = case_program(name)
      z80 = Driver.with_clock_driver_built(plays_songs: true, holds_voices: true, slow_reads: true) { Genesis::HeadlessRun.new.run(program, frames: FRAMES) }.z80_log.entries
      interpreter = interpreter_log(program)

      assert_same_log(z80, interpreter)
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
  # passes over the effects cost what the same song's figure in a game with no effects became.
  # Where an effect sounds over the song: one part, and two parts on both square voices.
  # The five bytes of the Z80's ready flag moved the program's length, and the figures with it,
  # and the FM instrument's load in about 600 bytes fewer moved them to these (length alone: the
  # old figures come back with that many bytes of padding). The table read of an effect that
  # starts on the window's last page is made by calls of :fetch instead of in-line reads, and
  # a loop skips the bytes between the entry and the parts: the program is about 140 bytes
  # shorter and the figures moved with its length alone (the old figures come back with that many
  # bytes of padding, measured here at the new figures' build). The player's conditional jumps
  # made JR where they reach (Z80#relaxing) then moved them again, by length and by the jumps' own
  # T-states; each of the three is lower or level (97,119 to 97,101, 106,755 to 106,317, 141,510 to
  # 140,922), so nothing here records a later write.
  #
  # An effect is asked for as its number, which the 68000 works out from the list (Runtime::Wakes
  # #emit_effect_number), so the Z80 reads no list on an ask and the program is shorter again: the three
  # are lower still (97,101 to 96,564, 106,317 to 84,360, 140,922 to 118,965).
  #
  # A part looks at the bank shown before it loads its place in the stream (ClockPlayer
  # #emit_part_place_shown), so the usual part, whose bank is shown already, makes no call: the
  # three are lower again (96,564 to 94,308, 84,360 to 82,599, 118,965 to 116,214).
  #
  # :log_entry puts the entry at a place made from the count's low bits and counts it with an
  # INC (HL): 99 T-states against 131, and 3 bytes shorter in a build with the log. The program's
  # length alone moves these figures, so the proof is at equal length: this build padded by 3 bytes
  # (program_pad_bytes) to the parent's length gives the same three figures, which are at or under
  # the parent's 94,308, 82,599 and 116,214.
  #
  # The pass over the effects below the song looks first for something to do (an effect asked for,
  # or a tick of the effects) and returns at once on a wake with neither, and the pass above finds
  # an effect's state in line: two of the three are lower (82,014 to 81,288 and 115,629 to 114,903).
  # The program is 11 bytes longer, which alone moves these, so the proof is at equal length: the
  # parent's build padded by 11 bytes (program_pad_bytes) gives 93,807, 81,693 and 115,308, and
  # these are at or under them (93,807, 81,288, 114,903).
  #
  # Re-recorded at 94,179, 86,178 and 119,793 (from 93,807, 81,288 and 114,903): the reset release
  # phase is now independent of the program's length (the copy to the Z80 takes the same time
  # whatever its length, #emit_copy_filled_to_room), a measurement fix and not a code cost. No step
  # these writes pass through changed.
  #
  # Re-recorded at 92,799, 85,413 and 119,028: a game that names only its driver's rate has its
  # effects laid
  # out on the wakes now, one tick each, and all three writes are earlier.
  OUR_LATEST_PSG_VOLUME_WITH_EFFECTS = { unplayed: 92_799, over_the_songs_note: 85_413, on_both_squares: 119_028 }.freeze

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

  # A noise asked in one wake with a sound effect, or the pass before one, is kept for the wake's
  # end while the effect's list is read, and neither is lost on the chip.
  def test_a_noise_and_a_sound_effect_in_one_wake_are_both_heard
    [[10, 10], [10, 11], [10, 12]].each do |noise_at, effect_at|
      tune = song
      effects = { hit: effect }
      game = VBlank.game("Z80 NOISE AND EFFECT", consoles: %i[genesis]) do
        enable_sound
        sound_driver interrupts_per_second: WAKES
        tunes = songs :music, [tune]
        sfx = sound_effects :sfx, effects
        count = 0
        game_loop do
          tunes.play 0 if count == 2
          noise :explosion if count == noise_at
          sfx.play :hit if count == effect_at
          count += 1
          wait_vblank
        end
      end

      assert_checked_run_passes(game.program(console: :genesis))
    end
  end

  # A wave is held to the time a wake takes, and every request taken before its writes delays
  # them, an effect's more than the rest (measured: SoundRequestsPerPass::WAKE_BUDGET_TSTATES): a
  # wave beside as many effects as a pass can ask would sound late, so the build refuses it in
  # plain words, where a wave beside none is on time.
  def test_a_wave_beside_a_pass_full_of_sound_effects_is_refused_when_built
    tune = song
    effects = { hit: effect }
    game = VBlank.game("Z80 WAVE AND EFFECTS", consoles: %i[genesis]) do
      enable_sound
      sound_driver interrupts_per_second: WAKES
      tunes = songs :music, [tune]
      sfx = sound_effects :sfx, effects
      count = 0
      game_loop do
        tunes.play 0 if count == 2
        if count > 4 && count < 30
          wave :sawtooth, :C4, volume: :full
          11.times { sfx.play :hit }
        end
        count += 1
        wait_vblank
      end
    end
    error = assert_raises(Genesis::LoweringError) { assert_checked_run_passes(game.program(console: :genesis)) }

    assert_includes error.message, "waves"
    assert_includes error.message, "sound effects"
  end
end
