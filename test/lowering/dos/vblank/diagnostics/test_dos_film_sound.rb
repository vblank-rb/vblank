# frozen_string_literal: true

require "test_helper"
require "tmpdir"

# played, and a film side answers them (last_frame_samples) at the rate the film expects, for a
# program VBlank built and one it did not alike.
# VBlank built and one it did not alike.
class TestDOSFilmSound < Minitest::Test
  X86 = VBlank::IR::Backends::DOS::X86
  Buttons = VBlank::IR::Buttons

  SPACE = 0x39 # the scan code the program waits for, then sounds a tone
  TONE_DIVISOR = 1193 # the timer's count for about 1000 Hz, which the speaker plays
  PAIRS_A_FRAME = (600..740) # 44,100 pairs a second, at 70 frames a second in a graphics mode and 60 before it

  def setup
    VBlank::Diagnostics::Emulator.load_dos!
  end

  # An EXE that waits for the Space key, then puts a tone on the PC speaker and sets the first byte
  # of its data segment to 1, in the same frame, so a test can tell which frame the program started
  # the tone in.
  private def tone_on_space
    asm = X86.new
    asm.mov_segment(:ax, :data)
    asm.mov(:ds, :ax)
    asm.xor(:bx, :bx)
    asm.mov(:es, :bx)
    asm.mov(X86.mem(nil, VBlank::Diagnostics::DOSMemory::DATA_SEGMENT_AT, seg: :es), :ax)
    asm.mov(X86.mem(nil, 0, size: 8), 0)
    asm.label("wait")
    asm.in_byte(VBlank::Console::DOSHardware::KEYBOARD_PORT)
    asm.cmp(:al, SPACE)
    asm.jne("wait")
    asm.mov(:al, 0xB6) # timer channel 2, a square wave
    asm.out_byte(0x43)
    asm.mov(:ax, TONE_DIVISOR)
    asm.out_byte(0x42)
    asm.mov(:al, :ah)
    asm.out_byte(0x42)
    asm.in_byte(0x61)
    asm.or(:al, 3) # the speaker, from the timer
    asm.out_byte(0x61)
    asm.mov(X86.mem(nil, 0, size: 8), 1)
    asm.label("forever")
    asm.jmp("forever")
    data_segment = (asm.here + 15) / 16
    assembled = asm.assemble(data: data_segment)
    VBlank::Cartridge::DOSEXE.new(assembled.bytes.ljust(data_segment * 16, "\0"), title: "TONE", entry: [0, 0],
                                  stack: [data_segment, 0xFFFE], extra_paragraphs: 0x1000,
                                  relocations: assembled.segment_words.map { |at| [0, at] })
  end

  # The same program as another linker makes it: no VBlank signature in its header.
  private def foreign_bytes(exe)
    bytes = exe.bytes.dup
    bytes[VBlank::Cartridge::DOSEXE::SIGNATURE_AT, VBlank::Cartridge::DOSEXE::SIGNATURE.bytesize] =
      "\0" * VBlank::Cartridge::DOSEXE::SIGNATURE.bytesize
    bytes
  end

  private def loudest(samples) = samples.map(&:abs).max.to_i

  private def with_program_file(bytes)
    Dir.mktmpdir("dos-film-sound") do |dir|
      path = File.join(dir, "TONE.EXE")
      File.binwrite(path, bytes)
      yield path
    end
  end

  private def probe_over(path, built:)
    VBlank::Diagnostics::DOSProbe.new(path, hold: false, built: built)
  end

  def test_a_probe_hands_the_sound_of_each_frame_it_played_and_a_silent_frame_is_silent
    with_program_file(tone_on_space.bytes) do |path|
      probe = probe_over(path, built: true)
      probe.step(3)

      assert_equal 3, probe.audio_by_frame.size
      probe.audio_by_frame.each { |frame| assert_equal 0, loudest(frame.unpack("s<*")) }
      probe.step(2, keys: Buttons.mask(:key_space))
      heard = probe.audio_by_frame.map { |frame| frame.unpack("s<*") }

      assert_equal 2, heard.size
      assert(heard.all? { |samples| PAIRS_A_FRAME.cover?(samples.size / 2) }, "a frame's own pairs, not a run's")
    ensure
      probe&.close
    end
  end

  # A frame's samples are what the core mixed while that frame ran. The core's mixer is one frame
  # behind the program, measured by a program that sets a marker in the frame it sounds the tone in:
  # the tone is in the next frame's samples, and not in the frame's own or the one after (which a
  # probe that took a frame's sound a frame early or late would give).
  def test_the_samples_of_a_frame_are_that_frames_and_not_the_next_ones
    with_program_file(tone_on_space.bytes) do |path|
      probe = probe_over(path, built: true)
      started_in = nil
      heard_in = nil
      12.times do |frame|
        probe.step(1, keys: frame < 4 ? 0 : Buttons.mask(:key_space))
        started_in ||= frame if probe.read8(0) == 1
        heard_in ||= frame if loudest(probe.audio_by_frame.first.unpack("s<*")).positive?
      end

      assert_operator started_in, :>, 3
      assert_equal started_in + 1, heard_in
    ensure
      probe&.close
    end
  end

  def test_a_film_side_answers_the_samples_of_the_frame_it_played_last_for_built_and_foreign_programs
    exe = tone_on_space
    { "built" => exe.bytes, "foreign" => foreign_bytes(exe) }.each do |kind, bytes|
      with_program_file(bytes) do |path|
        side = VBlank::Diagnostics::FilmCartridge.open(path)
        side.step(3)

        assert_equal 0, loudest(side.last_frame_samples), "#{kind}: silent before the key"
        side.step(4, keys: Buttons.mask(:key_space))

        assert_operator loudest(side.last_frame_samples), :>, 1000, "#{kind}: the tone is heard"
        assert(PAIRS_A_FRAME.cover?(side.last_frame_samples.size / 2), "#{kind}: one frame's samples")
      ensure
        side&.close
      end
    end
  end

  def test_the_sound_of_a_dos_program_comes_at_the_rate_the_emulator_hands_it_over
    assert_equal 44_100, VBlank::Diagnostics::SoundRecording::CARTRIDGE_RATES.fetch(:dos)
  end
end
