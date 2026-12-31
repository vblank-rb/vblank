# frozen_string_literal: true

require "test_helper"
require "vblank/live"

# What the window keeps for a player, and the settings file it is kept in (Live::Settings): the
# desktop build's rules (runtime/rg_window.c, tested by test_native_window.rb), so the one file
# works for both. Keys are named here as SDL names them, by a small table standing in for SDL.
class TestSettings < Minitest::Test
  Settings = VBlank::Live::Settings

  # SDL's names for the keys these tests use, by scancode.
  NAMES = { 4 => "A", 6 => "C", 11 => "H", 12 => "I", 55 => ".", 16 => "M", 17 => "N", 19 => "P", 20 => "Q", 22 => "S", 26 => "W", 27 => "X", 29 => "Z", 40 => "Return",
            41 => "Escape", 42 => "Backspace", 43 => "Tab", 44 => "Space", 54 => ",", 58 => "F1", 60 => "F3",
            65 => "F8", 68 => "F11", 79 => "Right", 80 => "Left", 81 => "Down", 82 => "Up", 229 => "Right Shift" }.freeze

  # Names keys as NAMES does, and finds a key by its name in any case.
  class Names
    def name(key) = NAMES[key]
    def key(name) = NAMES.find { |_, named| named.casecmp?(name) }&.first
  end

  def test_the_settings_start_as_the_desktop_builds
    settings = fresh

    assert_equal VBlank::Live::WindowMenu::STARTING, settings.window
    assert_equal [27], settings.keys_of(:a)
    assert_equal [42, 229], settings.keys_of(:select)
    assert_equal :east, settings.pad_of(:a)
    assert_equal 19, settings.hotkey_of(:pause)
  end

  # --- the game's own keys and gamepad buttons (computer_keys, computer_gamepad) ---

  # D (7) and the west button for A, as a game built with `computer_keys a: :d` and
  # `computer_gamepad a: :west` hands them over.
  D_AND_WEST_ADDED_TO_A = VBlank::IR::ComputerControls.runtime_numbers([%i[a key d], %i[a pad west]]).freeze

  def test_a_game_adds_its_keys_and_gamepad_buttons_and_takes_none_away
    settings = with_game_controls

    assert_equal [27, 7], settings.keys_of(:a)
    assert_equal [79], settings.keys_of(:right)
    assert_equal %i[east west], settings.pads_of(:a)
    assert_equal :a, settings.pad_map[2]
    assert_equal "X, key 7 / east, west", settings.button_text(0)
  end

  def test_putting_the_keys_back_puts_the_games_back
    settings = with_game_controls
    settings.bind_key(:a, 1, nil)
    settings.bind_pad(:a, :north)
    settings.reset_keys

    assert_equal [27, 7], settings.keys_of(:a)
    assert_equal %i[east west], settings.pads_of(:a)
  end

  def test_the_games_keys_are_not_written_and_come_back_when_a_file_is_read
    settings = with_game_controls
    text = settings.text

    assert_includes text, "key.a = X\nkey.b"
    assert_includes text, "pad.a = east\npad.b"
    assert_empty settings.read("key.a = X\npad.a = east\n")
    assert_equal [[27, 7], %i[east west]], [settings.keys_of(:a), settings.pads_of(:a)]
  end

  def test_a_key_a_file_gives_to_another_button_stays_there
    settings = with_game_controls
    settings.read("key.a = X\nkey.r = Q\nkey.r = key 7\n")

    assert_equal [[27], [20, 7]], [settings.keys_of(:a), settings.keys_of(:r)]
  end

  def test_a_key_a_file_gives_to_another_button_is_no_clash_with_the_games
    settings = with_game_controls

    assert_empty settings.read("key.b = Z\nkey.b = key 7\n")
    assert_equal [[27], [29, 7]], [settings.keys_of(:a), settings.keys_of(:b)]
  end

  def test_a_game_that_adds_nothing_starts_as_vblanks_layout
    assert_equal fresh.text, Settings.new(key_names: Names.new, game_controls: [0]).text
  end

  def test_the_settings_are_written_as_lines_a_player_can_read
    settings = fresh
    settings.window = settings.window.with(scale: 4, volume: 60)
    text = settings.text

    assert_includes text, "scale = 4\n"
    assert_includes text, "volume = 60\n"
    assert_includes text, "key.select = Backspace\nkey.select = Right Shift\n"
    assert_includes text, "pad.a = east\n"
    assert_includes text, "hotkey.pause = P\n"
    assert_includes text, "frame_rate = on\n"
  end

  def test_what_is_written_is_read_back_the_same
    settings = fresh
    settings.window = settings.window.with(scale: 6, volume: 30, muted: true)
    settings.read("key.a = Q\npad.a = west\nhotkey.pause = Space\n")
    written = settings.text
    again = fresh

    assert_empty again.read(written)
    assert_equal written, again.text
  end

  def test_a_line_names_one_setting_and_leaves_the_others_as_they_were
    settings = fresh
    settings.window = settings.window.with(volume: 40)

    assert_empty settings.read("scale = 5\n")
    assert_equal [40, 5], [settings.window.volume, settings.window.scale]
  end

  def test_notes_and_blank_lines_and_any_spacing_and_case_are_fine
    settings = fresh

    assert_empty settings.read("# a note\n\n   SCALE   =   2   \nFullscreen = YES\nmute = 1\n")
    assert_equal [2, true, true], [settings.window.scale, settings.window.fullscreen, settings.window.muted]
  end

  def test_a_key_line_names_the_key_as_sdl_does_in_any_case_and_none_for_no_key
    settings = fresh

    assert_empty settings.read("key.a = q\nkey.b = none\n")
    assert_equal [[20], []], [settings.keys_of(:a), settings.keys_of(:b)]
  end

  def test_a_buttons_first_line_replaces_its_keys_and_each_after_it_adds_one
    settings = fresh
    settings.read("key.select = Q\nkey.select = Space\n")

    assert_equal [20, 44], settings.keys_of(:select)
  end

  def test_a_third_key_for_a_button_is_left_out_and_said
    settings = fresh
    problems = settings.read("key.a = Q\nkey.a = Space\nkey.a = Tab\n")

    assert_equal 1, problems.size
    assert_match(/\ALine 3: A has room for 2 keys/, problems.first)
    assert_equal [20, 44], settings.keys_of(:a)
  end

  def test_a_line_that_cannot_be_used_is_said_in_plain_words_and_the_rest_are_used
    settings = fresh
    problems = settings.read("scale = 99\nvolume = loud\nfullscreen = maybe\nkey.zz = Q\nkey.a = Nonesuch\npad.a = nowhere\n" \
                             "hotkey.nothing = Q\nbogus = 1\nno equals sign\nscale = 2\n")

    assert_equal 9, problems.size
    [/\ALine 1: scale is a whole number from 1 to 10/, /\ALine 2: volume is a whole number from 0 to 100/,
     /\ALine 3: fullscreen is on or off/, /\ALine 4: there is no button called "zz"/, /\ALine 5: "Nonesuch" is not a key's name/,
     /\ALine 6: "nowhere" is not a gamepad button/, /\ALine 7: there is no hotkey called "nothing"/,
     /\ALine 8: there is no setting called "bogus"/, /\ALine 9: "no equals sign" is not `name = value`/].each_with_index do |phrase, i|
      assert_match phrase, problems[i]
    end
    assert_equal [2, [27], :east], [settings.window.scale, settings.keys_of(:a), settings.pad_of(:a)]
  end

  def test_a_key_used_twice_stays_with_the_earlier_and_the_later_loses_it_and_it_is_said
    settings = fresh
    problems = settings.read("hotkey.pause = Z\n")

    assert_equal 1, problems.size
    assert_match(/\AZ is used for both B and Pause/, problems.first)
    assert_nil settings.hotkey_of(:pause)
    assert_equal [29], settings.keys_of(:b)
  end

  def test_two_buttons_that_swap_keys_in_one_file_are_not_a_clash
    settings = fresh

    assert_empty settings.read("key.a = Z\nkey.b = X\n")
    assert_equal [[29], [27]], [settings.keys_of(:a), settings.keys_of(:b)]
  end

  def test_escape_in_a_file_is_refused_since_it_gives_up_choosing_a_key
    settings = fresh
    problems = settings.read("key.a = Escape\n")

    assert_match(/\AEscape gives up choosing a key, so A cannot use it/, problems.first)
    assert_empty settings.keys_of(:a)
  end

  # Bytes that are no letters at all are a line it cannot use, and the rest are used: a file never
  # stops the window opening.
  def test_a_file_that_is_not_text_is_said_and_the_rest_used
    settings = fresh
    problems = settings.read("\xFF\xFE = 1\nscale = 2\n") # as a file read as UTF-8 holds them

    assert_equal 1, problems.size
    assert_equal 2, settings.window.scale
  end

  # A whole number is digits, as the desktop build reads one: 1_0 is not ten.
  def test_a_number_is_digits_only
    settings = fresh

    assert_match(/scale is a whole number/, settings.read("scale = 1_0\n").first)
    assert_equal 3, settings.window.scale
  end

  def test_a_line_too_long_to_be_a_setting_is_said_and_skipped
    settings = fresh
    problems = settings.read("#{'x' * 300}\nscale = 2\n")

    assert_match(/\ALine 1: that line is too long/, problems.first)
    assert_equal 2, settings.window.scale
  end

  # A game's own file is read over the one every game shares, and keeps only what it says itself
  # and what was changed while it played.
  def test_a_games_file_keeps_only_its_own_settings_and_what_changed
    settings = fresh
    settings.read("scale = 4\nfast_forward_speed = 6\nvolume = 70\n")
    settings.mark_inherited
    settings.read("scale = 5\n")
    settings.window = settings.window.with(muted: true)
    text = settings.text(own_only: true)

    assert_includes text, "scale = 5\n"
    assert_includes text, "mute = on\n"
    refute_match(/^volume|^fast_forward_speed|^key\.|^pad\.|^hotkey\./, text)
  end

  def test_a_key_a_games_file_takes_from_a_shared_hotkey_is_written_as_taken
    settings = fresh
    settings.read("hotkey.pause = Q\n")
    settings.mark_inherited

    assert_equal 1, settings.read("key.a = Q\n").size
    assert_includes settings.text(own_only: true), "hotkey.pause = none\n"
  end

  # The window writes only when something changed, and a change to the same value is none.
  def test_only_a_change_needs_writing
    settings = fresh
    refute settings.unwritten?

    settings.window = settings.window
    refute settings.unwritten?

    settings.window = settings.window.with(volume: 50)
    assert settings.unwritten?
    settings.mark_written
    refute settings.unwritten?
  end

  # What a key does, as the window asks it: a console button, or one of the window's own.
  def test_a_keys_button_or_hotkey_is_found_from_the_key
    settings = fresh

    assert_equal :a, settings.button_of_key(27)
    assert_equal :pause, settings.hotkey_of_key(19)
    assert_nil settings.button_of_key(19)
  end

  # --- the buttons only some consoles have: X, Y and C ---

  # A console's buttons each start on a gamepad button of their own, so one press is one button.
  def test_no_console_starts_two_buttons_on_one_gamepad_button
    VBlank::Console::KITS.each_key do |console|
      pads = for_console(console).pad_map
      buttons = VBlank::Console.described(console).buttons

      assert_equal buttons.sort, pads.values.sort, "#{console}: a button lost its gamepad button to another"
    end
  end

  # A Genesis pad's C is the C key, beside Z and X, and the left face button; a Super Nintendo's X
  # and Y are W and Q, above the shoulders, and the top and left face buttons, where its own
  # controller has them.
  def test_a_genesis_window_presses_c_with_the_c_key_and_the_left_face_button
    settings = for_console(:genesis)

    assert_equal [:c], settings.buttons_held { |key| key == 6 }
    assert_equal :c, settings.pad_map[2]
    assert_equal :c, settings.button_of_key(6)
  end

  # The Genesis has a Y beside its C, so its Y starts on the right shoulder and is kept on a line
  # of its own.
  def test_a_genesis_windows_y_starts_on_the_right_shoulder_under_a_line_of_its_own
    settings = for_console(:genesis)

    assert_equal :y, settings.pad_map[10]
    assert_includes settings.text, "pad.genesis_y = right_shoulder\n"
    refute_match(/^pad\.y = /, settings.text)
  end

  # An old file, or one another console's window wrote, holds "pad.y = west". The Genesis window
  # does not read it, and writes it back.
  def test_neither_consoles_y_line_undoes_the_others
    genesis = for_console(:genesis)
    genesis.read("pad.y = west\npad.c = west\n")

    assert_equal %i[y c], [genesis.pad_map[10], genesis.pad_map[2]]
    assert_includes genesis.text, "pad.y = west\n"

    snes = for_console(:snes)
    snes.read(genesis.text.sub("pad.genesis_y = right_shoulder", "pad.genesis_y = north"))

    assert_equal %i[y r], [snes.pad_map[2], snes.pad_map[10]]
    assert_includes snes.text, "pad.genesis_y = north\n"
    assert_includes snes.text, "pad.y = west\n"
  end

  def test_a_super_nintendo_window_presses_x_with_w_and_y_with_q
    settings = for_console(:snes)

    assert_equal %i[x y], settings.buttons_held { |key| [26, 20].include?(key) }
    assert_equal [:x, :y], [settings.pad_map[3], settings.pad_map[2]]
  end

  # L2 and R2 are E and R, and the triggers, which the windows number after SDL's fifteen buttons.
  def test_a_playstation_window_presses_l2_with_e_and_r2_with_r
    settings = for_console(:ps1)

    assert_equal %i[l2 r2], settings.buttons_held { |key| [8, 21].include?(key) }
    assert_equal %i[l2 r2], [settings.pad_map[15], settings.pad_map[16]]
    assert_includes settings.text, "key.l2 = key 8\nkey.r2 = key 21\n"
    assert_includes settings.text, "pad.l2 = left_trigger\npad.r2 = right_trigger\n"
  end

  def test_a_playstation_window_reads_l2s_key_from_the_settings_file
    settings = for_console(:ps1)
    settings.read("key.l2 = key 7\n")

    assert_equal 7, settings.keys_of(:l2).first
  end

  # The Advance has no X, Y or C, so their keys press nothing there and are free for its buttons.
  def test_an_advance_window_has_no_x_y_or_c_and_their_keys_are_free
    settings = fresh

    assert_empty settings.buttons_held { |key| [6, 20, 26].include?(key) }
    assert_nil settings.pad_map[3]
    assert_nil settings.bind_key(:a, 1, 20)
    assert_equal [27, 20], settings.keys_of(:a)
  end

  # Every window writes every button, so the file every game shares keeps a Genesis game's C when
  # an Advance game writes it.
  def test_every_window_writes_x_y_and_c_to_the_settings_file
    text = fresh.text

    assert_includes text, "key.x = W\nkey.y = Q\nkey.c = C\n"
    assert_includes text, "pad.x = north\npad.y = west\npad.c = west\n"
  end

  # A key a Genesis player chose for C, read in a Super Nintendo window that gives it to Y, is a
  # clash there, said in plain words; in the Advance's window, which has neither, it is none.
  def test_a_key_two_buttons_have_is_a_clash_only_where_the_console_has_both
    file = "key.y = C\n"

    assert_match(/\AC is used for both Y and C/, Settings.new(key_names: Names.new, buttons: %i[a b y c]).read(file).first)
    assert_empty fresh.read(file)
  end

  # --- the Record hotkey, only in a window that records ---

  def test_a_window_that_does_not_record_has_no_record_hotkey
    settings = fresh

    assert_nil settings.hotkey_of_key(65)
    refute_match(/record/, settings.text)
    assert_nil settings.bind_key(:a, 1, 65), "F8 is free to be a button"
  end

  def test_a_window_that_records_keeps_f8_for_it
    settings = Settings.new(key_names: Names.new, records: true)

    assert_equal :record, settings.hotkey_of_key(65)
    assert_match(/hotkey for "Record"/, settings.bind_key(:a, 1, 65))
    refute_match(/record/, settings.text, "the file the desktop build reads too gets no line until it changes")
  end

  def test_a_changed_record_key_is_written_and_read_back
    settings = Settings.new(key_names: Names.new, records: true)
    settings.bind_hotkey(:record, 20)
    assert_includes settings.text, "hotkey.record = Q\n"

    read = Settings.new(key_names: Names.new, records: true)
    assert_empty read.read(settings.text)
    assert_equal :record, read.hotkey_of_key(20)
  end

  def test_record_turned_off_stays_off_in_the_file_every_game_shares
    settings = Settings.new(key_names: Names.new, records: true)
    assert_empty settings.read("hotkey.record = none\n")

    assert_includes settings.text, "hotkey.record = none\n"
  end

  def test_a_games_own_file_keeps_record_set_back_to_f8
    settings = Settings.new(key_names: Names.new, records: true)
    settings.read("hotkey.record = Q\n")
    settings.mark_inherited
    settings.bind_hotkey(:record, 65)
    own = settings.text(own_only: true)

    again = Settings.new(key_names: Names.new, records: true)
    again.read("hotkey.record = Q\n")
    again.mark_inherited
    again.read(own)
    assert_equal :record, again.hotkey_of_key(65)
    assert_includes again.text(own_only: true), "hotkey.record = F8\n"
  end

  # A shell's window starts to record only once its game plays.
  def test_a_window_that_starts_to_record_leaves_a_button_its_key
    settings = fresh
    settings.bind_key(:a, 1, 65)
    settings.records = true

    assert_equal :a, settings.button_of_key(65)
    assert_nil settings.hotkey_of_key(65)
  end

  # --- two people at one keyboard (a game whose players: seats two or more) ---

  def test_a_game_for_two_starts_each_player_on_keys_of_their_own
    settings = for_players(2)

    assert_equal [[27, 55], [82]], [settings.keys_of(:a, 1), settings.keys_of(:up, 1)]
    assert_equal [[11], [26]], [settings.keys_of(:a, 2), settings.keys_of(:up, 2)]
    assert_equal %i[up], settings.buttons_held(2) { |code| code == 26 }
    assert_empty settings.buttons_held(1) { |code| code == 26 }
    assert_equal "H / east", settings.button_text(0, 2)
  end

  # A game for one player is as it always was, W the X button's on the consoles that have one.
  def test_a_game_for_one_keeps_todays_keys
    [fresh, for_players(1), for_players(0)].each do |settings|
      assert_equal [[27], [82], [26]], [settings.keys_of(:a), settings.keys_of(:up), settings.keys_of(:x)]
    end
  end

  def test_a_key_the_other_player_has_is_refused_naming_whose_it_is
    settings = for_players(2)
    settings.capture_for_button(6, 1) # player 1's Up
    settings.capture_key(26) # W

    assert_equal "W is already player 2's Up button. Change it there first, then it can be used here.", settings.notice
    assert settings.capturing?

    settings.capture_key(12) # I

    assert_equal [[12], [26]], [settings.keys_of(:up, 1), settings.keys_of(:up, 2)]
  end

  def test_player_twos_keys_are_kept_in_lines_of_their_own
    settings = for_players(2)
    assert_nil settings.bind_key(:up, 0, 12, player: 2)
    text = settings.text
    again = for_players(2)

    assert_includes text, "key.p2.up = I\n"
    refute_includes text, "key.p1."
    assert_empty again.read(text)
    assert_equal [[12], [82]], [again.keys_of(:up, 2), again.keys_of(:up, 1)]
  end

  # A game for one keeps the lines of two players that a file holds, and writes them back.
  def test_a_game_for_one_writes_back_the_lines_of_two_players
    settings = fresh

    assert_empty settings.read("key.p2.up = I\ngamepad.1 = 2\n")
    assert_includes settings.text, "key.p2.up = I\n"
    assert_includes settings.text, "gamepad.1 = 2\n"
    assert_equal [82], settings.keys_of(:up)
  end

  # A file written before two players had keys of their own has the one-player layout on every line:
  # it opens, and the two players' keys start as they do with no file.
  def test_an_older_file_opens_and_leaves_two_players_keys_as_they_start
    settings = for_players(2)

    assert_empty settings.read(fresh.text)
    assert_equal [[27, 55], [4]], [settings.keys_of(:a, 1), settings.keys_of(:left, 2)]
  end

  def test_a_key_chosen_elsewhere_takes_it_from_a_player_who_never_chose_it
    settings = for_players(2)

    assert_empty settings.read("hotkey.pause = W\n")
    assert_equal [26, []], [settings.hotkey_of(:pause), settings.keys_of(:up, 2)]
  end

  def test_a_key_both_players_chose_stays_with_player_one_and_is_said
    settings = for_players(2)

    problems = settings.read("key.p1.up = I\nkey.p2.up = I\n")

    assert_equal ["I is used for both player 1's Up and player 2's Up. It stays with player 1's Up and is taken off player 2's Up."], problems
    assert_equal [[12], []], [settings.keys_of(:up, 1), settings.keys_of(:up, 2)]
  end

  def test_reset_puts_every_players_keys_and_gamepads_back
    settings = for_players(2)
    settings.bind_key(:up, 0, 12, player: 2)
    settings.bind_key(:a, 0, 6, player: 1)
    settings.cycle_gamepad(1)
    settings.reset_keys

    assert_equal [[26], [27, 55], 1], [settings.keys_of(:up, 2), settings.keys_of(:a, 1), settings.player_of_gamepad(1)]
    again = for_players(2)
    again.read(settings.text)
    assert_equal [26, 1], [again.keys_of(:up, 2).first, again.player_of_gamepad(1)]
  end

  # The first gamepad is player 1 and the second player 2 until player 1 says otherwise; a third
  # plays nobody in a game for two.
  # A file a game with more players wrote can have a gamepad on a player this game does not seat.
  # The gamepad plays its own seat here, and the line stays for the game that has the player.
  def test_a_gamepad_kept_for_a_player_the_game_does_not_seat_plays_its_own_seat
    settings = for_players(2)

    assert_empty settings.read("gamepad.1 = 3\ngamepad.3 = 4\n")
    assert_equal [1, nil], [1, 3].map { |seat| settings.player_of_gamepad(seat) }
    assert_includes settings.text, "gamepad.1 = 3\n"
  end

  def test_gamepads_play_as_they_are_plugged_in_until_player_one_says_otherwise
    settings = for_players(2)
    assert_equal [1, 2, nil], [1, 2, 3].map { |seat| settings.player_of_gamepad(seat) }

    settings.cycle_gamepad(1)
    settings.cycle_gamepad(3)

    assert_equal [2, 2, 1], [1, 2, 3].map { |seat| settings.player_of_gamepad(seat) }
    assert_includes settings.text, "gamepad.1 = 2\n"
    again = for_players(2)
    assert_empty again.read(settings.text)
    assert_equal 2, again.player_of_gamepad(1)
  end

  def test_a_gamepad_line_that_cannot_be_used_is_said
    problems = for_players(2).read("gamepad.1 = twelve\n")

    assert_equal ["Line 1: gamepad.1 is a player from 1 to 16, not \"twelve\"."], problems
  end

  # computer_keys adds to player 1, and the file never holds what the game added.
  def test_a_games_keys_go_to_player_one_in_a_game_for_two
    settings = Settings.new(key_names: Names.new, players: 2,
                            game_controls: VBlank::IR::ComputerControls.runtime_numbers([%i[r key space]]))

    assert_equal [[15, 44], [5]], [settings.keys_of(:r, 1), settings.keys_of(:r, 2)]
    settings.bind_key(:r, 0, 12, player: 1)
    assert_includes settings.text, "key.p1.r = I\n"
    refute_includes settings.text, "key.p1.r = Space"
  end

  private

  def for_players(most) = Settings.new(key_names: Names.new, players: most)
  def for_console(name) = Settings.new(key_names: Names.new, buttons: VBlank::Console.described(name).buttons)

  def fresh = Settings.new(key_names: Names.new)
  def with_game_controls = Settings.new(key_names: Names.new, game_controls: D_AND_WEST_ADDED_TO_A)
end
