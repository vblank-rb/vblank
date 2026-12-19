# frozen_string_literal: true

require "test_helper"
require "stringio"

# The two builds of the Z80's driver (Runtime::ClockDriver.with_clock_driver_built): the checked
# build, which every test and checked run plays, has the sound log and the memory probe the checks
# read, and the shipped build a game's cartridge carries leaves both out. They must differ by those
# parts alone: the same chip writes in the same order, and a smaller program that spends fewer
# T-states a wake.
class TestGenesisZ80ShippedBuild < Minitest::Test
  Genesis = VBlank::IR::Backends::Genesis
  Runtime = Genesis::Runtime
  Driver = Runtime::ClockDriver
  Score = VBlank::Audio::Score
  FMInstrument = VBlank::Audio::FMInstrument

  WAKES = 50
  FRAMES = 90

  private def note(at, key, length = 1, **options) = Score::Note.new(at: at, key: key, length: length, **options)

  private def bell = FMInstrument.new(algorithm: 4, feedback: 3, operators: [{ multiple: 1, attack: 31, decay: 8, sustain_level: 6, release: 7 },
                                                                            { multiple: 14, total_level: 30, attack: 31, decay: 12 },
                                                                            { multiple: 1, attack: 31, decay: 6, release: 7 },
                                                                            { multiple: 2, total_level: 25, attack: 31, decay: 10, detune: 3 }])

  # An FM part, a square part and a noise hit, with a tempo change and a loop.
  private def song
    Score.new(tempo: [[0, 60], [4, 120]], ticks_per_beat: 24, length: 8, loop_from: 2,
              parts: [Score::Part.new(plays: bell, notes: [note(0, :C4, 3), note(4, :E4, 2, volume: 8)]),
                      Score::Part.new(notes: [note(1, :G4, 3), note(5, :G4, 1, volume: 7)]),
                      Score::Part.new(plays: :noise, decay: :none, notes: [note(1, :A5), note(3, :A5, 1, volume: 9)])])
  end

  # A song whose lead wobbles, and a short effect with a noise part, for the effects' and wobbles'
  # log code.
  private def wobbling_song
    wobble = { depth: :wide, speed: :fast, after: 1 }
    lead = Score::Part.new(notes: (0...6).map { |number| note(number * 6, number.even? ? :C4 : :E4, 5) }, volume: 8, vibrato: wobble)
    Score.new(tempo: 60, ticks_per_beat: 24, length: 36, plays_once: true, parts: [lead, Score::Part.new(notes: [note(0, :G4, 34, volume: 5)])])
  end

  private def hit_effect
    Score.new(tempo: 60, ticks_per_beat: 24, length: 6, plays_once: true,
              parts: [Score::Part.new(notes: [note(0, :A5, 5, volume: 12), note(5, :C6, 1, volume: 12)]),
                      Score::Part.new(notes: [note(1, :C4, 2, volume: 12)], plays: :noise, decay: :none)])
  end

  private def built(shipped)
    scores = [song]
    Driver.with_clock_driver_built(plays_songs: true, shipped: shipped) do
      VBlank.build("SHIPPED", console: :genesis, out: StringIO.new, err: StringIO.new) do
        enable_sound
        sound_driver interrupts_per_second: WAKES
        tunes = songs :music, scores
        count = var(:count, 0)
        game_loop do
          tunes.play 0 if count == 2
          count = count + 1
          wait_vblank
        end
      end
    end
  end

  private def built_with_effects(shipped)
    scores = [wobbling_song]
    effects = { hit: hit_effect }
    Driver.with_clock_driver_built(plays_songs: true, holds_voices: true, shipped: shipped) do
      VBlank.build("SHIPPED FX", console: :genesis, out: StringIO.new, err: StringIO.new) do
        enable_sound
        sound_driver interrupts_per_second: WAKES
        tunes = songs :music, scores
        sfx = sound_effects :sfx, effects
        count = var(:count, 0)
        game_loop do
          tunes.play 0 if count == 2
          sfx.play :hit if count == 12
          count = count + 1
          wait_vblank
        end
      end
    end
  end

  # The chip writes of each frame, in order, read from the emulator.
  private def chip_writes_of(rom)
    VBlank::Playthroughs::Probe.open(rom) do |probe|
      probe.watch_sound
      (1..FRAMES).map { probe.step.sound_writes.map { |write| [write.chip, write.value] } }
    end
  end

  private def program_size_of(rom)
    Driver.built_like(rom.built.code) { Driver.program(Runtime::Wakes.plan_of(rom.built.source_program)).code.size }
  end

  def test_the_shipped_build_has_neither_the_log_nor_the_probe_and_the_checked_build_has_both
    shipped = built(true).built.code
    checked = built(false).built.code

    assert_includes checked, "rt_clock_driver_logs"
    assert_includes checked, "rt_clock_driver_probe"
    refute_includes shipped, "rt_clock_driver_logs"
    refute_includes shipped, "rt_clock_driver_probe"
    assert_includes shipped, "rt_clock_driver_reader", "the songs are still read from the cartridge"
  end

  def test_the_shipped_build_writes_the_chips_as_the_checked_build_does
    # The shipped build wakes sooner, so a write can fall a frame earlier or later: the order of
    # the writes is what is held.
    checked = chip_writes_of(built(false)).flatten(1)
    shipped = chip_writes_of(built(true)).flatten(1)

    assert_operator checked.size, :>=, 40, "the song wrote the chips"
    assert_equal checked, shipped
  end

  def test_the_shipped_build_of_a_game_with_effects_and_wobbles_writes_the_chips_as_the_checked_build_does
    checked = chip_writes_of(built_with_effects(false)).flatten(1)
    shipped = chip_writes_of(built_with_effects(true)).flatten(1)

    assert_operator checked.size, :>=, 40, "the song and the effect wrote the chips"
    assert_equal checked, shipped
  end

  # The clock and start code count their instruction lengths (the first look, the timer reads), so
  # the player's jumps are made short and the clock's are not: everything up to the player's first
  # byte sits at the same address with and without the pass, and the player is shorter.
  def test_the_clock_and_start_code_are_the_same_with_the_player_relaxed_and_the_player_is_shorter
    rom = built(false)
    plan = Runtime::Wakes.plan_of(rom.built.source_program)
    relaxed, plain = Driver.built_like(rom.built.code) do
      [Driver.program(plan), Driver.program(plan, relax_player: false)]
    end
    player_starts = plain.address_of(:log_made) # the last label before the player

    assert_operator relaxed.code.size, :<, plain.code.size
    # Calls into the player carry its addresses, which move, so the clock's bytes are held by where
    # each of its labels is: a jump of it made short would move every label after it.
    clock = plain.label_addresses.select { |_name, at| at <= player_starts }

    assert_operator clock.size, :>=, 30
    assert_equal clock, relaxed.label_addresses.slice(*clock.keys)
  end

  def test_the_shipped_program_is_smaller_by_what_the_log_and_the_probe_cost
    checked = program_size_of(built(false))
    shipped = program_size_of(built(true))

    assert_operator checked - shipped, :>=, 190, "the log's and the probe's code, and what only feeds the log, is left out"
  end
end
