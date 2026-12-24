# frozen_string_literal: true

require "stringio"

# What `rom.profile(keys:)` answers for a button its console cannot hold: the same plain words on
# every console. Included by the profile test of each; the including class names its console in
# `held_keys_console`, and in `lacked_button` a button some other console has and this one does not.
module HeldKeysProfileTests
  def test_a_held_name_that_is_no_button_is_refused_in_plain_words
    assert_held_keys_refused(%i[a zz], /controller has no zz button\. To fix this/)
  end

  def test_a_held_button_the_pad_lacks_is_refused_in_plain_words
    assert_held_keys_refused([lacked_button], /controller has no #{lacked_button} button\. To fix this/)
  end

  def test_a_held_button_of_a_player_past_the_controllers_is_refused_in_plain_words
    assert_held_keys_refused(%i[p8_a], /player 8.*To fix this/)
  end

  private def assert_held_keys_refused(keys, words)
    error = assert_raises(ArgumentError) { held_keys_rom.profile(out: StringIO.new, frames: 3, keys: keys) }

    assert_match(words, error.message)
  end

  private def held_keys_rom
    game = VBlank.game("HELDKEYS", consoles: [held_keys_console]) do
      passes = 0
      game_loop { passes += 1 }
    end
    game.build_rom(console: held_keys_console, out: StringIO.new, err: StringIO.new, profile: false)
  end
end
