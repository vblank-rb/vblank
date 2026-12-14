# frozen_string_literal: true

require "test_helper"

# The game's settings: a Struct whose sound setting a menu row changes.
SoundSettings = Struct.new(:sound)

# A menu whose row says which sound setting is on, kept in a Struct the menu holds.
class SoundMenu
  def initialize
    @settings = SoundSettings.new(1)
  end

  def rows(menu)
    menu.item(%w[OFF ON LOUD], showing: @settings.sound) { cycle }
  end

  def cycle = @settings.sound = (@settings.sound + 1) % 3

  def sound = @settings.sound

  def sound_holder = @settings
end

# The same two parts down, so the setting is a field of a field.
class OptionsPanel
  def initialize
    @menu = SoundMenu.new
  end

  def rows(menu)
    menu.item(%w[OFF ON LOUD], showing: @menu.sound_holder.sound) { @menu.cycle }
  end
end

# `showing:` names the variable that picks a row's words, also where it is a field of a part the
# menu holds, which setup gave a number and the menu's row changes.
class TestMenuRowShowingAFieldOfAnotherPart < Minitest::Test
  def test_a_row_follows_a_field_of_a_struct_the_menu_holds
    built = VBlank.game("SOUNDROW", consoles: [game_console], plain_ruby: :compiled) do
      screen :bitmap
      menu_part = SoundMenu.new
      game_loop do
        menu(:options, at: [8, 8]) { |m| menu_part.rows(m) }
      end
    end

    run = game_player.run(built.program(console: game_console), frames: 2)

    assert_equal 1, run[:menu_part_settings_sound]
  end

  def test_a_row_follows_a_field_reached_through_two_readers
    built = VBlank.game("DEEPROW", consoles: [game_console], plain_ruby: :compiled) do
      screen :bitmap
      panel = OptionsPanel.new
      game_loop do
        menu(:options, at: [8, 8]) { |m| panel.rows(m) }
      end
    end

    run = game_player.run(built.program(console: game_console), frames: 2)

    assert_equal 1, run[:panel_menu_settings_sound]
  end
end
