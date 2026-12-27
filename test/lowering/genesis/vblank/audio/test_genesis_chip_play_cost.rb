# frozen_string_literal: true

require "test_helper"

# What a play of an `fm:` sound costs on the Sega Genesis, in lines of the screen.
#
# The bound is what a documented sound driver's write costs, WRITE_CYCLES of the console's
# processor. The FM chip is busy for 32 of its own cycles after each value written to it (the
# YM2612's manual), which is 192 of the processor's. SMPS's WriteFMI waits for that, writes the
# register's number, waits again and writes the value: so a write takes the 192, and about 88 more
# for the two bytes written, the look at the busy flag between them and the one that finds it clear.
# A driver's load of an instrument is 26 such writes (SMPS's SetVoice); this game's is 28, since it
# also writes each operator's SSG-EG setting.
#
# Beside a recording the FM chip is the sound processor's, and each write goes into its queue: the
# 68000 does not wait for the chip, and instead takes the sound processor's bus, looks for room and
# stores the entry. No documented driver does that a write at a time (SMPS's 68000 driver stops the
# sound processor once round its whole update), so the bound there is this build's own cost with
# room over it, a direct write and near half as much again.
class TestGenesisChipPlayCost < Minitest::Test
  LINES_A_FRAME = 262
  CYCLES_A_LINE = 488
  WRITE_CYCLES = 280
  # The writes of an instrument load, and of a note struck (ChipWrites).
  LOAD_WRITES = 28
  NOTE_WRITES = 7
  QUEUED_WRITE_CYCLES = 400
  # The frames of the song's game measured, the play and the voice's going back among them.
  FRAMES_PLAYED = 200

  # Sounds taking turns load an instrument on every note; one sound alone is loaded as the game
  # starts. What is between them is three loads, which the chip's own time bounds.
  def test_three_instrument_loads_cost_little_more_than_the_chips_own_time
    loading = busy_lines { TestGenesisChipPlayCost.chords_taking_turns(self) }
    loaded = busy_lines { TestGenesisChipPlayCost.chord_of_one_sound(self, %i[C5 E5 G5]) }

    assert_operator loading - loaded, :<=, lines_of(3 * LOAD_WRITES)
  end

  def test_three_instrument_loads_beside_a_recording_cost_their_queued_writes
    loading = busy_lines { TestGenesisChipPlayCost.chords_taking_turns(self, recording: true) }
    loaded = busy_lines { TestGenesisChipPlayCost.chord_of_one_sound(self, %i[C5 E5 G5], recording: true) }

    assert_operator loading - loaded, :<=, lines_of(3 * LOAD_WRITES, cycles: QUEUED_WRITE_CYCLES)
  end

  # A song on every voice of the chip has one borrowed by a play, and its instrument is loaded back
  # as the voice goes back: the frame that does it costs that load more than the same frame of the
  # game with no play, and no more than a note's writes beside it.
  def test_loading_a_songs_instrument_back_costs_its_writes
    with = frame_lines { TestGenesisChipPlayCost.song_on_every_voice(self, play: true) }
    without = frame_lines { TestGenesisChipPlayCost.song_on_every_voice(self, play: false) }
    extra = with.zip(without).map { |played, silent| played - silent }
    play = extra.index { |lines| lines > lines_of(LOAD_WRITES) / 2 }
    loading_back = extra.drop(play + 2).max

    assert_operator loading_back, :>, lines_of(LOAD_WRITES) / 2, "no frame after the play loads the instrument back"
    assert_operator loading_back, :<=, lines_of(LOAD_WRITES + NOTE_WRITES)
  end

  # The largest chord: a note on every one of the chip's six voices. Each note is its writes, and as
  # much again for what the game does round them: finding the voice, the log, the call.
  def test_a_chord_on_every_voice_costs_little_more_than_its_writes
    chord = busy_lines { TestGenesisChipPlayCost.chord_of_one_sound(self, %i[C4 E4 G4 C5 E5 G5]) }
    nothing = busy_lines { TestGenesisChipPlayCost.no_plays(self) }

    assert_operator chord - nothing, :<=, lines_of(2 * 6 * NOTE_WRITES)
  end

  def self.chord_of_one_sound(game, keys, recording: false)
    game.instance_eval do
      bell = instrument :bell, fm: :bell
      thud = (sample :thud, rate: 8000, pcm: [0] * 8000 if recording)
      pass = 0
      game_loop do
        pass += 1
        thud.play if recording && pass == 2
        bell.play(*keys)
      end
    end
  end

  def self.song_on_every_voice(game, play:)
    game.instance_eval do
      bell = instrument :bell, fm: :bell
      keys = instrument :keys, fm: :electric_piano
      song :tune do
        tempo 150
        6.times { |number| voice(:"part#{number}", plays: keys) { 40.times { note :C4, :eighth } } }
      end
      play_song :tune
      pass = 0
      game_loop do
        pass += 1
        bell.play(:C5) if play && pass == 20
      end
    end
  end

  def self.no_plays(game)
    game.instance_eval do
      game_loop do
        wait_vblank
      end
    end
  end

  def self.chords_taking_turns(game, recording: false)
    game.instance_eval do
      bell = instrument :bell, fm: :bell
      ping = instrument :ping, fm: :ping
      bass = instrument :bass, fm: :bass
      thud = (sample :thud, rate: 8000, pcm: [0] * 8000 if recording)
      pass = 0
      on = 0
      game_loop do
        pass += 1
        thud.play if recording && pass == 2
        bell.play(:C5, :E5, :G5) if on == 0
        ping.play(:C5, :E5, :G5) if on == 1
        bass.play(:C5, :E5, :G5) if on == 2
        on += 1
        on = 0 if on == 3
      end
    end
  end

  private def lines_of(writes, cycles: WRITE_CYCLES) = writes * cycles.fdiv(CYCLES_A_LINE)

  # The lines each frame of the game was busy, from power-on.
  private def frame_lines(&body)
    rom = built(&body)
    tape = VBlank::Playthroughs::Tape.recorded_on(rom, [], save: nil)
    rom.profile(out: StringIO.new, tape: tape, frames: 1..FRAMES_PLAYED).readings.map { |frame| frame.awake_share * LINES_A_FRAME }
  end

  private def built(&body)
    VBlank.game("CHIPCOST", consoles: %i[genesis], &body)
          .build_rom(console: :genesis, out: StringIO.new, err: StringIO.new, profile: false)
  end

  private def busy_lines(&body)
    (1 - built(&body).profile(out: StringIO.new, settle: 8, frames: 60).idle_share) * LINES_A_FRAME
  end
end
