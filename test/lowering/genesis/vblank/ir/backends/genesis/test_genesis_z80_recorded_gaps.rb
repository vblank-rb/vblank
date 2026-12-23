# frozen_string_literal: true

require "test_helper"
require "tmpdir"

# How long the DAC holds its last byte, between two of its writes outside a wake, while a
# recording goes round in the Z80 build and the 68000 stops the Z80: for a read of the Team
# Player, and for copies of the picture. The recording's position is exact after any stop
# (test_genesis_z80_recorded_loops.rb); what a stop costs is this hold. It is measured in the
# emulator as the Z80 reaches the instruction that writes the DAC. A gap that spans a wake is left
# out: the wake is the sounder's own hold, paid at its own pin (test_genesis_z80_tick_cost.rb).
#
# ### Where the bounds come from
#
# RETAIL_SMALLEST_TICK_GAP_TSTATES is the smallest gap between two DAC writes that Sega's Cube
# sound driver leaves across one of its music ticks, measured by the Z80's arrivals at the
# driver's sample read, with a retail cartridge's own copy played headless in the emulator (read
# only, nothing of it kept). Outside a tick the same driver's gaps were 500 to 1,000 T-states
# about once a frame, in the same measurement. A stop here must hold the DAC for less than that
# smallest tick gap, since the driver holds it at least that long at each of its music ticks,
# sixty a second. Sega's GEMS driver, which reads ahead through a stop, was not at hand to
# measure, so this is not a comparison with it.
#
# The other figures are exactly what this build measures, so a stop that grows fails and one that
# shrinks is recorded. Each is in Z80 T-states.
class TestGenesisZ80RecordedGaps < Minitest::Test
  Genesis = VBlank::IR::Backends::Genesis
  Driver = Genesis::Runtime::ClockDriver
  Score = VBlank::Audio::Score

  RATE = 13_317
  SAMPLES = 6000
  HOLDS_FROM = 5000
  PERIOD = 251
  RETAIL_SMALLEST_TICK_GAP_TSTATES = 4_053
  FRAMES = 150

  # What the build measured: the longest gap outside a wake for each way of stopping the Z80, to the
  # T-state, over FRAMES frames of the emulator.
  ONE_PAD_PIN_TSTATES = 951
  TEAM_PLAYER_PIN_TSTATES = 1_583
  PICTURE_PIN_TSTATES = 951
  # A big painted copy goes in runs of a few tiles, so no stop for it is longer than a pad read's.
  BIG_PICTURE_PIN_TSTATES = 951

  private def song
    Score.new(tempo: 60, ticks_per_beat: 24, length: 60, plays_once: true,
              parts: [Score::Part.new(plays: :voice, notes: [Score::Note.new(at: 4, key: :C4, length: 48)])])
  end

  # A game whose one song note is a recording that goes round. +picture+ is :none, :sprites (a tiled
  # screen with thirty sprites moving, a plane scrolling and tiles set each pass) or :big (a painted
  # screen whose rectangle changes colour every pass). +players+ above two reads the Team Player.
  private def game_for(picture:, players:)
    pcm = (0...SAMPLES).map { |index| ((index * 5) % PERIOD) - 128 }
    score = song
    VBlank.game("RECORDED GAPS", consoles: %i[genesis], players: players) do
      screen :tiled if picture == :sprites
      enable_sound
      sound_driver interrupts_per_second: 50
      sample :voice, pcm: pcm, rate: RATE, holds_from: HOLDS_FROM
      if picture == :sprites
        image(:cell, "#" => :red) { Array.new(8, "########").join("\n") }
        image(:other, "#" => :blue) { Array.new(8, "########").join("\n") }
        tiles :set, "#" => :cell, "." => :other
        map = Array.new(32) { |row| Array.new(64) { |col| (col + row).even? ? "#" : "." }.join }
        far = background :far, tiles: :set, map: map
        things = Array.new(30) { |i| sprite :cell, at: [8 + ((i % 10) * 20), 8 + ((i / 10) * 24)] }
      end
      tunes = songs :music, [score]
      count = 0
      connected = 0
      game_loop do
        tunes.play 0 if count == 2
        count += 1
        connected = players_connected if players > 2
        far.scroll_by 1, 0 if picture == :sprites
        if picture == :sprites
          8.times { |k| far.set_tile k, 20, count.odd? ? "#" : "." }
          things.each_with_index { |thing, i| thing.move_to 8 + ((i % 10) * 20) + (count & 7), 8 + ((i / 10) * 24) }
        end
        if picture == :big
          fill_rect 8, 8, 200, 130, :red if count.odd?
          fill_rect 8, 8, 200, 130, :blue if count.even?
        end
        wait_vblank
      end
    end
  end

  Arrivals = Data.define(:dac, :wake, :begin)

  # The Z80's arrivals at the DAC write and at a wake's entry, and where the recording began.
  private def arrivals_of(picture:, players:)
    game = game_for(picture: picture, players: players)
    plan = Genesis::Runtime::Wakes.plan_of(game.program(console: :genesis))
    labels = rom = nil
    Driver.with_clock_driver_built(plays_songs: true) do
      labels = Driver.with_recordings(:loops) { Driver.program(plan).label_addresses }
      rom = game_for(picture: picture, players: players).build_rom(console: :genesis, out: StringIO.new, err: StringIO.new, profile: false)
    end
    path = File.join(Dir.mktmpdir("recorded_gaps"), "recorded_gaps.md")
    rom.write(path)
    core = VBlank::Diagnostics::Emulator.open_genesis(path)
    core.plug_in_team_player if players > 2
    names = { dac: :recording_dac_writing, wake: :wake_entry, begin: :recording_begin }
    core.watch_z80_arrivals(names.values.map { |name| labels.fetch(name) })
    by_address = names.to_h { |key, name| [labels.fetch(name), key] }
    found = Hash.new { |hash, key| hash[key] = [] }
    FRAMES.times do
      core.run_frame
      core.take_z80_arrivals.last.each { |at, clock| found[by_address.fetch(at)] << clock }
    end
    Arrivals.new(dac: found[:dac], wake: found[:wake], begin: found[:begin].first)
  end

  # The longest time between two DAC writes with no wake between them, from where the recording
  # began, in T-states. +dac+ and +wakes+ are clocks of the console.
  private def longest_gap_outside_a_wake(dac, wakes, from)
    writes = dac.select { |clock| clock > from }
    gaps = writes.each_cons(2).filter_map do |before, after|
      (after - before) / Driver::CYCLES_A_TSTATE unless wakes.any? { |wake| wake > before && wake < after }
    end
    gaps.max
  end

  private def longest_gap(picture:, players:)
    found = arrivals_of(picture: picture, players: players)
    assert_operator found.dac.size, :>, 10_000, "the recording sounded for most of the run"
    longest_gap_outside_a_wake(found.dac, found.wake, found.begin)
  end

  def test_one_pad_holds_the_dac_for_its_pin
    assert_equal ONE_PAD_PIN_TSTATES, longest_gap(picture: :none, players: 1)
  end

  def test_a_team_player_read_holds_the_dac_for_its_pin_and_under_a_retail_tick_gap
    longest = longest_gap(picture: :none, players: 4)

    assert_equal TEAM_PLAYER_PIN_TSTATES, longest
    assert_operator longest, :<, RETAIL_SMALLEST_TICK_GAP_TSTATES
  end

  def test_copies_of_a_picture_hold_the_dac_for_their_pin
    assert_equal PICTURE_PIN_TSTATES, longest_gap(picture: :sprites, players: 1)
  end

  def test_a_whole_screen_of_painted_copies_holds_the_dac_for_its_pin_and_under_a_retail_tick_gap
    longest = longest_gap(picture: :big, players: 1)

    assert_equal BIG_PICTURE_PIN_TSTATES, longest
    assert_operator longest, :<, RETAIL_SMALLEST_TICK_GAP_TSTATES
  end

  def test_a_team_player_and_a_picture_together_hold_the_dac_under_the_team_player_pin
    assert_operator longest_gap(picture: :sprites, players: 4), :<=, TEAM_PLAYER_PIN_TSTATES
  end

  # --- the measure itself ---

  # The nearest wrong measure counts a wake's own hold as a stop: the same writes with the wake left
  # out of the list read as one long gap, over the retail bound.
  def test_a_gap_that_spans_a_wake_is_left_out_and_counted_when_the_wake_is_missing
    cycles = Driver::CYCLES_A_TSTATE
    writes = [0, 270, 5_000, 5_270].map { |tstates| tstates * cycles }
    wake = [1_000 * cycles]

    assert_equal 270, longest_gap_outside_a_wake(writes, wake, -1)
    assert_operator longest_gap_outside_a_wake(writes, [], -1), :>, RETAIL_SMALLEST_TICK_GAP_TSTATES
  end

  def test_a_pad_read_that_is_longer_is_seen_by_the_measure
    assert_operator longest_gap(picture: :none, players: 4), :>, longest_gap(picture: :none, players: 1)
  end
end
