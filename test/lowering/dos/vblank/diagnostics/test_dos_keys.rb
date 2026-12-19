# frozen_string_literal: true

require "test_helper"
require "tmpdir"

# Any key of a PC keyboard (IR::Buttons::KEYBOARD_NAMES: key_a, key_f5, key_enter and the rest)
# can be held in a DOS program by a test, a film and a tape, by the same name; a program VBlank
# built reads only the keys of its pad, as before.
class TestDOSKeys < Minitest::Test
  DOS = VBlank::IR::Backends::DOS
  Buttons = VBlank::IR::Buttons

  # A .COM program that copies what the keyboard port says into the byte at 0000:0600h, forever.
  COPY_KEYBOARD_PORT = [0x31, 0xC0, 0x8E, 0xD8, 0xE4, 0x60, 0xA2, 0x00, 0x06, 0xEB, 0xF9].pack("C*").freeze

  SCAN_CODES = { key_q: 0x10, key_p: 0x19, key_a: 0x1E, key_m: 0x32, key_1: 0x02, key_0: 0x0B, key_f1: 0x3B, key_f10: 0x44,
                 key_f12: 0x58, key_escape: 0x01, key_space: 0x39 }.freeze

  def setup
    VBlank::Diagnostics::Emulator.load_dos!
  end

  private def program_of(&game) = VBlank.game("DOSGAME", consoles: %i[dos], &game).program(console: :dos)

  # A program that reports the keys it reads, played by a probe a frame at a time.
  private def reading_keys
    Dir.mktmpdir("dos-keys") do |dir|
      path = File.join(dir, "KEYS.COM")
      File.binwrite(path, COPY_KEYBOARD_PORT)
      probe = VBlank::Diagnostics::DOSProbe.new(path, hold: false, built: false)
      probe.step(5)
      yield probe
    ensure
      probe&.close
    end
  end

  def test_the_names_of_the_keys_a_build_knows_are_the_names_the_emulator_takes
    assert_equal RubyDOSEmulator::Keyboard::KEYS.keys.sort, Buttons::KEYBOARD_NAMES.sort
  end

  def test_a_test_holds_each_key_in_a_program_that_reports_the_keys_it_reads
    reading_keys do |probe|
      SCAN_CODES.each do |key, code|
        probe.step(5, keys: Buttons.mask(key))

        assert_equal code, probe.peek_linear(0x600, 1).getbyte(0), key.to_s
        probe.step(5)
      end
    end
  end

  def test_a_pad_button_and_a_key_that_are_one_key_press_it_once
    reading_keys do |probe|
      probe.step(5, keys: Buttons.mask(%i[up key_up]))

      assert_equal 0x48, probe.peek_linear(0x600, 1).getbyte(0)
    end
  end

  # An EXE that tells the reader where its data segment is, as every program does, then copies the
  # keyboard port into the first byte of it, again and again.
  private def port_reading_exe
    asm = VBlank::IR::Backends::DOS::X86.new
    asm.mov_segment(:ax, :data)
    asm.mov(:ds, :ax)
    asm.xor(:bx, :bx)
    asm.mov(:es, :bx)
    asm.mov(VBlank::IR::Backends::DOS::X86.mem(nil, VBlank::Diagnostics::DOSMemory::DATA_SEGMENT_AT, seg: :es), :ax)
    asm.label("again")
    asm.in_byte(VBlank::Console::DOSHardware::KEYBOARD_PORT)
    asm.mov(VBlank::IR::Backends::DOS::X86.mem(nil, 0, size: 8), :al)
    asm.jmp("again")
    data_segment = (asm.here + 15) / 16
    assembled = asm.assemble(data: data_segment)
    VBlank::Cartridge::DOSEXE.new(assembled.bytes.ljust(data_segment * 16, "\0"), title: "PORT", entry: [0, 0],
                                  stack: [data_segment, 0xFFFE], extra_paragraphs: 0x1000,
                                  relocations: assembled.segment_words.map { |at| [0, at] })
  end

  # What the reader a film and a test play a cartridge through hands to a program, key by key:
  # Escape and Space, the two a program's menu needs.
  def test_the_reader_holds_escape_and_space_in_a_program_that_reads_the_keyboard_port
    reader = VBlank::Diagnostics::Verifier.new(port_reading_exe, frames: 5)

    reader.step(5, keys: Buttons.mask(:key_escape))

    assert_equal 0x01, reader.mem8(0)
    reader.step(5, keys: 0)
    reader.step(5, keys: Buttons.mask(:key_space))

    assert_equal 0x39, reader.mem8(0)
  end

  def test_a_film_side_steps_a_dos_program_with_a_key_held
    side = VBlank::Diagnostics::FilmCartridge.open(port_reading_exe)
    side.step(3, keys: Buttons.mask(:key_escape))
    side.step(3, keys: Buttons.mask(%i[key_space key_q]))
  ensure
    side&.close
  end

  def test_a_tape_holds_keys_by_the_same_names_in_the_console_order
    tape = VBlank::Playthroughs::Tape.parse(<<~TAPE)
      vblank tape 1
      recorded on: KEYS 0x00000000
      starts from: power-on

      3 key_f5 left key_q
      2 -
    TAPE

    assert_equal %i[left key_q key_f5], tape.steps.first.buttons
    assert_includes tape.to_s, "3 left key_q key_f5"
    assert_includes VBlank::Playthroughs::Playthrough.pressable_buttons, :key_enter
  end

  def test_a_name_that_is_no_key_is_still_refused_in_a_tape
    error = assert_raises(ArgumentError) do
      VBlank::Playthroughs::Tape.parse("vblank tape 1\nrecorded on: KEYS 0x00000000\nstarts from: power-on\n\n3 key_nothing\n")
    end
    assert_match(/key_nothing/, error.message)
  end

  # A program VBlank built reads its pad's keys and lets the rest of the keyboard go by.
  def test_a_built_game_ignores_every_key_that_is_not_one_of_its_pad
    program = program_of do
      screen :bitmap
      held_passes = var :held_passes, 0
      lefts = var :lefts, 0
      game_loop do
        held_passes += 1 if held(:any)
        lefts += 1 if held(:left)
      end
    end
    others = %i[key_q key_f5 key_1 key_delete key_backspace key_tab key_caps_lock]
    played = DOS::CheckedRun.new.input_each_frame { |frame| frame < 8 ? others : [:left, *others] }.run(program, frames: 14)

    assert_operator played[:lefts], :>, 0
    assert_equal played[:lefts], played[:held_passes], "no other key held a button"
  end
end
