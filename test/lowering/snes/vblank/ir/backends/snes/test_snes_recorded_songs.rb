# frozen_string_literal: true

require "test_helper"

# A song's recorded parts played by the program on the Super Nintendo's sound unit
# (SNES::Runtime::SoundProgram, "Recorded parts"), as the console's own sound drivers played their
# instruments: each note a voice of the sound chip reading a recording from the sound unit's memory
# at its pitch (fullsnes, "SNES APU DSP BRR Samples": SRCN names the recording, DIR the table of
# where each one starts). The voice a note takes is the one the interpreter's mixer gives it
# (Reference::Mixer#start_music_note), so which recordings sound is held to the interpreter's mix at
# every pass.
class TestSNESRecordedSongs < Minitest::Test
  SNES = VBlank::IR::Backends::SNES
  ENVX = 0x8 # A voice's envelope as the chip has it now (fullsnes, "ENVX")
  # The pluck played at C4 reads the recording at its own rate, 8000 samples a second: pitch $0400
  # of the chip's 32,000 (fullsnes, "SNES APU DSP Voice Registers": $1000 reads one sample a sample).
  PLUCK_PITCH = 0x0400

  # A plucked recording a tenth of a second long, played once, and an organ's that holds; a song of
  # the pluck, a square lead and the organ, its recorded parts first and last, and a song of the
  # organ alone. The pluck's long note runs out before its next, so its place comes free in the
  # middle of the note; the organ resting gives its place back, and the pluck's next note takes it,
  # the first free. The bells rest on the first frame, so the organ takes the first place.
  private def recorded_band
    VBlank.game("RECORDED", consoles: %i[gba snes]) do
      enable_sound
      instrument :pluck, pcm: [50, -50] * 400, rate: 8000, note: :C4
      instrument :organ, pcm: [40, -40] * 200, rate: 8000, note: :C4, holds_from: 0
      song :tune do
        tempo 450 # an eighth of four frames
        voice(:bells, plays: :pluck) do
          rest :eighth
          note :C4, :half
          note :G4, :eighth
          note :C5, :quarter
          rest :eighth
        end
        voice(:lead) do
          note :A4, :quarter
          note :C5, :quarter
          rest :half
        end
        voice(:pad, plays: :organ) do
          note :C3, :half
          rest :quarter
          note :G3, :quarter
        end
      end
      song :other do
        tempo 450
        voice(:pad, plays: :organ) { note :E3, :whole }
      end
      n = 0
      game_loop do
        n += 1
        if n < 70
          play_song :tune
        elsif n < 100
          play_song :other
        elsif n == 100
          stop_music
        elsif n >= 110
          play_song :tune
        end
      end
    end
  end

  # The cartridge carries the sound program, and no player or recordings' places of the console's own.
  def test_a_song_with_recorded_parts_is_built_on_the_sound_program
    runtime = SNES.new.build(recorded_band.program(console: :snes)).built.runtime

    assert runtime.key?(SNES::Runtime::SoundProgram::MARKS)
    refute runtime.key?(SNES::Runtime::Music::PLAYING)
    refute runtime.key?(SNES::Runtime::Recordings::PLACES_STATE)
  end

  # The log, the DSP's registers and the recordings sounding after every pass, held to the
  # interpreter's through both songs, a stop and a start again.
  def test_recorded_parts_agree_with_the_interpreter
    run = SNES::CheckedRun.new.run(recorded_band.program(console: :snes), frames: 150)

    notes = run.audio.select { |entry| entry.first == :note }
    assert_operator notes.count { |entry| entry[1] == :tune }, :>=, 20
    assert_operator notes.count { |entry| entry[1] == :other }, :>=, 1
    assert_equal 2, run.audio.count { |entry| entry.first == :stop_music }
  end

  # A recorded note keys a voice of its own, past the square's, reading its recording at its pitch;
  # and the square and both recordings are heard: each voice's envelope (ENVX) is above nothing.
  def test_a_recorded_note_reads_its_recording_at_its_pitch
    run = SNES::HeadlessRun.new.run(recorded_band.program(console: :snes), frames: 7)
    dsp = run.dsp_registers
    voices = SNES::DSPWrites::RECORDING_VOICES + [SNES::DSPWrites::WAVE_VOICE, SNES::DSPWrites::NOISE_VOICE]
    plucked = voices.find { |voice| dsp.getbyte((voice << 4) + 2) | (dsp.getbyte((voice << 4) + 3) << 8) == PLUCK_PITCH }

    assert plucked, "no voice reads the pluck at C4"
    assert_equal %i[organ pluck], run.active_samples
    assert_equal 3, (0...8).count { |voice| dsp.getbyte((voice << 4) + ENVX).positive? }, "the square, the organ and the pluck heard"
  end

  # A game of so many songs with a recorded part that their walk orders take more than the page
  # the program reads them from is built on the console's own player, as a game whose sound is too
  # big for the sound unit is (SNES#settings_after).
  def test_songs_whose_walk_orders_outgrow_a_page_build_on_the_console_player
    game = VBlank.game("MANY", consoles: %i[gba snes]) do
      enable_sound
      instrument :pluck, pcm: [50, -50] * 400, rate: 8000, note: :C4
      90.times do |i|
        song :"s#{i}" do
          tempo 450
          voice(:bells, plays: :pluck) { note :C4, :quarter; rest :quarter }
          voice(:lead) { note :A4, :half }
        end
      end
      game_loop { play_song :s0 }
    end
    runtime = SNES.new.build(game.program(console: :snes)).built.runtime

    assert runtime.key?(SNES::Runtime::Music::PLAYING)
    refute runtime.key?(SNES::Runtime::SoundProgram::MARKS)
  end

  # Every DSP write the console sends the sound program is answered, power-on's too: the program
  # makes its places ready before it first listens, and a wait there would lose the console's first
  # writes, the recordings' table among them (CheckedRun#dropped_writes_difference).
  def test_no_write_to_the_sound_unit_is_dropped
    run = SNES::CheckedRun.new.run(recorded_band.program(console: :snes), frames: 3)

    assert_equal 0, run.writes_dropped
  end
end
