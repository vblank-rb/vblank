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
  #
  # With +effects+ (a Score each, by name), the effect +:high+ is asked every seventh pass from the
  # second, so it is cut off and asked again, and +:low+ every fifth from the first; and the first
  # song has its pad where +pad+.
  private def recorded_band(effects: nil, pad: true)
    VBlank.game("RECORDED", consoles: %i[gba snes]) do
      enable_sound
      sfx = sound_effects :sfx, effects if effects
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
        if pad
          voice(:pad, plays: :organ) do
            note :C3, :half
            rest :quarter
            note :G3, :quarter
          end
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
        if effects
          sfx.play :high if n % 7 == 2
          sfx.play :low if n % 5 == 1
        end
      end
    end
  end

  # Sound effects for the band (#recorded_band): +:high+, two square notes, and +:low+, a drum hit.
  private def band_effects
    score = VBlank::Audio::Score
    note = ->(key, at, length) { score::Note.new(at: at, key: key, length: length) }
    { high: score.new(tempo: 150, priority: 10, parts: [score::Part.new(notes: [note.call(:E5, 0, 6), note.call(:G5, 9, 4)])]),
      low: score.new(tempo: 150, parts: [score::Part.new(plays: :noise, notes: [note.call(:C4, 0, 12)])]) }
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

  # The band beside sound effects of square and noise notes, each ranked over the tune, asked over
  # its recorded notes and a switch, the first cut off and asked again: the effects take the square
  # and noise voices by rank (Reference::Player#claim_channel), and the songs' recorded parts keep
  # theirs, which no effect plays on, so the log, the DSP's registers and the recordings sounding
  # are the interpreter's at every pass. Played on the program whatever the bound says: two lanes
  # beside the effects' voices key later than the budget (EffectWakeCost, "Recorded parts").
  def test_recorded_parts_beside_sound_effects_agree_with_the_interpreter
    program = recorded_band(effects: band_effects).program(console: :snes)
    run = SNES::EffectWakeCost.passing_over { SNES::CheckedRun.new.run(program, frames: 130) }

    assert run.rom.built.runtime.key?(SNES::Runtime::SoundProgram::MARKS), "on the sound program"
    assert_operator run.audio.count { |entry| entry.first == :note && entry[1] == :tune }, :>=, 10
    assert_operator run.audio.count { |entry| entry.first == :voice && entry[2].to_s.start_with?("sfx.") }, :>=, 3
  end

  # The band with one lane to a song (its pad left out) beside the same effects is admitted: the
  # lanes play their frame with the voices' work, so the effects walked before the song's frame
  # delay none of its recorded notes, and the checked run agrees.
  def test_one_lane_beside_sound_effects_is_on_the_sound_program
    program = recorded_band(effects: band_effects, pad: false).program(console: :snes)

    assert SNES::Lowering::Sound.sound_program?(program), "within the bound"
    run = SNES::CheckedRun.new.run(program, frames: 130)
    assert run.rom.built.runtime.key?(SNES::Runtime::SoundProgram::MARKS)
  end

  # A sound effect with a recorded part keeps a game with recorded parts on the console's player,
  # which shares the recordings' voices between the songs and the effects by rank.
  def test_a_sound_effect_with_a_recorded_part_keeps_the_console_player
    score = VBlank::Audio::Score
    plucked = score.new(tempo: 150, parts: [score::Part.new(plays: :pluck, notes: [score::Note.new(at: 0, key: :C4, length: 6)])])

    on_program = ->(effects) { SNES::EffectWakeCost.passing_over { SNES::Lowering::Sound.sound_program?(recorded_band(effects: effects).program(console: :snes)) } }

    refute on_program.call(band_effects.merge(plucked: plucked)), "an effect plays a recording"
    assert on_program.call(band_effects), "the effects play none"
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
