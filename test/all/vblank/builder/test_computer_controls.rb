# frozen_string_literal: true

require "test_helper"

# A game's own keys on a computer: what `computer_keys` and `computer_gamepad` refuse. What each
# window does with the keys is tested with that window (test_native_window.rb, test_settings.rb,
# test_js_page_menu.rb), and that a cartridge is built as without them in
# test/lowering/gba/vblank/builder/test_computer_controls_cartridge.rb.
class TestComputerControls < Minitest::Test
  private def built_with(&block)
    builder = Builder.new
    builder.instance_eval(&block)
    builder
  end

  private def refusal(&block) = assert_raises(ArgumentError) { built_with(&block) }.message

  def test_keys_and_gamepad_buttons_no_button_has_are_taken
    assert built_with {
      computer_keys a: :d, left: %i[space]
      computer_gamepad a: :west
      game_loop {}
    }
  end

  # The pinball case: the right arrow cannot press A, since it presses Right, which the game's
  # menus need.
  def test_a_key_the_layout_gives_another_button_is_refused_saying_why
    said = refusal { computer_keys a: :right }

    assert_match(/already presses :right on a computer/, said)
    assert_match(/A key presses one button/, said)
  end

  def test_a_key_the_window_keeps_is_refused
    assert_match(/keeps for itself \(Pause\)/, refusal { computer_keys a: :p })
    assert_match(/keeps for itself/, refusal { computer_keys a: :tab })
  end

  def test_one_key_for_two_buttons_is_refused
    assert_match(/gives :d to :a and :b/, refusal { computer_keys a: :d, b: :d })
  end

  def test_a_button_has_room_for_two_keys
    assert_match(/room for 2 keys/, refusal { computer_keys a: %i[d g] })
    assert_match(/give them to another button/, refusal { computer_keys select: :q })
  end

  def test_an_unknown_key_or_button_is_refused
    assert_match(/names no key VBlank knows/, refusal { computer_keys a: :f13 })
    assert_match(/names no button the Game Boy Advance has/, refusal { computer_keys x: :d })
    assert_match(/names no button the Game Boy Advance has/, refusal { computer_keys zz: :d })
  end

  # X, Y and C have keys and gamepad buttons only where the console has them: W, Q and the C key,
  # and the top and left face buttons. So a Super Nintendo game cannot give W to A, nor a Genesis
  # game the left face button to Start, while an Advance game can.
  def test_the_keys_of_x_y_and_c_are_taken_only_where_the_console_has_them
    assert_match(/already presses :x on a computer/, refusal_on(:snes) { computer_keys a: :w })
    assert_match(/already uses/, refusal_on(:genesis) { computer_gamepad start: :west })
    assert_match(/one of these: :left_stick :right_stick\./, refusal_on(:genesis) { computer_gamepad start: :west })
    assert built_on(:snes) { computer_keys x: :d }
    assert built_with { computer_keys a: :w, b: :c }
    assert built_with { computer_gamepad start: :west }
  end

  private def built_on(console, &block)
    builder = Builder.new(options: VBlank::Cartridge::Options.new(console: console))
    builder.instance_eval(&block)
    builder
  end

  private def refusal_on(console, &block) = assert_raises(ArgumentError) { built_on(console, &block) }.message

  def test_a_gamepad_button_the_layout_uses_is_refused
    said = refusal { computer_gamepad a: :south }

    assert_match(/already uses/, said)
    assert_match(/:west :north :left_stick :right_stick/, said)
  end

  # A game for two or more players has keys of player 2's own (W A S D and those beside them), so
  # none of those can be one of player 1's added keys. A game for one player has no player 2, and is
  # free to take them.
  def test_a_game_for_more_players_keeps_player_twos_keys
    said = assert_raises(ArgumentError) { built_for_players(2) { computer_keys l: :w } }.message

    assert_match(/presses player 2's :up on a computer/, said)
    assert built_for_players(2) { computer_keys l: :space }
    assert built_for_players(1) { computer_keys a: :w, l: 7 }
    assert built_with { computer_keys a: :w }
  end

  # In a game for more players, player 1's keys are beside the arrows, and those are kept too.
  def test_a_game_for_more_players_keeps_player_ones_keys_by_the_arrows
    said = assert_raises(ArgumentError) { built_for_players(2) { computer_keys l: :period } }.message

    assert_match(/already presses :a on a computer/, said)
    assert built_for_players(2) { computer_keys l: :q }, "q is nobody's where the console has no L2"
    assert built_for_players(1) { computer_keys l: :period }
  end

  # Player 2's X and Y keys (Y and T) are kept only where the console has the button.
  def test_player_twos_x_y_and_c_keys_are_kept_only_where_the_console_has_them
    snes = VBlank::Cartridge::Options.new(console: :snes, players: 2)
    said = assert_raises(ArgumentError) { Builder.new(options: snes).instance_eval { computer_keys l: :t } }.message

    assert_match(/presses player 2's :y on a computer/, said)
    assert built_for_players(2) { computer_keys l: :t, r: :y }
  end

  # The key an error suggests is one this game takes.
  def test_the_key_an_error_suggests_is_taken
    [[2, { l: :right }], [2, { l: :d }], [2, { l: :p }], [2, { l: :f13 }], [1, { l: :x }],
     [2, { l: :right, r: :space }]].each do |players, keys|
      said = assert_raises(ArgumentError) { built_for_players(players) { computer_keys(**keys) } }.message
      suggested = said[/:(\w+) is free/, 1]

      refute_nil suggested, said
      assert built_for_players(players) { computer_keys(**keys, l: suggested.to_sym) }, "#{suggested}, for #{keys}"
    end
  end

  # A button that has its two keys already has no room for a key that is free.
  def test_a_button_with_two_keys_is_not_told_of_a_free_one
    %i[d right p].each do |key|
      said = assert_raises(ArgumentError) { built_for_players(2) { computer_keys a: key } }.message

      assert_match(/:a has 2 keys already/, said)
      refute_match(/is free/, said)
    end
  end

  private def built_for_players(most, &block)
    builder = Builder.new(options: VBlank::Cartridge::Options.new(players: most))
    builder.instance_eval(&block)
    builder
  end

  def test_keys_are_named_in_one_line
    said = refusal do
      computer_keys a: :d
      computer_keys b: :q
    end

    assert_match(/already names its `computer_keys`/, said)
  end
end
