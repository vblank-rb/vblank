# frozen_string_literal: true

require "test_helper"

# The list of numbers each runtime is handed for the keys and gamepad buttons a game adds
# (IR::ComputerControls.runtime_numbers), which rg_window.c, Live::Settings and rg_page.js read.
class TestIRComputerControls < Minitest::Test
  def test_the_runtimes_read_a_count_then_a_button_a_kind_and_a_number_each
    numbers = VBlank::IR::ComputerControls.runtime_numbers([%i[a key d], %i[a pad west]])

    assert_equal [2, 0, 0, 7, 0, 1, 2], numbers
  end

  # Two people at one keyboard: each has a key for every button a window has keys for, no key is
  # two things, and none is the window's own.
  def test_two_players_have_keys_for_every_button_and_no_key_twice
    controls = VBlank::IR::ComputerControls
    players = [controls::FIRST_PLAYER_KEYS, controls::SECOND_PLAYER_KEYS]
    keys = players.flat_map { |layout| layout.values.flatten }

    assert_equal [controls::BUTTONS.sort] * 2, players.map { |layout| layout.keys.sort }
    assert_equal keys.uniq, keys
    assert_empty keys & controls::WINDOW_KEYS.keys
    assert_empty keys & %i[f1 f3 f5 f8 f9 f11]
    assert(players.all? { |layout| layout.values.all? { |of_button| of_button.size <= controls::MOST_KEYS } })
  end

  # Player 1 keeps the arrows, so a game for two played by one is played as before, and player 2
  # has W A S D.
  def test_player_one_keeps_the_arrows_and_player_two_has_wasd
    controls = VBlank::IR::ComputerControls

    assert_equal [%i[up], %i[down], %i[left], %i[right]], controls::FIRST_PLAYER_KEYS.values_at(:up, :down, :left, :right)
    assert_equal [%i[w], %i[s], %i[a], %i[d]], controls::SECOND_PLAYER_KEYS.values_at(:up, :down, :left, :right)
    assert_equal [%i[enter], %i[x period], %i[z comma]], controls::FIRST_PLAYER_KEYS.values_at(:start, :a, :b)
  end

  # A computer build reads the two layouts as a count, then a player, a button and a key each; a
  # game for one player is handed none, and keeps its own layout.
  def test_the_runtimes_read_the_two_players_keys_only_in_a_game_for_several
    controls = VBlank::IR::ComputerControls
    numbers = controls.keyboard_numbers(2)
    entries = numbers.drop(1).each_slice(3).to_a

    assert_equal numbers.first, entries.size
    assert_includes entries, [1, 0, controls::KEYS.fetch(:period)]
    assert_includes entries, [2, 6, controls::KEYS.fetch(:w)]
    assert_equal [[0], [0], [0]], [nil, 0, 1].map { |most| controls.keyboard_numbers(most) }
  end

  def test_a_game_for_the_playstation_can_add_a_key_for_l2
    entries = VBlank::IR::ComputerControls.keys_entries!({ l2: :d }, console: VBlank::Console::PLAYSTATION)

    assert_equal [%i[l2 key d]], entries
  end

  # E is L2's own key on a PlayStation, and so cannot be added to another button there; on the
  # Advance, which has no L2, nobody has it.
  def test_l2s_key_is_taken_only_on_a_console_with_l2
    controls = VBlank::IR::ComputerControls
    error = assert_raises(ArgumentError) { controls.keys_entries!({ a: :e }, console: VBlank::Console::PLAYSTATION) }

    assert_match(/already presses :l2/, error.message)
    assert_equal [%i[a key e]], controls.keys_entries!({ a: :e }, console: VBlank::Console.described(:gba))
  end

  def test_a_game_that_adds_none_hands_over_a_count_of_nought
    assert_equal [0], VBlank::IR::ComputerControls.runtime_numbers(nil)
  end
end
