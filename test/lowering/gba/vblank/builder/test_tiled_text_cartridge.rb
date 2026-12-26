# frozen_string_literal: true

require "test_helper"
require "all/vblank/builder/test_tiled_text"

# Tiled-mode text on the Advance's cartridge, read in the emulator. What the text shows, asked
# of every run, is in test/all/vblank/builder/test_tiled_text.rb.
class TestTiledTextCartridge < Minitest::Test
  include TiledTextGames

  # ...and the console does the same thing with it. The words show once their line has run, on
  # the frames TiledTextGames#frames_on_and_off names for the interpreter. The console boots one
  # frame before the loop's first wait, so it shows each of them one frame later (see
  # Differential::BOOT_FRAMES).
  def test_a_blinking_prompt_blinks_on_the_console
    prog = blinking_prompt_program
    rom = ROM.assemble(GBA.new.lower(prog), title: "BLINK", code: "BBLI", maker: "01")
    on = assert_emulator_loads_rom(rom, frames: 3)
    off = assert_emulator_loads_rom(rom, frames: 4)

    assert lit_pixels(on, "A", 100, 20).all? { |x, y| on.white?(x, y) }, "the plain label shows"
    assert lit_pixels(on, "B", 140, 20).all? { |x, y| on.white?(x, y) }, "the prompt shows while blink is 1"
    assert lit_pixels(off, "A", 100, 20).all? { |x, y| off.white?(x, y) }, "the plain label still shows"
    refute lit_pixels(off, "B", 140, 20).any? { |x, y| off.white?(x, y) }, "the prompt is gone while blink is 0"
  end

  # A scene that a pause leaves out keeps its number up, beside its fixed word.
  def test_a_number_stays_up_through_a_pause_on_the_console
    program = paused_count_program
    assert_console_shows(program, frames: 3..15) { |frame| paused_count(frame - 2) }
    assert_console_shows(program, frames: 3..15, column: 140) { "B" }
  end

  # Every frame of +frames+ shows at (+column+, 20) the character the block gives for it.
  private def assert_console_shows(program, frames:, column: 100)
    rom = ROM.assemble(GBA.new.lower(program), title: "FRAMES", code: "BFRM", maker: "01")
    frames.each do |frame|
      shown = assert_emulator_loads_rom(rom, frames: frame)
      lit = (0...8).to_a.product((0...8).to_a).select { |dx, dy| shown.white?(column + dx, 20 + dy) }
      wanted = Fonts.get(:default).enum_for(:each_pixel, yield(frame)).to_a

      assert_equal wanted.sort, lit.sort, "frame #{frame} of the console"
    end
  end

  # The screen coordinates of every lit pixel of +char+'s glyph drawn at (gx, gy).
  private def lit_pixels(_verifier, char, gx, gy)
    pixels = []
    Fonts.get(:default).each_pixel(char) { |dx, dy| pixels << [gx + dx, gy + dy] }
    pixels
  end

  # --- hardware: the same HUD renders on the console ---

  def test_the_hud_renders_on_the_console
    prog = hud_program do
      score = 42
      once_a_frame { score += 1 if pressed(:a) } # a write, so that score is a number the game keeps
      draw_number :score, 100, 20, :white, digits: 2
    end
    rom = ROM.assemble(GBA.new.lower(prog), title: "HUD", code: "BHUD", maker: "01")
    v = assert_emulator_loads_rom(rom, frames: 3)
    cell = Fonts.get(:default).cell_w
    # A lit pixel of "4" and of "2" should be white on the real framebuffer.
    Fonts.get(:default).each_pixel("4") do |dx, dy|
      assert v.white?(100 + dx, 20 + dy), "‘4’ pixel (#{dx},#{dy}) on hardware"
      break
    end
    Fonts.get(:default).each_pixel("2") do |dx, dy|
      assert v.white?(100 + cell + dx, 20 + dy), "‘2’ pixel (#{dx},#{dy}) on hardware"
      break
    end
  end
end
