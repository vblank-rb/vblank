# frozen_string_literal: true

require "test_helper"

require "stringio"
require "tmpdir"

# Which parts of the library serve each console, asked of one place (Console::Kit): a game for a
# console is built by that console's build into its own kind of cartridge, and nothing outside a
# console's own code asks which console it is by comparing names.
class TestKit < Minitest::Test
  Console = VBlank::Console

  # The game is one every console's build makes, pictures or none: the PlayStation's draws nothing yet.
  def test_each_consoles_game_is_its_kits_kind_of_cartridge
    Console.kits.each do |kit|
      rom = VBlank.build("KIT", console: kit.name, out: StringIO.new, err: StringIO.new) do
        steps = 0
        game_loop { steps += 1 }
      end

      assert_kind_of kit.cartridge, rom, "a game for :#{kit.name}"
      assert_equal kit.name, rom.console
    end
  end

  # What the one reader asks of every console's part of it (Console::Kit, "reading"), so a console
  # added without one of them fails here rather than in the middle of a test that reads its cartridge.
  READING_ANSWERS = %i[passes sprites].freeze

  def test_every_consoles_part_of_the_reader_answers_what_the_reader_asks
    Console.kits.each do |kit|
      assert_kind_of VBlank::Diagnostics::Verifier::PaletteLayout, kit.reading::PALETTE, kit.title
      assert_kind_of VBlank::Diagnostics::Verifier::SaveFileLayout, kit.reading::SAVE_FILE, kit.title
      assert_empty READING_ANSWERS.reject { |question| kit.reading.method_defined?(question) }, kit.title
      assert kit.reading.private_method_defined?(:watch_passes!), "#{kit.title}: set up before the first frame"
    end
  end

  # What any console's cartridge is asked (Console::Kit, "the cartridge"), answered the same way by
  # each. Its profile needs the emulator, so it is asked of in the tests of each profiler.
  def test_every_consoles_cartridge_answers_what_a_cartridge_is_asked
    Console.kits.each do |kit|
      rom = VBlank.build("KITCART", console: kit.name, out: nil, err: nil) do
        score = var :score, 3
        game_loop { score += 1 }
      end
      Dir.mktmpdir do |dir|
        path = File.join(dir, "kit#{kit.description.extension}")
        rom.write(path)

        assert_equal rom.buffer.b, File.binread(path), kit.name
      end

      assert_equal rom.buffer.bytesize, rom.size, kit.name
      assert kit.cartridge.header?(rom.buffer), kit.name
      assert_match(/\AKITCART/, rom.header_title, kit.name)
      assert_equal kit.name, rom.console, kit.name
      refute_nil rom.built, kit.name
      assert_equal :program, rom.source_program.kind, kit.name
      assert rom.var_addresses.key?(:score), kit.name
    end
  end

  # A console says whether it has an adapter for more controllers, and a reader opened for one with
  # `multitap: true` is refused in plain words, never opened without it.
  def test_a_console_without_a_multitap_refuses_to_open_a_reader_with_one
    Console.kits.each do |kit|
      assert_equal !kit.multitap_name.nil?, kit.multitap_available?, kit.title
      next if kit.multitap_available?

      error = assert_raises(ArgumentError, kit.title) { kit.open_probe(nil, "none.bin", save_dir: nil, multitap: true) }
      assert_match(/no adapter/, error.message, kit.title)
    end
  end

  # The reader refuses sprites for a console whose kit says it cannot read them back, in words from the kit.
  def test_a_console_that_cannot_read_sprites_back_refuses_in_plain_words
    refused = Console.kits.reject(&:reads_back_sprites?)

    refute_empty refused
    refused.each do |kit|
      error = assert_raises(ArgumentError, kit.title) { kit.refuse_unreadable_sprites! }
      assert_match(/#{kit.title}/, error.message)
    end
    Console.kits.select(&:reads_back_sprites?).each { |kit| assert_nil kit.refuse_unreadable_sprites!, kit.title }
  end

  # A console setting (one only some consoles have) set for a build for a console without it is
  # refused rather than dropped: the author asked for something the cartridge would not have.
  def test_a_setting_only_the_advance_has_is_refused_on_a_color_build
    [{ stack_room: 512 }, { fast_code: false }, { fast_cartridge: false }, { code: "QZXW" }, { maker: "ZZ" },
     { profile: "measured.json" }].each do |set|
      error = assert_raises(ArgumentError) do
        VBlank.build("ADVONLY", console: :gbc, out: nil, err: nil, **set) { halt }
      end

      assert_match(/`#{set.keys.first}:`/, error.message)
      assert_match(/only the Game Boy Advance/i, error.message)
      assert_match(/`console:`/, error.message)
    end
  end

  # A game for both consoles says its Advance settings once, where it is named, and its Color
  # cartridge is built without them.
  def test_a_game_for_both_consoles_builds_its_color_cartridge_without_advance_settings
    game = VBlank.game("BOTHSET", consoles: %i[gba gbc], stack_room: 512, fast_code: false) { halt }

    assert_instance_of VBlank::Cartridge::GBCROM, game.build_rom(out: nil, err: nil, profile: false, console: :gbc)
  end

  # A game for the Color alone that says an Advance setting is refused where it is named.
  def test_a_color_game_that_says_an_advance_setting_is_refused
    error = assert_raises(ArgumentError) { VBlank.game("COLORSET", consoles: %i[gbc], stack_room: 512) { halt } }

    assert_match(/`stack_room:`/, error.message)
    assert_match(/COLORSET is for the Game Boy Color/, error.message)
    assert_match(/`consoles:`/, error.message)
  end

  def test_a_console_named_in_words_is_the_same_kit
    assert_same Console.for(:gbc), Console.for("gbc")
  end

  def test_a_console_named_in_words_is_held_by_its_symbol
    assert_equal :gbc, Console.named("gbc")
  end

  def test_a_console_nobody_has_is_refused_with_the_names_there_are
    [:n64, nil].each do |name|
      error = assert_raises(ArgumentError) { Console.for(name) }

      assert_match(/:gba, :gbc, :snes, :genesis, :ps1 and :dos/, error.message, name.inspect)
    end
  end

  # A game that names no console is told every console there is, from the kits.
  def test_the_words_for_naming_a_console_offer_every_console
    [-> { VBlank::Console.refuse_unknown_consoles!([], setting: "`consoles:`") },
     -> { VBlank.game("NONE") {} }].each do |naming_none|
      error = assert_raises(ArgumentError, &naming_none)

      VBlank::Console.kits.each do |kit|
        assert_match(/#{kit.name}/, error.message)
        assert_match(/#{kit.title}/, error.message)
      end
    end
  end

  # Where a console's own code lives: its lowering, its build and its own reader. Anywhere else, a
  # part that needs to know asks the console's kit.
  OWN = %w[lib/vblank/ir/backends/gba lib/vblank/ir/backends/gba.rb lib/vblank/ir/backends/gbc
           lib/vblank/ir/backends/gbc.rb lib/vblank/cartridge/advance_build.rb
           lib/vblank/cartridge/rom.rb lib/vblank/cartridge/gbc_rom.rb lib/vblank/ir/backends/snes
           lib/vblank/ir/backends/snes.rb lib/vblank/cartridge/snes_rom.rb
           lib/vblank/console].freeze

  # `rom.console == :gbc`, `asked != :gba`, `consoles.include?(:gba)` and the like: a console told
  # apart by its name. A lowering's run is named :gba or :gbc too, and that is not a console, so
  # a line asking about a lowering is left out.
  NAME_COMPARED = /(?:[!=]=\s*|include\?\()\s*:(#{VBlank::Console::KITS.keys.join('|')})\b/
  LOWERING_ASKED = /LOWERING|lowering/

  def test_nothing_outside_a_consoles_own_code_compares_console_names
    root = VBlank.root
    compared = Dir[root.join("lib/**/*.rb").to_s].flat_map do |path|
      relative = path.delete_prefix("#{root}/")
      next [] if OWN.any? { |own| relative == own || relative.start_with?("#{own}/") }

      File.readlines(path).each_with_index.filter_map do |line, at|
        "#{relative}:#{at + 1}" if line.match?(NAME_COMPARED) && !line.match?(LOWERING_ASKED) && !line.lstrip.start_with?("#")
      end
    end

    assert_empty compared, "these ask which console it is by its name; ask Console.for(name) instead"
  end
end
