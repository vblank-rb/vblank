# frozen_string_literal: true

require "test_helper"
require "stringio"

# A game's sound settings are written where the game is named,
# `sound: { main_volume:, mix_rate: }`, on every way in that takes VBlank.game's options. A game has
# no line that switches its sound on: one that still writes `enable_sound` is told what to write
# instead. What each console then plays is held by test/main_volume_tests.rb and each lowering's
# recording tests.
class TestSoundSettings < Minitest::Test
  SETTINGS = Ractor.make_shareable({ main_volume: 0.5, mix_rate: 13_379 })

  # main_volume 0.5 is kept as this many 127ths.
  HALF = 64

  CONSOLES = %i[gba gbc snes genesis ps1 dos].freeze

  private def game(sound: SETTINGS, consoles: %i[gba], **options)
    VBlank.game("SOUNDSET", consoles: consoles, sound: sound, **options) do
      screen :bitmap
      setting :room, 1
      game_loop { beep 440 if pressed(:a) }
    end
  end

  private def settings_of(program) = [program.main_volume, program.mix_rate]

  private def refusal(&block) = assert_raises(ArgumentError, &block).message

  def test_the_game_line_sets_both
    assert_equal [HALF, 13_379], settings_of(game.program)
  end

  def test_a_game_given_none_sets_none
    assert_equal [nil, nil], settings_of(game(sound: {}).program)
  end

  def test_vblank_build_takes_it
    built = nil
    VBlank.build("SOUNDSET", console: :gba, sound: SETTINGS, out: nil, err: nil,
                             on_read: ->(read) { built = read.program }) do
      screen :bitmap
      game_loop { beep 440 if pressed(:a) }
    end

    assert_equal [HALF, 13_379], settings_of(built)
  end

  def test_a_slice_keeps_it
    handle = game(features: { horn: [] }, slices: { quiet_room: { features: [] } })

    assert_equal [HALF, 13_379], settings_of(handle.slice(:quiet_room).program)
    assert_equal [HALF, 13_379], settings_of(handle.with_features(:horn).program)
    assert_equal [HALF, 13_379], settings_of(handle.with_settings(room: 2).program)
  end

  def test_a_variant_keeps_it
    handle = game(consoles: %i[gba snes], variants: { snes: :superfx })

    assert_equal [HALF, 13_379], settings_of(handle.program(console: :snes))
  end

  # A silent build answers every sound line with nothing, and its settings too.
  def test_a_silent_build_sets_none
    assert_equal [nil, nil], settings_of(game.slice(:silent).program)
  end

  def test_a_setting_changes_no_byte_of_a_game_that_plays_nothing
    CONSOLES.each do |console|
      sound = console == :genesis ? { mix_rate: 13_379 } : SETTINGS
      with, without = [sound, {}].map do |given|
        VBlank.build("HUSHED", console: console, sound: given, out: nil, err: nil, profile: false) do
          screen :bitmap
          game_loop {}
        end.buffer.to_s
      end

      assert without == with, "#{console}: a setting of the sound changed a game that plays none"
    end
  end

  def test_a_key_that_is_no_setting_is_refused
    said = refusal { game(sound: { volume: 3 }) }

    assert_includes said, "`sound:` does not take volume:."
    assert_includes said, "`sound: { main_volume: 0.5 }`"
  end

  # A setting can be given by console, as `players:` is; a console not named plays as if the game
  # named none.
  private def settings_on(handle, *consoles) = consoles.map { |console| settings_of(handle.program(console: console)) }

  private def built(handle, console)
    printed = StringIO.new
    handle.build_rom(console: console, out: StringIO.new, err: printed, profile: false)
    printed.string
  end

  def test_a_main_volume_by_console
    handle = game(sound: { main_volume: { gba: 0.5, snes: 0.75 } }, consoles: %i[gba snes genesis])

    assert_equal [[HALF, nil], [95, nil], [nil, nil]], settings_on(handle, :gba, :snes, :genesis)
  end

  def test_a_mix_rate_by_console
    handle = game(sound: { mix_rate: { gba: 13_379, snes: 16_000 } }, consoles: %i[gba snes genesis])

    assert_equal [[nil, 13_379], [nil, 16_000], [nil, nil]], settings_on(handle, :gba, :snes, :genesis)
  end

  def test_else_names_the_other_consoles_and_computer_a_build_for_a_computer
    sound = { main_volume: { gba: 10, computer: 20, else: 30 } }
    of = lambda do |console, for_computer|
      program = nil
      VBlank.build("SOUNDSET", console: console, sound: sound, for_computer: for_computer, cartridge: false,
                               out: nil, err: nil, on_read: ->(read) { program = read.program }) do
        screen :bitmap
        game_loop {}
      end
      program.main_volume
    end

    assert_equal [10, 30, 20], [of.call(:gba, false), of.call(:gbc, false), of.call(:gba, true)]
  end

  def test_a_game_with_a_volume_for_the_advance_alone_builds_for_the_genesis_too
    handle = game(sound: { main_volume: { gba: 0.5 } }, consoles: %i[gba genesis])

    %i[gba genesis].each { |console| refute_includes built(handle, console), "main volume" }
  end

  def test_one_number_for_a_console_without_a_main_volume_says_to_name_the_consoles
    handle = game(sound: { main_volume: 0.5 }, consoles: %i[gba genesis])
    printed = StringIO.new
    error = assert_raises(VBlank::BuildError) do
      handle.build_rom(console: :genesis, out: StringIO.new, err: printed, profile: false)
    end

    assert_includes "#{printed.string} #{error.message}", "`sound: { main_volume: { gba: 0.5 } }`"
  end

  def test_a_name_that_is_no_console_is_refused
    %i[main_volume mix_rate].each do |setting|
      said = refusal { game(sound: { setting => { amiga: 1 } }) }

      assert_includes said, "names :amiga, which is not a console."
      assert_includes said, "`computer:` or `else:`"
    end
  end

  def test_a_console_the_game_is_not_for_is_refused
    said = refusal { game(sound: { main_volume: { snes: 0.5 } }) }

    assert_includes said, "names sound: for the Super Nintendo"
    assert_includes said, "add :snes to consoles:"
  end

  def test_a_value_by_console_that_is_no_volume_or_rate_is_refused
    [200, nil].each do |volume|
      assert_includes refusal { game(sound: { main_volume: { gba: volume } }) }, "is not a main volume."
    end
    assert_includes refusal { game(sound: { mix_rate: { gba: 999 } }) }, "is not a rate the sound can be mixed at."
  end

  def test_a_value_that_is_no_hash_is_refused
    said = refusal { game(sound: 0.5) }

    assert_includes said, "`sound: 0.5` is not a sound setting."
    assert_includes said, "main_volume: and mix_rate:"
  end

  def test_a_main_volume_that_is_no_volume_is_refused
    [128, -1, 1.5, :loud, Float::NAN, Float::INFINITY].each do |volume|
      assert_includes refusal { game(sound: { main_volume: volume }) },
                      "`sound: { main_volume: #{volume.inspect} }` is not a main volume."
    end
  end

  def test_a_mix_rate_that_is_no_rate_is_refused
    [999, 65_537, 12.5].each do |rate|
      assert_includes refusal { game(sound: { mix_rate: rate }) },
                      "`sound: { mix_rate: #{rate.inspect} }` is not a rate the sound can be mixed at."
    end
  end

  def test_enable_sound_written_says_to_remove_it
    said = refusal do
      VBlank.game("OLD", consoles: %i[gba]) { enable_sound }.program
    end

    assert said.end_with?("Remove this line. A game that plays a sound has its sound on."), said
  end

  def test_enable_sound_written_with_what_is_no_setting_offers_no_line_that_is_refused
    { "96" => -> { VBlank.game("OLD", consoles: %i[gba]) { enable_sound 96 }.program },
      "volume:" => -> { VBlank.game("OLD", consoles: %i[gba]) { enable_sound volume: 3 }.program },
      "main_volume:" => -> { VBlank.game("OLD", consoles: %i[gba]) { enable_sound main_volume: 200 }.program } }
      .each do |written, build|
        said = refusal(&build)

        assert_includes said, "Where the game is named, `sound:` takes main_volume: and mix_rate:, each a number."
        refute_includes said, "`sound: {"
        assert_includes said, "Remove this line.", written
      end
  end

  def test_enable_sound_written_with_a_number_the_game_keeps_does_not_print_it
    said = refusal do
      VBlank.game("OLD", consoles: %i[gba]) do
        loudness = 3
        game_loop do
          loudness += 1
          enable_sound main_volume: loudness, mix_rate: 13_379
        end
      end.program
    end

    refute_includes said, ":loudness"
    assert_includes said, "`sound: { mix_rate: 13379 }`"
  end

  def test_enable_sound_written_with_settings_writes_them_in_the_new_form
    said = refusal do
      VBlank.game("OLD", consoles: %i[gba]) do
        game_loop { enable_sound main_volume: 96, mix_rate: 13_379 }
      end.program
    end

    assert_includes said, "Remove this line."
    assert_includes said, "`sound: { main_volume: 96, mix_rate: 13379 }`"
  end

  def test_a_silent_build_refuses_enable_sound_too
    handle = VBlank.game("OLD", consoles: %i[gba]) { enable_sound }

    assert_includes refusal { handle.slice(:silent).program }, "Remove this line."
  end
end
