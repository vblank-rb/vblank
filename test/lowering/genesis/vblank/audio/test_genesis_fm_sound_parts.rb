# frozen_string_literal: true

require "test_helper"
require "stringio"

# A song part that plays an instrument made with `fm:`, on the Genesis: the sound is four operators
# of the console's FM chip, loaded into a voice, and the cartridge holds no recording of it. Each
# game is played on the cartridge and the interpreter together (Genesis::CheckedRun), which holds
# the chip's registers to what the sound log says after every pass.
class TestGenesisFMSoundParts < Minitest::Test
  Genesis = VBlank::IR::Backends::Genesis
  ChipWrites = Genesis::ChipWrites
  Sounds = VBlank::Audio::TwoOperatorSound
  FM_CHANNEL = VBlank::IR::Tunes::FM_CHANNEL

  def test_the_part_loads_the_sound_into_a_voice_and_keys_each_note
    run = checked(song_game, frames: 40)

    assert_includes run.audio, [:instrument, FM_CHANNEL, Sounds::BUILT_IN[:bell].fm_instrument]
    assert_equal [523, 659], run.audio.filter_map { |kind, channel, _, hz| hz.round if kind == :voice && channel == FM_CHANNEL && hz.positive? }
    refute run.audio.any? { |kind,| kind == :sample }
  end

  def test_the_cartridge_holds_no_recording_of_the_sound
    held = Sounds::BUILT_IN[:bell].recording.bytes.unpack("c*").map { |sample| sample + 128 }.pack("C*")
    rom = VBlank.game("FMPART", consoles: %i[gba genesis], &song_block).build_rom(console: :genesis, out: StringIO.new, err: StringIO.new)

    refute rom.bytes.include?(held.byteslice(200, 64)), "the cartridge holds the recording"
  end

  # A game's wave is the chip's first voice, so its FM parts start at the second.
  def test_beside_a_wave_the_parts_start_at_the_second_voice
    run = checked(song_game(beside_wave: true), frames: 40)
    registers = run.chip_reads.last.last.last

    assert_includes run.audio, [:instrument, FM_CHANNEL + 1, Sounds::BUILT_IN[:bell].fm_instrument]
    assert_equal 4, registers.getbyte(ChipWrites.fm_register(ChipWrites::ALGORITHM, 1)) & 7
    assert_equal ChipWrites::FOUR_SINES, registers.getbyte(ChipWrites.fm_register(ChipWrites::ALGORITHM, 0))
  end

  # Each part is a voice of the chip, so a song can have as many as it has voices, where it had one
  # recording at a time.
  def test_several_parts_play_the_sound_at_once
    run = checked(song_game(parts: 3), frames: 20)

    assert_equal [0, 1, 2].map { |at| FM_CHANNEL + at }, run.audio.filter_map { |kind, channel,| channel if kind == :instrument }
  end

  def test_a_sound_played_by_name_is_not_kept_as_a_recording_either
    held = Sounds::BUILT_IN[:organ].recording.bytes.unpack("c*").map { |sample| sample + 128 }.pack("C*")
    game = proc do
      organ = instrument :organ, fm: :organ
      game_loop { organ.play :C4 }
    end
    rom = VBlank.game("FMPLAY", consoles: %i[gba genesis], &game).build_rom(console: :genesis, out: StringIO.new, err: StringIO.new)

    refute rom.bytes.include?(held.byteslice(200, 64)), "the cartridge holds the recording"
  end

  private def checked(program, frames:) = Genesis::CheckedRun.new.run(program, frames: frames)

  private def song_game(beside_wave: false, parts: 1)
    VBlank.game("FMPART", consoles: %i[gba genesis], &song_block(beside_wave: beside_wave, parts: parts)).program(console: :genesis)
  end

  private def song_block(beside_wave: false, parts: 1)
    proc do
      instrument :bell, fm: :bell
      song(:tune) do
        tempo 150
        parts.times do |at|
          voice(:"part#{at}", plays: :bell) do |v|
            v.note :C5, :quarter
            v.note :E5, :quarter
          end
        end
      end
      play_song :tune
      passes = 0
      game_loop do
        passes += 1
        wave :triangle, 220 if beside_wave && passes == 2
      end
    end
  end
end
