# frozen_string_literal: true

require "test_helper"
require "fm_part_tests"

# A song's parts that play FM instruments, on the Genesis's FM chip. Each game is played on the cartridge and
# the interpreter together (Genesis::CheckedRun), which holds the chip's registers to what the sound log says
# after every pass, so an instrument that never reaches the chip fails there. What is read here is what the
# registers must hold for the YM2612's own documentation (plutiedev.com/ym2612-registers), and what the emulator's
# sound says of the pitch.
class TestGenesisFMParts < Minitest::Test
  include FMPartTests

  Genesis = VBlank::IR::Backends::Genesis
  ChipWrites = Genesis::ChipWrites
  SAMPLE_RATE = 44_100

  # The instrument's algorithm and feedback as register $B0 holds them.
  private def algorithm_byte(instrument) = (instrument.feedback << 3) | instrument.algorithm

  private def fm_registers(run) = run.chip_reads.last.last.last

  private def checked(frames:, &parts) = Genesis::CheckedRun.new.run(genesis(song_game(&parts)), frames: frames)

  private def genesis(program) = program.tap { |game| game.console = :genesis }

  def test_a_part_writes_its_instrument_to_the_voice_it_plays_on
    bell = bell_instrument
    run = checked(frames: 10) { voice(:lead, plays: bell) { |v| v.note :C4, :quarter } }
    registers = fm_registers(run)

    assert_equal algorithm_byte(bell), registers.getbyte(ChipWrites.fm_register(ChipWrites::ALGORITHM, 0))
    bell.operators.each_with_index do |operator, i|
      place = ChipWrites::OPERATOR_PLACES[i]
      assert_equal (operator.detune << 4) | operator.multiple,
                   registers.getbyte(ChipWrites.fm_register(ChipWrites::OPERATOR_SETTINGS, 0, place)), "operator #{i + 1} multiple and detune"
      assert_equal (operator.sustain_level << 4) | operator.release,
                   registers.getbyte(ChipWrites.fm_register(ChipWrites::OPERATOR_RELEASE, 0, place)), "operator #{i + 1} release"
    end
  end

  def test_parts_play_on_voices_of_both_halves_of_the_chip_each_with_its_own_instrument
    bell = bell_instrument
    organ = organ_instrument
    run = checked(frames: 10) do
      voice(:one, plays: bell) { |v| v.note :C4, :quarter }
      voice(:two, plays: organ) { |v| v.note :E4, :quarter }
      voice(:three, plays: bell) { |v| v.note :G4, :quarter }
      voice(:four, plays: organ) { |v| v.note :A4, :quarter }
    end
    registers = fm_registers(run)

    [bell, organ, bell, organ].each_with_index do |instrument, voice|
      assert_equal algorithm_byte(instrument), registers.getbyte(ChipWrites.fm_register(ChipWrites::ALGORITHM, voice)), "voice #{voice + 1}"
    end
  end

  def test_six_parts_play_on_the_chip_and_the_log_holds_to_the_registers
    organ = organ_instrument
    run = checked(frames: 10) do
      6.times { |n| voice(:"fm#{n}", plays: organ) { |v| v.note :C4, :quarter } }
    end

    assert_equal 6, instruments_loaded(run.audio).size
  end

  def test_a_note_that_names_another_instrument_loads_it_into_the_voice
    bell = bell_instrument
    organ = organ_instrument
    run = checked(frames: 40) do
      voice(:lead, plays: bell) do |v|
        v.note :C4, :quarter
        v.note :D4, :quarter, instrument: organ
      end
    end

    assert_equal algorithm_byte(organ), fm_registers(run).getbyte(ChipWrites.fm_register(ChipWrites::ALGORITHM, 0))
  end

  def test_an_instrument_that_listens_to_the_wave_sets_the_chips_wave_and_the_voices_depths
    vibrating = FMInstrument.new(algorithm: 4, lfo_speed: 5, amplitude_depth: 2, pitch_depth: 3,
                                 operators: [{}, {}, { amplitude_modulation: true }, { amplitude_modulation: true }])
    run = checked(frames: 10) { voice(:lead, plays: vibrating) { |v| v.note :C4, :quarter } }
    registers = fm_registers(run)

    assert_equal ChipWrites::LFO_ON | 5, registers.getbyte(ChipWrites::LFO)
    assert_equal ChipWrites::BOTH_SPEAKERS | (2 << 4) | 3, registers.getbyte(ChipWrites.fm_register(ChipWrites::SPEAKERS, 0))
    assert_equal 0x80, registers.getbyte(ChipWrites.fm_register(ChipWrites::OPERATOR_DECAY, 0, ChipWrites::OPERATOR_PLACES[2])) & 0x80
  end

  # The speaker bits of register $B4: bit 7 the left, bit 6 the right (plutiedev.com/ym2612-registers).
  private def speakers_of(run, voice) = fm_registers(run).getbyte(ChipWrites.fm_register(ChipWrites::SPEAKERS, voice)) & 0xC0

  def test_an_fm_part_plays_from_the_speaker_it_is_panned_to
    bell = bell_instrument
    run = checked(frames: 10) do
      voice(:left, plays: bell) { |v| v.pan :left; v.note :C4, :quarter }
      voice(:right, plays: bell) { |v| v.pan :right; v.note :E4, :quarter }
      voice(:both, plays: bell) { |v| v.note :G4, :quarter }
      voice(:centre, plays: bell) { |v| v.pan :center; v.note :A4, :quarter }
    end

    assert_equal [ChipWrites::LEFT_SPEAKER, ChipWrites::RIGHT_SPEAKER, ChipWrites::BOTH_SPEAKERS, ChipWrites::BOTH_SPEAKERS],
                 (0..3).map { |voice| speakers_of(run, voice) }
  end

  def test_a_note_names_its_own_side_and_the_voice_follows_it_note_by_note
    bell = bell_instrument
    sides = lambda do |frames|
      run = checked(frames: frames) do
        voice(:lead, plays: bell) do |v|
          v.note :C4, :quarter, pan: :left
          v.note :D4, :quarter, pan: :right
          v.note :E4, :quarter
        end
      end
      speakers_of(run, 0)
    end

    assert_equal [ChipWrites::LEFT_SPEAKER, ChipWrites::RIGHT_SPEAKER, ChipWrites::BOTH_SPEAKERS], [10, 34, 58].map(&sides)
  end

  def test_a_panned_fm_part_under_a_music_volume_keeps_its_side
    bell = bell_instrument
    b = VBlank::Builder.new
    b.instance_eval do
      enable_sound
      song(:tune) { voice(:lead, plays: bell) { |v| v.pan :right; v.note :C4, :whole } }
      play_song :tune
      music_volume 50
      game_loop { nil }
    end
    b.finalize_program
    run = Genesis::CheckedRun.new.run(genesis(b.program), frames: 10)

    assert_equal ChipWrites::RIGHT_SPEAKER, speakers_of(run, 0)
  end

  def test_a_part_is_heard_at_its_pitch
    sine = sine_instrument
    assert_in_delta 440, pitch_heard { voice(:lead, plays: sine) { |v| v.note :A4, :whole } }, 12
  end

  def test_a_part_that_vibrates_and_a_music_volume_play_against_the_interpreter
    bell = bell_instrument
    run = checked(frames: 40) do
      voice(:lead, plays: bell) do |v|
        v.vibrato depth: :slight, speed: :medium, after: :eighth
        v.note :C4, :half
      end
    end

    assert_operator run.audio.count { |entry| entry.first == :wobble }, :>, 0
  end

  def test_vibrato_moves_the_voices_pitch_registers_while_the_note_holds
    bell = bell_instrument
    pitches = lambda do |vibrato|
      run = checked(frames: 40) do
        voice(:lead, plays: bell) do |v|
          v.vibrato(**vibrato) if vibrato
          v.note :C4, :half
        end
      end
      run.chip_reads.map do |(_, (_, fm))|
        [ChipWrites::FREQUENCY_HIGH, ChipWrites::FREQUENCY_LOW].map { |register| fm.getbyte(ChipWrites.fm_register(register, 0)) }
      end.uniq.reject { |pitch| pitch == [0, 0] }
    end

    assert_equal 1, pitches.call(nil).size, "a note with no vibrato holds one pitch"
    assert_operator pitches.call(depth: :wide, speed: :fast, after: 2).size, :>, 2, "the pitch registers swing to both sides of the note"
  end

  def test_a_sound_effect_with_an_fm_part_is_refused_in_plain_words
    organ = organ_instrument
    b = VBlank::Builder.new
    b.instance_eval do
      enable_sound
      part = VBlank::Audio::Score::Part.new(notes: [VBlank::Audio::Score::Note.new(at: 0, key: :A5, length: 24)], plays: organ)
      blip = VBlank::Audio::Score.new(tempo: 150, priority: 1, parts: [part])
      list = sound_effects :sfx, { blip: blip }
      game_loop { list.play :blip }
    end
    b.finalize_program
    error = assert_raises(Genesis::LoweringError, VBlank::IR::Guardrails::ValidationError) { Genesis.new.build(genesis(b.program)) }

    assert_includes error.message, "FM"
    assert_includes error.message, "song"
  end

  def test_a_part_stops_with_its_song
    bell = bell_instrument
    run = checked(frames: 20) do
      voice(:lead, plays: bell) { |v| v.note :C4, :whole }
    end

    assert_includes run.audio.map(&:first), :note
  end

  def test_a_game_that_plays_a_wave_beside_an_fm_part_is_refused_in_plain_words
    organ = organ_instrument
    b = VBlank::Builder.new
    b.instance_eval do
      enable_sound
      wave :sine, 440
      song(:tune) { voice(:lead, plays: organ) { |v| v.note :C4, :quarter } }
      play_song :tune
      game_loop { nil }
    end
    b.finalize_program
    error = assert_raises(Genesis::LoweringError) { Genesis.new.build(genesis(b.program)) }

    assert_includes error.message, "wave"
    assert_includes error.message, "FM"
  end

  # A song's FM parts and a square part, and a sound effect asked for on the second pass that takes the square
  # voice the song's square part plays on. The effect never takes an FM voice, and the part's notes go on.
  private def effect_beside_fm_game
    organ = organ_instrument
    b = VBlank::Builder.new
    list = nil
    b.instance_eval do
      enable_sound
      song(:tune) do
        tempo 150
        voice(:lead) { |v| v.note :E5, :whole }
        voice(:pad, plays: organ) { |v| v.note :C4, :whole }
        voice(:bass, plays: organ) { |v| v.note :G3, :whole }
      end
      blip = VBlank::Audio::Score.new(tempo: 150, priority: 1, parts: [VBlank::Audio::Score::Part.new(notes: [VBlank::Audio::Score::Note.new(at: 0, key: :A5, length: 12)])])
      list = sound_effects :sfx, { blip: blip }
      play_song :tune
      pass = 0
      game_loop do
        pass += 1
        list.play :blip if pass == 10
      end
    end
    b.finalize_program
    genesis(b.program)
  end

  def test_sound_effects_play_beside_fm_parts_and_the_parts_play_on
    run = Genesis::CheckedRun.new.run(effect_beside_fm_game, frames: 40)
    struck = run.audio.filter_map { |entry| entry[1] if entry.first == :voice && entry[3].to_i.positive? }

    assert_includes struck, 5, "the first FM part sounds"
    assert_includes struck, 6, "the second FM part sounds"
    assert_operator run.audio.count { |entry| entry.first == :note }, :>=, 4, "the song's notes and the effect's"
  end

  # One operator heard, the others taken right down: a sine at the note's pitch.
  private def sine_instrument
    FMInstrument.new(algorithm: 7, operators: [{ multiple: 1 }, { total_level: 127 }, { total_level: 127 }, { total_level: 127 }])
  end

  # The strongest pitch of the sound a game makes after its first few frames, in Hz.
  private def pitch_heard(&parts)
    run = Genesis::HeadlessRun.new(keep_sound: true)
    run.run(genesis(song_game(&parts)), frames: 20)
    left = run.sound_made.each_slice(2).map(&:first).last(SAMPLE_RATE / 6)
    middle = left.sum.fdiv(left.size)
    rises = left.each_cons(2).count { |before, after| before < middle && after >= middle }
    rises * SAMPLE_RATE.fdiv(left.size)
  end
end
