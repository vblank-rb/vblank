# frozen_string_literal: true

require "test_helper"

# `plain_ruby:` once chose between the old source rewrite and the compiler. The rewrite is gone, so
# a game that still names the setting is told it was removed, whatever it names.
class TestPlainRubySettingRemoved < Minitest::Test
  def test_game_refuses_the_setting_naming_its_removal
    %i[compiled rewritten].each do |front_end|
      error = assert_raises(ArgumentError) do
        VBlank.game("REMOVED", consoles: %i[gba], plain_ruby: front_end) { game_loop { screen :bitmap } }
      end

      assert_match(/plain_ruby:.*removed/, error.message)
      assert_match(/take plain_ruby: out/i, error.message)
    end
  end

  def test_build_refuses_the_setting_naming_its_removal
    error = assert_raises(ArgumentError) do
      VBlank.build("REMOVED", console: :gba, plain_ruby: :compiled) { game_loop { screen :bitmap } }
    end

    assert_match(/plain_ruby:.*removed/, error.message)
  end

  def test_require_game_file_refuses_the_setting_naming_its_removal
    error = assert_raises(ArgumentError) do
      VBlank.require_game_file("no_such_part", plain_ruby: :compiled)
    end

    assert_match(/plain_ruby:.*removed/, error.message)
  end
end
