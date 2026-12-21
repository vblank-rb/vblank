# frozen_string_literal: true

require "test_helper"
require "stringio"

# How long after its wake's Timer B overflow the Z80's song player makes each write that starts a
# note or sets a PSG voice's loudness (Z80WakeOrder#key_write_lateness), on the emulator's clock.
class TestGenesisZ80KeyWriteLateness < Minitest::Test
  Genesis = VBlank::IR::Backends::Genesis
  Driver = Genesis::Runtime::ClockDriver
  Score = VBlank::Audio::Score
  FMInstrument = VBlank::Audio::FMInstrument

  # The latest any such write of the song below was made after its overflow, measured in Genesis
  # Plus GX on this build (the song's 127 key writes over 120 frames): the player's own cost, held
  # so a change that makes a write later than it is today fails, even while it is under what the
  # retail driver takes. A write made before the timer's reload and the log entries is what keeps
  # it this low: the song's writes are the first thing a wake does after taking its requests.
  # The part player that also plays FM parts takes a few instructions more over a note's tests
  # than the one of squares alone did (114,894). The test of whether any voice fades, once a
  # tick, moved it three cycles more (118,812). The two tags for a note that fades or swells
  # (NOTE_FADES, CLEAR_FADE) are tried before a stream's last tag, a compare and a jump each for the
  # events that reach it, which moved it 234 cycles more; still under the retail driver's steady
  # PSG loudness write (175,191).
  # The wake's end-of-wake test of whether a voice steps tone shapes (SHAPING, a load, an OR and a
  # call that is not taken) and the two tags for them (SET_SHAPES, CLEAR_SHAPES), tried before a
  # stream's last tag, moved it 354 cycles more; still under the retail driver's steady PSG
  # loudness write (175,191).
  # A slide's flag shares the shapes' byte (STEPPING), so a wake costs the one test, and the
  # wake's tag tests are two longer (SET_SLIDE, CLEAR_SLIDE). The write's place is also moved by
  # where the 68000's bus access falls against the Z80's reads of the window, which any change to
  # the
  # program's length shifts: measured now at 118,812, still under the retail driver's steady PSG
  # loudness write (175,191).
  # A wobble's test of its flag in the wake's step, its two tags and the program's length moved
  # it again: measured now at 118,923, still under the retail driver's steady PSG loudness write
  # (175,191).
  # A part's loop (a song-flag test ending a tick, an instrument forgotten at each LOOP) moved
  # it once more: measured now at 119,310, still under the same bound.
  # A note's chip writes are made as soon as its pitch is read, and its entries' numbers, its wait
  # and its log entries are left until every part has written (ClockPlayer#emit_part_finish), so a
  # part's reads of the cartridge and its log no longer come between the writes of two parts. That
  # moved it down to 83,241, well under the same bound. The held-tune test at the top of :song_frame
  # and :voices_step, and the hold requests in the ring, moved it to 84,828, still under it.
  # The wobbles' and the silence's loops over their voices made the program shorter, which shifted
  # the 68000's bus access against the Z80's reads (no step these writes pass through changed):
  # re-recorded at 84,459, still under the same bound.
  # The voice records (ClockPlayer::VOICE_RECORDS: the falls, fades, shapes and wobbles of a voice
  # in one record, found by one routine) and the instrument load's reading of each byte before
  # the chip's busy flag (which makes later writes of a wake earlier) changed the program's
  # length and the wake's timing: re-recorded at 84,042, still under the same bound.
  # The swells and the slide moved into the voice records (a record of 48 bytes) and the stops of
  # a voice's wobble, shapes and swell shared one routine, which shortened the program and shifted
  # the bus access again (no step these writes pass through changed): re-recorded at 84,579,
  # still under the same bound.
  # The per-kind clears (falls, fades, shapes, wobbles, swells, the game's own silence) became one
  # routine over the voice records and shortened the program again: re-recorded at 84,531, still
  # under the same bound.
  # The Z80 saying it is ready before the go-ahead (five bytes more at its start) moved the
  # program's length and so the bus access again: re-recorded at 84,198, still under the same
  # bound.
  # An FM instrument's load as an unrolled run of an operator's writes, called four times (not
  # four copies of every write), shortened the program by about 600 bytes and moved the bus
  # access again (the writes this song makes are the PSG's): re-recorded at 84,579, still under
  # the same bound.
  # The player's conditional jumps made JR where they reach (Z80#relaxing: a taken one two
  # T-states slower, one not taken three faster) shortened the program by about 90 bytes and moved
  # the bus access again: re-recorded at 83,808, lower and under the same bound.
  # A part that looks at the bank shown before it loads its place
  # (ClockPlayer#emit_part_place_shown) made no call in the usual case: re-recorded at 81,237,
  # lower and under the same bound.
  # A song's load that reads each byte in line, writes its records in one pass and steps the game's
  # own sound's fade before the notes (ClockPlayer#spare_program_bytes?) made the wake that
  # switches the song shorter and moved the bus access against the Z80's reads again: re-recorded
  # at 73,356, lower and under the same bound.
  # These figures are for a game whose channels cannot hold a voice against each other (songs
  # alone). A game that can (ClockDriver.holds_voices?, sound effects) claims a voice before each
  # note's write, and its PSG volume write comes later by what that costs: 94,617 measured with
  # the claim built into this song, still under the same bound. The effects' slice pins its own.
  #
  # Re-recorded at 74,184 (from 73,356): the reset release phase is now independent of the program's
  # length (the copy to the Z80 takes the same time whatever its length,
  # #emit_copy_filled_to_room), a measurement fix and not a code cost. No step these writes pass
  # through changed, and the figure is the same at every length
  # (test_the_latest_writes_do_not_move_with_the_z80_programs_length).
  OUR_LATEST_PSG_VOLUME_CYCLES = 74_184

  # The latest each kind of write of the FM song below was made after its overflow, in a wake that
  # loaded an instrument and in one that did not (see Z80WakeOrder for what the retail driver
  # takes). A voice's instrument is loaded again each time the song comes round, so the song has
  # both kinds. The wobbles' and the silence's loops over their voices shortened the program and
  # shifted the 68000's bus access against the Z80's reads, which re-recorded the total levels at
  # 78,984 and 360,042, still far under the retail bound. The voice records' change of length
  # (see above) and the earlier read of each instrument byte re-recorded every figure: the total
  # level 79,629 and 344,052, all still far under the retail bound. The swells and the slide in
  # the voice records changed the length once more (see above): the figures below, all still far
  # under the retail bound. The one clearing routine (see above) moved them once more, and the
  # five bytes of the ready flag (see above) moved the PSG volume of a wake that loads no
  # instrument. The shorter instrument load (see above) moved the key-on and the total level
  # of a wake that loads no instrument to 92,721 and 79,746, still far under the retail bound.
  # Every figure was then found to hold slack, since the test only asked for no later: work that
  # made the writes earlier had not been recorded. Each is re-recorded lower, as measured with the
  # reset release phase independent of the program's length (see above), and the test now asks for
  # exactly these, so a write made earlier is recorded too.
  OUR_LATEST_FM = { [:fm_key_on, false] => 86_904, [:fm_key_on, true] => 340_332, [:fm_total_level, false] => 74_184, [:fm_total_level, true] => 327_552,
                    [:psg_volume, false] => 34_371, [:psg_volume, true] => 365_772 }.freeze

  # The latest an FM operator's total level was set after its overflow, by a level change reaching
  # the sounding voices of the FM song below, in a wake that loaded no instrument and in one that
  # did.
  # The same loops shifted the bus access again: re-recorded at 101,334 and 377,187, still under
  # the retail bound. The voice records' change of length re-recorded them at 100,932 and
  # 375,678, and the earlier read of each instrument byte at 101,175 and 360,126. The swells and
  # the slide in the voice records moved them to 101,214 and 361,677, still under the retail bound.
  # Re-recorded lower with no slack, for the reason OUR_LATEST_FM was, and held exactly.
  OUR_LATEST_LEVEL_TOTAL_LEVEL = { false => 97_578, true => 355_929 }.freeze

  private def note(at, key, length = 1, **options) = Score::Note.new(at: at, key: key, length: length, **options)

  private def three_part_song
    Score.new(tempo: [[0, 60], [4, 120]], ticks_per_beat: 24, length: 8, loop_from: 2,
              parts: [Score::Part.new(notes: [note(0, :C4, 2), note(4, :E4, 1, volume: 7)]),
                      Score::Part.new(notes: [note(1, :G4, 3), note(5, :G4, 1, volume: 7), note(6, :A4, 1)]),
                      Score::Part.new(plays: :noise, decay: :none, notes: [note(1, :A5), note(3, :A5, 1, volume: 9)])])
  end

  private def fm_song
    bell = FMInstrument.new(algorithm: 4, feedback: 3, operators: [{ multiple: 1, attack: 31, decay: 8, sustain_level: 6, release: 7 },
                                                                   { multiple: 14, total_level: 30, attack: 31, decay: 12 },
                                                                   { multiple: 1, attack: 31, decay: 6, release: 7 },
                                                                   { multiple: 2, total_level: 25, attack: 31, decay: 10, detune: 3 }])
    organ = FMInstrument.new(algorithm: 7, lfo_speed: 3, operators: [{ multiple: 1 }, { multiple: 2, total_level: 10 }, { multiple: 4, total_level: 20 }, { multiple: 8, total_level: 30 }])
    Score.new(tempo: 60, ticks_per_beat: 24, length: 12, loop_from: 4,
              parts: [Score::Part.new(plays: bell, notes: [note(0, :C4, 3), note(4, :E4, 2, instrument: organ), note(8, :G4, 3, volume: 8)]),
                      Score::Part.new(plays: organ, notes: [note(0, :C3, 6, volume: 8), note(6, :G3, 3, volume: 0), note(9, :A3, 3)]),
                      Score::Part.new(notes: [note(2, :G4, 3), note(7, :A4, 1)])])
  end

  # The key writes of the song played for 120 frames, as Z80WakeOrder::KeyWrite.
  private def key_writes(score = three_part_song, levels: {}, program_pad_bytes: 0, phase_fill: true)
    game = VBlank.game("Z80 LATE", consoles: %i[genesis]) do
      enable_sound
      sound_driver interrupts_per_second: 50
      tunes = songs :music, [score]
      count = 0
      game_loop do
        tunes.play 0 if count == 2
        music_volume levels.fetch(count) if levels.key?(count)
        count += 1
        wait_vblank
      end
    end
    run = Driver.with_clock_driver_built(plays_songs: true, program_pad_bytes: program_pad_bytes, phase_fill: phase_fill) { Genesis::HeadlessRun.new.run(game.program(console: :genesis), frames: 120) }
    log = run.z80_log
    order = Genesis::Z80WakeOrder.new(moments: [], overflows: log.overflows, arrivals: [], blanks: [])
    order.key_write_lateness(run.sound_clock.sound_writes, starts: log.arrivals.first.cycle)
  end

  def test_the_songs_key_writes_are_no_later_after_their_overflow_than_today
    writes = key_writes

    assert_operator writes.size, :>=, 100
    assert_equal [:psg_volume], writes.map(&:kind).uniq
    refute writes.any?(&:after_load)
    assert_operator writes.map(&:late_by).max, :<=, OUR_LATEST_PSG_VOLUME_CYCLES
  end

  # No slack: the latest write is at the bound, so a bound one cycle lower would refuse it.
  def test_the_bound_is_the_latest_write_with_no_slack
    assert_equal OUR_LATEST_PSG_VOLUME_CYCLES, key_writes.map(&:late_by).max
  end

  # The chip's phase against the picture is set where the 68000 ends the Z80's reset, so the
  # program's length (the 68000's time to copy it) must not move it: the same game with a longer
  # Z80 program has the latest write of each kind at the same figure.
  def test_the_latest_writes_do_not_move_with_the_z80_programs_length
    [three_part_song, fm_song].each do |score|
      assert_equal 1, latest_writes_at_lengths(score).uniq.size
    end
  end

  # Nearest wrong: with the 68000's fill of the program's room left out (phase_fill: false), the
  # copy takes longer for a longer program and the same lengths move the latest writes.
  def test_without_the_phase_fill_the_latest_writes_move_with_the_length
    assert_operator latest_writes_at_lengths(three_part_song, phase_fill: false).uniq.size, :>, 1
  end

  private def latest_writes_at_lengths(score, phase_fill: true)
    [0, 3, 7, 14, 40, 200].map do |pad|
      key_writes(score, program_pad_bytes: pad, phase_fill: phase_fill).group_by { |write| [write.kind, write.after_load] }.transform_values { |each| each.map(&:late_by).max }
    end
  end

  def test_an_fm_songs_latest_key_writes_after_their_overflow_are_todays_with_no_slack
    latest = key_writes(fm_song).group_by { |write| [write.kind, write.after_load] }.transform_values { |writes| writes.map(&:late_by).max }

    assert_equal OUR_LATEST_FM, latest
  end

  # The retail driver sets an operator's total level only as it loads an instrument, in the most
  # 557,655 cycles after the overflow (Z80WakeOrder::FM_TOTAL_LEVEL_LATE_BY_MOST); the writes of a
  # level change, made at the start of the wake that takes the request, are held to the same figure
  # and to exactly what they are today.
  def test_an_fm_songs_level_changes_write_total_levels_as_late_as_today_and_no_later_than_retail
    writes = key_writes(fm_song, levels: { 6 => 50, 10 => 100, 20 => 25 }).select { |write| write.kind == :fm_total_level }
    latest = writes.group_by(&:after_load).transform_values { |each| each.map(&:late_by).max }

    assert_operator writes.size, :>=, 12
    assert_equal OUR_LATEST_LEVEL_TOTAL_LEVEL, latest
    assert_operator latest.values.max, :<=, Genesis::Z80WakeOrder::FM_TOTAL_LEVEL_LATE_BY_MOST
  end
  # An operator's total level, in either half of the chip, made one cycle later than the retail
  # driver makes its own is named; at the figure it is not.
  def test_an_operator_level_write_one_cycle_over_the_retail_figure_is_named
    order = Genesis::Z80WakeOrder.new(moments: [], overflows: [0], arrivals: [], blanks: [])
    most = Genesis::Z80WakeOrder::FM_TOTAL_LEVEL_LATE_BY_MOST

    [0x40, 0x4C, 0x140].each do |register|
      assert_nil order.key_write_lateness_difference([[:fm, register, 20, most]])
      assert_match(/level of an FM operator/, order.key_write_lateness_difference([[:fm, register, 20, most + 1]]))
    end
    assert_nil order.key_write_lateness_difference([[:fm, 0x50, 20, most + 1]]) # not a total level
  end
end
