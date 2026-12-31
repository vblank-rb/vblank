# frozen_string_literal: true

require "test_helper"
require "web_page"
require "json"

# More than one player on a web page: the keyboard is player 1 (the arrows and the keys beside them)
# and player 2 (W A S D and the keys beside those), and each controller is the player it took when
# it was connected, the lowest no controller has. The desktop window and vblank run keep the same
# rule (test_native_seats.rb, test_seats.rb). Each picture is held to the interpreter's with the
# same players' buttons held.
class TestJSPagePlayers < Minitest::Test
  include WebPage

  # A row of squares for each of four players, one for each button held, so one picture says who
  # holds what.
  private def players_game
    buttons = advance_buttons
    VBlank.game "PLAYERS", consoles: %i[gba], players: { computer: 1..4, else: 1 } do
      screen :bitmap
      game_loop do
        clear_screen :black
        (1..4).each do |player|
          buttons.each_with_index do |button, i|
            fill_rect i * 10, player * 10, 8, 8, :white if held(button, player: player)
          end
        end
      end
    end
  end

  # The picture the page shows after +steps+ and two frames, against the interpreter's with
  # +held+ (names such as :p2_right) held from the second frame.
  private def assert_page_holds(steps, held, moment, game: players_game)
    picture = pictures_in(played_page([*steps, "play 2", "picture"], game)).first
    interpreter = Reference.new.input_each_frame { |frame| frame >= 2 ? held : [] }
                           .run(game.checked_program(err: nil, console: :gba), frames: 2)

    assert_same_picture interpreter.screen.shown, picture, moment
  end

  # The key words under the game name player 2's only for a game more than one person plays.
  def test_the_page_names_player_twos_keys_for_a_game_of_more_players
    assert_match(%r{Player 2: <kbd>W</kbd>}, built_page(players_game))
    refute_match(%r{Player 2: <kbd>}, built_page)
  end

  # Each of player 2's keys (IR::ComputerControls::SECOND_PLAYER_KEYS, by the browser's name for
  # it) holds its button, and the arrows stay player 1's. The keys of X, Y and C press nothing for
  # the Advance, which has none of them.
  def test_player_two_plays_with_w_a_s_d_and_the_keys_beside_them
    keys = VBlank::IR::ComputerControls::SECOND_PLAYER_KEYS
    codes = keys.values.flatten.map { |name| name.is_a?(Integer) ? "Digit#{name}" : "Key#{name.upcase}" }
    held = keys.keys.select { |button| advance_buttons.include?(button) }.map { |button| :"p2_#{button}" }

    assert_page_holds([*codes.map { |code| "down #{code}" }, "down ArrowLeft"], held + %i[left],
                      "with every one of player 2's keys held, and the left arrow")
  end

  # In a game for two, player 1's other keys sit by the arrows, and A and B have a second key each.
  def test_player_ones_other_keys_are_beside_the_arrows_in_a_game_for_two
    assert_page_holds(["down Period", "down KeyK", "down Slash"], %i[a l], "with . K and / held")
  end

  # What a browser kept from a game for one player, A on L, does not take player 2's Left.
  def test_keys_kept_for_one_player_leave_a_game_for_two_as_it_starts
    Dir.mktmpdir do |dir|
      kept = File.join(dir, "kept.json")
      File.write(kept, JSON.generate("vblank-settings" => JSON.generate("keys" => { "l" => ["KeyA"] })))
      picture = pictures_in(played_page(["down KeyA", "play 2", "picture"], players_game, browser: ["local-storage:#{kept}"])).first
      interpreter = Reference.new.input_each_frame { |frame| frame >= 2 ? %i[p2_left] : [] }
                             .run(players_game.checked_program(err: nil, console: :gba), frames: 2)

      assert_same_picture interpreter.screen.shown, picture, "with A held"
    end
  end

  # On a Super Nintendo page player 2's Y is X and T is Y, as in the other two windows.
  def test_player_twos_x_and_y_keys_on_a_super_nintendo_page
    game = VBlank.game "PLAYERS", consoles: %i[snes], players: { computer: 1..2, else: 1 } do
      screen :bitmap
      game_loop do
        clear_screen :black
        %i[x y].each_with_index { |button, i| fill_rect i * 10, 10, 8, 8, :white if held(button, player: 2) }
      end
    end
    picture = pictures_in(played_page(["down KeyY", "down KeyT", "play 2", "picture"], game)).first
    interpreter = Reference.new.input_each_frame { |frame| frame >= 2 ? %i[p2_x p2_y] : [] }
                           .run(game.checked_program(err: nil, console: :snes), frames: 2)

    assert_same_picture interpreter.screen.shown, picture, "with player 2's Y and T held"
  end

  # A page of the host's own, around the game's createGame, with +more+ of its options.
  private def host_page(game = players_game, more: "")
    program = game.checked_program(err: nil, console: :gba, for_computer: true)
    factory, = VBlank::IR::Backends::JS.new.factory_and_data_file(program, title: game.title, menu: game.menu?)
    <<~HTML
      <!doctype html>
      <canvas id="one" width="240" height="160"></canvas>
      <script>
      (function () {
      "use strict";
      #{factory}
      window.games = [createGame({ canvas: document.getElementById("one") #{more} })];
      })();
      </script>
    HTML
  end

  private def assert_host_page_holds(steps, held, moment, game: players_game)
    picture = pictures_in(played_page([*steps, "play 2", "picture one"], game, html: host_page(game))).first
    interpreter = Reference.new.input_each_frame { |frame| frame >= 2 ? held : [] }
                           .run(game.checked_program(err: nil, console: :gba), frames: 2)

    assert_same_picture interpreter.screen.shown, picture, moment
  end

  # What +code+ run in the page stops with.
  private def refused(code, game = players_game, more: "")
    step = "js (() => { try { #{code}; return 'nothing'; } catch (error) { return error.message; } })()"
    played_page([step], game, html: host_page(game, more: more)).grep(/\Ajs /).first
  end

  # A host page presses and lets go of any seated player's buttons, player 1's where none is named.
  def test_a_host_page_presses_and_releases_each_players_buttons
    steps = ['js games[0].press("right", 2)', 'js games[0].press("up", 2)', 'js games[0].press("a", 4)',
             'js games[0].press("left")', "play 1", 'js games[0].release("right", 2)']

    assert_host_page_holds(steps, %i[p2_up p4_a left], "with player 2's Right let go")
  end

  def test_a_press_let_go_before_the_next_frame_counts_for_that_player
    tapped = lambda do |steps|
      pictures_in(played_page(["play 1", *steps, "play 2", "picture one"], players_game, html: host_page)).first
    end
    by_the_page = tapped.call(['js games[0].press("up", 2)', 'js games[0].release("up", 2)'])

    refute_equal tapped.call([]), by_the_page, "a tap of player 2's Up shows"
    assert_same_picture tapped.call(["down KeyW", "up KeyW"]), by_the_page, "after a tap of player 2's Up"
  end

  def test_a_player_the_game_does_not_seat_is_refused
    assert_match(/There is no player 5\. This game seats 4 players/, refused('games[0].press("a", 5)'))
    assert_match(/There is no player 2\. This game seats 1 player/, refused('games[0].release("a", 2)', buttons_game))
    assert_match(/There is no player 0/, refused('games[0].setKeyMap({}, 0)'))
    assert_match(/no button called jump/, refused('games[0].setKeyMap({ KeyQ: "jump" }, 2)'))
  end

  # A key map a host sets for a player takes the place of that player's keys, and null gives the
  # page's own back.
  def test_a_host_page_sets_each_players_keys_as_the_game_plays
    map = 'js games[0].setKeyMap({ KeyQ: "up" }, 2)'
    assert_host_page_holds([map, "down KeyQ", "down KeyD", "down ArrowLeft"], %i[p2_up left], "with player 2's keys set to Q alone")
    assert_host_page_holds([map, "js games[0].setKeyMap(null, 2)", "down KeyQ", "down KeyD"], %i[p2_right],
                           "with player 2's keys given back")
  end

  # A key held while its player's keys change presses what it did until it comes up, and then
  # nothing.
  def test_a_key_held_while_the_keys_change_is_let_go_as_it_comes_up
    steps = ["down KeyW", "play 1", 'js games[0].setKeyMap({ KeyQ: "up" }, 2)', "up KeyW"]

    assert_host_page_holds(steps, [], "with W let go after the keys changed")
  end

  # A browser says a held key again and again. Each of those is the same press, so the key keeps
  # its button until it comes up.
  def test_a_held_key_that_repeats_keeps_its_button_while_the_keys_change
    steps = ["down KeyW", "play 1", "js games[0].setKeyMap({}, 2)", 'js games[0].setKeyMap({ KeyW: "a" }, 1)', "repeat KeyW"]

    assert_host_page_holds(steps, %i[p2_up], "with W held and said again after its player changed")
    assert_host_page_holds([*steps, "up KeyW"], [], "with W let go")
  end

  def test_a_key_the_other_player_has_is_refused_by_name
    assert_match(/KeyX is a key of player 1 \(a\) already/, refused('games[0].setKeyMap({ KeyX: "up" }, 2)'))
    assert_match(/KeyW is a key of player 2 \(up\) already/, refused('games[0].setKeyMap({ KeyW: "a" }, 1)'))
    taken = "js (() => { try { games[0].setKeyMap({ KeyX: 'up' }, 2); } catch (error) {} })()"
    assert_host_page_holds([taken, "down KeyX"], %i[a], "with X held after it was refused to player 2")
  end

  # What the shell does with the maps a host set before its game played. Player 1's map takes
  # player 2's W, then player 2's map is one the game cannot take: with its own W gone, player 2
  # could not have its keys back, so every player plays on the game's keys.
  def test_a_map_the_game_cannot_take_leaves_no_player_without_keys
    shell = File.read(VBlank.root.join("lib/vblank/ir/backends/js/runtime/rg_shell.js"))
    set = "js (0, eval)(#{JSON.generate(shell)}); " \
          "rg_shell_set_key_maps(games[0], new Map([[1, { KeyW: 'a' }], [2, { KeyQ: 'jump' }]]))"

    assert_host_page_holds([set, "down KeyW"], %i[p2_up], "with W held, player 2's own Up")
    assert_host_page_holds([set, "down KeyX"], %i[a], "with X held, player 1's own A")
  end

  def test_a_page_with_the_menu_keeps_the_keys_in_the_menu
    assert_match(/menu/, refused('games[0].setKeyMap({ KeyQ: "up" }, 2)', more: ", menu: true"))
  end

  # A PlayStation game's L2 and R2 on a page: E and R, and a controller's triggers (buttons 6 and
  # 7), whose pull reaches `pulled`. A bar as long as each pull draws it, held to the interpreter's
  # with the same pulls.
  private def triggers_game
    VBlank.game "TRIGGERS", consoles: %i[ps1] do
      screen :bitmap
      game_loop do
        clear_screen :black
        fill_rect 0, 10, pulled(:l2), 4, :white
        fill_rect 0, 20, pulled(:r2), 4, :white
        fill_rect 0, 30, 8, 8, :white if held(:l2)
      end
    end
  end

  private def assert_triggers_page(steps, held, moment)
    picture = pictures_in(played_page([*steps, "play 2", "picture"], triggers_game)).first
    program = triggers_game.checked_program(err: nil, console: :ps1, for_computer: true)
    interpreter = Reference.new.input_each_frame { |frame| frame >= 2 ? held : [] }.run(program, frames: 2)

    assert_same_picture interpreter.screen.shown, picture, moment
  end

  def test_e_and_r_pull_l2_and_r2_all_the_way_on_a_playstation_page
    assert_triggers_page(["down KeyE", "down KeyR"], %i[l2 r2], "with E and R held")
  end

  def test_a_controllers_triggers_part_pulled_reach_the_game
    assert_triggers_page(["pad 0 connect", "pad 0 pull 6 0.4", "pad 0 pull 7 0.05"], [{ l2: 40, r2: 5 }],
                         "with the left trigger pulled 40 in 100 and the right 5")
  end

  # A key and a controller, or two controllers, pulling one trigger: the furthest counts, and a key
  # counts all the way (IR::Buttons.pulls).
  def test_a_key_pulls_its_trigger_all_the_way_whatever_a_controller_says
    assert_triggers_page(["pad 0 connect", "pad 0 pull 6 0.3", "down KeyE"], [:l2, { l2: 30 }], "with E held and the trigger at 30")
  end

  def test_two_controllers_pulling_one_trigger_give_the_furthest
    assert_triggers_page(["pad 0 connect", "pad 1 connect", "pad 0 pull 7 0.6", "pad 1 pull 7 0.3"], [{ r2: 60 }, { r2: 30 }],
                         "with one controller's right trigger at 60 and the other's at 30")
  end

  # A game that names no players plays as before: every controller is player 1's, and player 2's
  # keys are nobody's.
  def test_a_game_for_one_player_has_every_controller_as_player_one
    steps = ["pad 0 connect", "pad 1 connect", "pad 1 press 15", "down KeyL"]

    assert_page_holds(steps, %i[right], "with the second controller's right held and L", game: buttons_game)
  end

  def test_controllers_are_players_in_the_order_they_are_connected
    steps = ["pad 2 connect", "pad 0 connect", "pad 1 connect", "pad 2 press 15", "pad 0 press 14", "pad 1 press 12"]

    assert_page_holds(steps, %i[right p2_left p3_up], "with three controllers connected one after another")
  end

  # Taken out, a controller's player is free, and the next one connected takes it; the others keep theirs.
  def test_a_controller_connected_again_takes_the_lowest_free_player
    steps = ["pad 0 connect", "pad 1 connect", "pad 2 connect", "pad 1 disconnect", "pad 3 connect",
             "pad 2 press 15", "pad 3 press 14"]

    assert_page_holds(steps, %i[p3_right p2_left], "with the second controller taken out and a fourth connected")
  end
end
