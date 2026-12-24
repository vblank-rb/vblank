# frozen_string_literal: true

require "test_helper"

# A game says which consoles it is for (`consoles:`), and is built for any of them: its block reads
# the screen it is being built for (`screen_width`, `screen_height`), so one game lays itself out
# for the Advance's 240×160 and the Game Boy Color's 160×144 alike. A game for the Advance alone is
# refused for the Color in plain words.
class TestGameConsoles < Minitest::Test
  GAME = VBlank.game("BOTH", consoles: %i[gba gbc]) do
    wide = screen_width
    tall = screen_height
    game_loop do
      wide += 1 if pressed(:a) # writes, so that the tests can read both by name
      tall += 1 if pressed(:a)
      wait_vblank
    end
  end

  ADVANCE_ONLY = VBlank.game("ADVANCE", consoles: %i[gba]) { _x = 1 }

  private def interpreted(program) = Reference.new.run(program, frames: 1)

  def test_the_block_reads_the_screen_of_the_console_it_is_built_for
    assert_equal [240, 160], interpreted(GAME.program).then { |run| [run[:wide], run[:tall]] }
    assert_equal [160, 144], interpreted(GAME.program(console: :gbc)).then { |run| [run[:wide], run[:tall]] }
  end

  def test_the_interpreter_plays_a_color_program_on_the_colors_screen
    screen = interpreted(GAME.program(console: :gbc)).screen

    assert_equal [160, 144], [screen.width, screen.height]
  end

  def test_a_game_for_the_color_builds_a_color_cartridge_named_for_it
    rom = GAME.build_rom(console: :gbc, out: nil, err: nil, profile: false)

    assert_kind_of VBlank::Cartridge::GBCROM, rom
    assert rom.valid_header?
    assert_equal "both.gbc", GAME.default_filename(console: :gbc)
    assert_equal "both.gba", GAME.default_filename
  end

  def test_a_game_for_the_advance_alone_is_refused_for_the_color_naming_both_screens
    error = assert_raises(ArgumentError) { ADVANCE_ONLY.program(console: :gbc) }

    assert_match(/written for the Game Boy Advance, not the Game Boy Color/, error.message)
    assert_match(/160×144/, error.message)
    assert_match(/consoles: %i\[gba gbc\]/, error.message)
  end

  COLOR_ONLY = VBlank.game("COLOR", consoles: %i[gbc]) { _x = 1 }

  # A PlayStation program and a DOS program both end .exe, so a game for both would write one of
  # them over the other.
  def test_a_game_for_two_consoles_whose_files_end_alike_names_each_file_for_its_console
    game = VBlank.game("TWO EXE", consoles: %i[gba ps1 dos]) { _x = 1 }
    names = game.consoles.map { |console| game.default_filename(console: console) }

    assert_equal %w[two_exe.gba two_exe-ps1.exe two_exe-dos.exe], names
  end

  # A game laid out for the color, on the Advance (Console::AdvanceKit::COLOR_SCREEN): it keeps
  # the Color's screen, and the Advance shows that screen in a border.
  COLOR_ON_ADVANCE = VBlank.game("FRAMED", consoles: %i[gbc gba], variants: { gba: :color_screen }) do
    wide = screen_width
    tall = screen_height
    game_loop do
      wide += 1 if pressed(:a) # writes, so that the tests can read both by name
      tall += 1 if pressed(:a)
      wait_vblank
    end
  end

  def test_a_game_for_the_color_alone_is_told_how_to_keep_its_screen_on_the_advance
    error = assert_raises(ArgumentError) { COLOR_ONLY.program(console: :gba) }

    assert_match(/written for the Game Boy Color, not the Game Boy Advance/, error.message)
    assert_match(/variants: \{ gba: :color_screen \}/, error.message)
  end

  def test_a_color_game_built_for_the_advance_keeps_the_colors_screen
    program = COLOR_ON_ADVANCE.program(console: :gba)
    run = interpreted(program)

    assert_equal [160, 144], [run[:wide], run[:tall]]
    assert_equal [160, 144], [run.screen.width, run.screen.height], "the interpreter plays it on the Color's screen"
    assert_equal [240, 160], program.described_console.whole_screen_size
    assert_equal [40, 8], program.described_console.border_corner
  end

  # Nothing is taken to be for the Advance: a game that names no console is refused where it is
  # named, saying what to write.
  def test_a_game_that_names_no_console_is_refused_saying_what_to_write
    error = assert_raises(ArgumentError) { VBlank.game("SILENT") { _x = 1 } }

    assert_match(/SILENT does not say which consoles it is for/, error.message)
    assert_match(/consoles: %i\[gba\]/, error.message)
    assert_match(/consoles: %i\[gba gbc\]/, error.message)
  end

  # More than two consoles are listed with commas, and DOS takes no "the".
  def test_a_console_a_game_is_not_for_is_refused_listing_the_consoles_it_is_for
    many = VBlank.game("MANY", consoles: %i[gbc snes dos]) { _x = 1 }
    two = VBlank.game("TWO", consoles: %i[gba gbc]) { _x = 1 }

    of_many = assert_raises(ArgumentError) { many.program(console: :gba) }
    of_two = assert_raises(ArgumentError) { two.program(console: :dos) }

    assert_includes of_many.message, "written for the Game Boy Color, the Super Nintendo and DOS, not the Game Boy Advance."
    assert_includes of_two.message, "written for the Game Boy Advance and the Game Boy Color, not DOS."
  end

  def test_a_setting_of_another_console_is_refused_listing_the_consoles_the_game_is_for
    error = assert_raises(ArgumentError) { VBlank.game("MANY", consoles: %i[gbc snes dos], maker: "AB") { _x = 1 } }

    assert_includes error.message, "Only the Game Boy Advance has this setting. MANY is for the Game Boy Color, " \
                                   "the Super Nintendo and DOS."
    assert_includes error.message, "Or name the Game Boy Advance in `consoles:`."
  end

  def test_a_console_there_is_not_is_refused_naming_the_ones_there_are
    error = assert_raises(ArgumentError) { VBlank.game("X", consoles: %i[gba nes]) { _x = 1 } }

    assert_match(/no console named :nes/, error.message)
  end

  def test_a_chip_is_named_beside_the_consoles
    game = VBlank.game("CHIPPED", consoles: %i[gba snes], variants: { snes: :superfx }) { _x = 1 }

    assert_equal :superfx, game.variant_for(:snes)
    assert_nil game.variant_for(:gba)
    assert_equal :superfx, game.program(console: :snes).variant
    assert_nil game.program(console: :snes, variant: nil).variant
  end

  def test_a_variant_the_console_does_not_have_is_refused_naming_the_ones_it_has
    error = assert_raises(ArgumentError) { VBlank.game("X", consoles: %i[snes], variants: { snes: :dsp1 }) { _x = 1 } }

    assert_match(/has no variant named :dsp1/, error.message)
    assert_match(/:superfx/, error.message)
  end

  def test_a_variant_for_a_console_the_game_is_not_for_is_refused
    error = assert_raises(ArgumentError) { VBlank.game("X", consoles: %i[gba], variants: { snes: :superfx }) { _x = 1 } }

    assert_match(/not for it/, error.message)
    assert_match(/add :snes to consoles:/, error.message)
  end

  # Each console reads its own size of sprite piece; a console not named keeps 8×8.
  def test_a_sprite_piece_size_is_named_by_console
    game = VBlank.game("TALL", consoles: %i[gba gbc], sprite_piece_size: { gbc: [8, 16] }) { _x = 1 }

    assert_equal [8, 16], game.program(console: :gbc).sprite_piece_size_on(:gbc)
    assert_nil game.program(console: :gba).sprite_piece_size_on(:gba)
  end

  def test_a_sprite_piece_size_for_a_console_the_game_is_not_for_is_refused
    error = assert_raises(ArgumentError) do
      VBlank.game("X", consoles: %i[gba], sprite_piece_size: { gbc: [8, 16] }) { _x = 1 }
    end

    assert_match(/not for it/, error.message)
    assert_match(/add :gbc to consoles:/, error.message)
  end

  def test_variants_that_are_not_a_hash_are_refused
    error = assert_raises(ArgumentError) { VBlank.game("X", consoles: %i[snes], variants: :superfx) { _x = 1 } }

    assert_match(/variants: \{ snes: :superfx \}/, error.message)
  end
end
