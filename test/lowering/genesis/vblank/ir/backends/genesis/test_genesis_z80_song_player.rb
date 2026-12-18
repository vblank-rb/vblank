# frozen_string_literal: true

require "test_helper"
require "stringio"

# The song player on the Z80 (Runtime::ClockPlayer), in the test build where the Z80 plays the songs
# and the 68000's player does nothing. What the Z80 puts in its own sound log is held to what the
# interpreter logs for the same game, entry for entry.
class TestGenesisZ80SongPlayer < Minitest::Test
  Genesis = VBlank::IR::Backends::Genesis
  Driver = Genesis::Runtime::ClockDriver
  Score = VBlank::Audio::Score
  Chip = Genesis::ChipWrites

  WAKES = 50

  private def note(at, key, length = 1, **options) = Score::Note.new(at: at, key: key, length: length, **options)

  # Two square parts, a noise hit, a tempo change at tick 4 and a loop from tick 2.
  private def squares_and_noise
    Score.new(tempo: [[0, 60], [4, 120]], ticks_per_beat: 24, length: 8, loop_from: 2,
              parts: [Score::Part.new(notes: [note(0, :C4, 2), note(4, :E4, 1, volume: 7)]),
                      Score::Part.new(notes: [note(1, :G4, 3), note(5, :G4, 1, volume: 7), note(6, :A4, 1)]),
                      Score::Part.new(plays: :noise, decay: :none, notes: [note(1, :A5), note(3, :A5, 1, volume: 9)])])
  end

  private def plays_once
    Score.new(tempo: 60, ticks_per_beat: 24, length: 10, plays_once: true,
              parts: [Score::Part.new(notes: [note(1, :C4, 2), note(5, :D4, 3)])])
  end

  private def program_of(*scores, play_at: 2)
    builder = VBlank::Builder.new(options: VBlank::Cartridge::Options.new(console: :genesis))
    builder.instance_eval do
      enable_sound
      sound_driver interrupts_per_second: WAKES
      tunes = songs :music, scores
      count = var(:count, 0)
      game_loop do
        tunes.play 0 if count == play_at
        count = count + 1
        wait_vblank
      end
    end
    builder.finalize_program
    builder.program
  end

  # What the Z80 logged playing +program+ for +frames+ frames, and what the interpreter did.
  private def played(program, frames)
    run = Driver.with_clock_driver_built(plays_songs: true) { Genesis::HeadlessRun.new.run(program, frames: frames) }
    interpreter = Reference.new.run(program, frames: frames)
    [run.z80_log.entries, interpreter.audio]
  end

  private def assert_logs_what_the_interpreter_logs(program, frames, least:)
    z80, interpreter = played(program, frames)

    assert_operator z80.size, :>=, least, "the Z80 logged the song's entries"
    # The run ends part way through a frame the interpreter had not reached, so only what both
    # logged is held.
    at = [z80.size, interpreter.size].min.times.find { |number| z80[number] != interpreter[number] }

    assert_nil at, -> { "the Z80's entry #{at} is #{z80[at].inspect}, the interpreter's is #{interpreter[at].inspect}" }
  end

  # --- The writes to the PSG ---

  # The bytes the PSG takes for the chip writes (ChipWrites) of +entries+, in order: a voice's
  # length of wave as two bytes, its loudness as one (the attenuation of its volume), the noise
  # setting, and a voice stopped as its loudness at the quietest (the PSG's documentation, on
  # plutiedev.com and in Sega's hardware manual).
  private def psg_bytes(entries, voicing)
    Chip.writes(entries, voicing).flat_map do |write|
      case write.first
      when :tone then [0x80 | (write[1] << 5) | (write[2] & 0x0F), (write[2] >> 4) & 0x3F]
      when :noise_setting then [0xE0 | write[1]]
      when :loud then [0x90 | (write[1] << 5) | Chip::ATTENUATION.fetch(write[2])]
      when :silence then (0..3).select { |voice| write[1][voice] == 1 }.map { |voice| 0x9F | (voice << 5) }
      else []
      end
    end
  end

  # The bytes the Z80 wrote to the PSG as the game played, in order, from the first the song makes.
  private def psg_bytes_written(program, frames)
    rom = Driver.with_clock_driver_built(plays_songs: true) do
      VBlank.build("PSGSONG", console: :genesis, out: StringIO.new, err: StringIO.new, &program)
    end
    written = VBlank::Playthroughs::Probe.open(rom) do |probe|
      probe.watch_sound
      (1..frames).flat_map { probe.step.sound_writes.select { |write| write.chip == :psg }.map(&:value) }
    end
    [written, rom.built.sound_voicing]
  end

  def test_the_z80_writes_the_psg_as_the_interpreters_log_says
    scores = [squares_and_noise]
    program = proc do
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
    written, voicing = psg_bytes_written(program, 80)
    written = written.drop(4) if written.first(4) == [0x9F, 0xBF, 0xDF, 0xFF] # the chip silenced as the game starts
    expected = psg_bytes(Reference.new.run(program_of(*scores), frames: 120).audio, voicing)

    assert_operator written.size, :>=, 30, "the Z80 wrote the voices"
    assert_equal expected.first(written.size), written
  end

  def test_the_z80_logs_a_song_of_squares_and_noise_as_the_interpreter_does
    assert_logs_what_the_interpreter_logs(program_of(squares_and_noise), 90, least: 20)
  end

  def test_the_z80_logs_a_song_that_plays_once_and_its_end
    assert_logs_what_the_interpreter_logs(program_of(plays_once), 90, least: 8)
  end
end
