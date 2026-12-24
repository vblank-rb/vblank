# frozen_string_literal: true

require "digest"
require "test_helper"
ShareableConstants.require_file(VBlank.root.join("test/painted_sparks").to_s)
ShareableConstants.require_file(VBlank.root.join("examples/tiles").to_s)
ShareableConstants.require_file(VBlank.root.join("examples/buffered_bounce").to_s)

# A Super Nintendo cartridge with a Super FX 2 (`variants: { snes: :superfx }`): its header says
# so, bsnes takes it as that board (the chip's RAM is there, at $70:0000, as the board table
# says), and the game's own code plays on it exactly as on a plain cartridge. A plain cartridge's
# bytes are what they were before the board was made.
class TestSNESSuperFXBoard < Minitest::Test
  W65816 = VBlank::IR::Backends::SNES::W65816
  Linker = VBlank::IR::Backends::SNES::Linker
  SNESROM = VBlank::Cartridge::SNESROM
  H = VBlank::Console::SNESHardware

  # The SHA-256 of each game's plain cartridge. A plain cartridge must not change by a byte
  # because another board exists; a change to the SNES lowering that is meant to change plain
  # cartridges records new digests here, in the same commit.
  PLAIN_DIGESTS = {
    Tiles => "e7bcf3982b29b899f7f4eb13ae70bc523c44497fe9ff77e474a4370b07365eab",
    BufferedBounce => "d77ef7dee65c2e92a375b184427214c283cf89ea42aab524490f3a6f4f94017f",
    PaintedSparks => "614ccb53e3036904a27991f4cb3a54988e891068987ce805622bd43dc8c6cdce"
  }.freeze

  def test_a_plain_cartridge_is_byte_for_byte_what_it_was
    PLAIN_DIGESTS.each do |game, digest|
      rom = game::GAME.build_rom(console: :snes, profile: false, out: nil, err: nil)
      assert_equal digest, Digest::SHA256.hexdigest(rom.bytes), "#{game}'s plain cartridge changed"
    end
  end

  def test_the_header_says_super_fx_board
    bytes = PaintedSparks::GAME.build_rom(console: :snes, variant: :superfx, profile: false, out: nil, err: nil).bytes

    assert_equal 0x20, bytes.getbyte(H::MAP_MODE_AT), "LoROM, read slowly"
    assert_equal 0x14, bytes.getbyte(H::CARTRIDGE_TYPE_AT), "ROM, a Super FX and its RAM"
    assert_equal 0x33, bytes.getbyte(H::MAKER_AT), "an extended header"
    assert_equal 6, bytes.getbyte(H::EXPANSION_RAM_AT), "64K of the chip's RAM (1K << 6)"
    assert SNESROM.header?(bytes)
  end

  def test_bsnes_gives_the_chip_its_ram_at_bank_70
    ram = chip_ram_after_writing(0x5A, board: SNESROM::SUPER_FX)
    assert_equal 0x10000, ram.bytesize, "bsnes gave the board the chip's 64K"
    assert_equal 0x5A, ram.getbyte(0)
    assert_empty chip_ram_after_writing(0x5A, board: SNESROM::PLAIN), "a plain cartridge has no chip RAM"
  end

  def test_a_game_plays_on_the_super_fx_board_as_on_the_interpreter
    run = game_player.run(PaintedSparks::GAME.program(console: :snes, variant: :superfx), frames: 60)

    assert yellow_dot_seen?(run), "sparks are falling"
  end

  # Is there a yellow dot, as a spark is drawn, anywhere on the picture?
  private def yellow_dot_seen?(run)
    yellow = VBlank::Graphics::Color.resolve(:yellow)
    (0...256).any? { |x| (0...224).any? { |y| run.screen.pixel(x, y) == yellow } }
  end

  # What the console sees in the chip's RAM after a tiny cartridge stores +byte+ at $70:0000, read
  # back as the emulator's save memory, empty when the cartridge has none.
  private def chip_ram_after_writing(byte, board:)
    asm = W65816.new("boot", home: :first)
    asm.instance_eval do
      label "reset"
      sei
      clc
      xce
      sep 0x20
      lda byte
      sta long(0x700000)
      label "forever"
      bra "forever"
    end
    linked = Linker.new([asm.section]).link
    rom = SNESROM.new(linked.banks, title: "CHIP RAM", vectors: { reset: linked.address_of("reset") & 0xFFFF },
                                    board: board)
    Dir.mktmpdir do |dir|
      path = File.join(dir, "chip.sfc")
      rom.write(path)
      core = VBlank::Diagnostics::Emulator.open_snes(path)
      3.times { core.run_frame }
      core.save_ram
    ensure
      core&.destroy
    end
  end
end
