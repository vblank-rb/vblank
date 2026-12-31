# frozen_string_literal: true

require "test_helper"
require "json"
require "vblank/live"
require "web_page"

# The menu over a web page's game (runtime/rg_page_menu.js), held to the Ruby copy vblank run plays
# (Live::Menu and Live::Settings): the same keys go through both, and what each holds is compared
# after every key. A page lays out its own text, so what is compared is what the menu says: the
# headings, the line chosen, each line's words, and the words of a refusal.
class TestJSPageMenu < Minitest::Test
  include WebPage

  JS = VBlank::IR::Backends::JS
  Live = VBlank::Live

  # SDL's numbers for the keys these tests press, with SDL's names, which the page says the same.
  class KeyNames
    NAMES = { 27 => "X", 29 => "Z", 42 => "Backspace", 229 => "Right Shift", 40 => "Return", 79 => "Right", 80 => "Left", 81 => "Down",
              82 => "Up", 22 => "S", 4 => "A", 19 => "P", 17 => "N", 60 => "F3", 68 => "F", 16 => "M", 58 => "F1", 43 => "Tab",
              20 => "Q", 26 => "W", 7 => "D", 6 => "C", 5 => "B", 10 => "G", 11 => "H", 12 => "I", 13 => "J", 14 => "K",
              15 => "L", 18 => "O", 23 => "T", 25 => "V", 28 => "Y", 30 => "1", 31 => "2", 34 => "5", 35 => "6",
              47 => "[", 48 => "]", 54 => ",", 55 => ".", 56 => "/" }.freeze
    def name(key) = NAMES[key]
    def key(name) = NAMES.key(name)
  end

  # The places states are kept in, as the Ruby copy is told of them: all empty, as a new page's are.
  class EmptySlots
    def text_for(_slot) = "Empty"
  end

  # A key on the page, and what it is in the Ruby copy: a key for the menu, or a key being chosen.
  MOVES = { right: "ArrowRight", left: "ArrowLeft", up: "ArrowUp", down: "ArrowDown", enter: "Enter" }.freeze
  CHOSEN = { 20 => "KeyQ", 26 => "KeyW", 29 => "KeyZ", 19 => "KeyP", Live::Settings::ESCAPE => "Escape" }.freeze
  # Keys typed into the window of the game's variables, by the browser's names, and SDL's numbers for them.
  TYPED = { "KeyS" => 22, "KeyC" => 6, "KeyO" => 18, "Minus" => 45, "Digit1" => 30, "Backspace" => 42 }.freeze
  # The window of variables scrolled and shut with the menu closed, and the key that does it on the page.
  ON_VARIABLES = { scroll_up: [:up, "ArrowUp"], scroll_down: [:down, "ArrowDown"], shut: [:close, "Escape"] }.freeze

  # +before+ is script run before the game is made: what a browser kept from an earlier visit.
  private def page_with_menu(game = walking_game, more: "", before: "")
    factory, = JS.new.factory_and_data_file(computer_program(game), title: game.title, menu: game.menu?)
    <<~HTML
      <!doctype html>
      <canvas id="one" width="240" height="160"></canvas>
      <script>
      (function () {
      "use strict";
      #{before}
      #{factory}
      window.games = [createGame({ canvas: document.getElementById("one"), menu: true #{more} })];
      })();
      </script>
    HTML
  end

  # +game+ as a page builds it, with the players a computer seats.
  private def computer_program(game) = game.checked_program(err: nil, console: game.consoles.first, for_computer: true)

  private def asked_of_page = "js JSON.stringify(games[0].menu)"
  private def asked_with_variables = "js JSON.stringify([games[0].menu, games[0].readState({ lists: false }).vars])"

  # What the page's menu holds after each of +steps+, with the game's variables then as "read_vars". A
  # step "play N" plays N frames rather than pressing a key.
  private def page_says(steps, game = walking_game, before: "")
    played = steps.flat_map do |code|
      code.start_with?("play ", "pad ") ? [code, asked_with_variables] : ["down #{code}", "up #{code}", asked_with_variables]
    end
    lines = played_page([asked_with_variables, *played], html: page_with_menu(game, before: before)).grep(/\Ajs /)
    lines.map do |line|
      shown, vars = JSON.parse(line.delete_prefix("js "))
      shown.merge("read_vars" => vars)
    end
  end

  # The Ruby copy's the same, as the page says it. A page has no window size, and its controllers
  # are numbered as a browser numbers them, so those two are left out. What is over the game is
  # compared too: the words Live::Menu#drawing writes, in the order it writes them, given the
  # variables the page read and its frame time, the game held while the menu is open. A page lays
  # out its own text, so where a line breaks is left out: the words are compared one by one. While
  # the menu is open, Ruby's words go on with the menu's own, which the open heading's lines stand
  # for here.
  private def ruby_says(menu, headings, shown)
    lines = shown_lines(headings, menu.open_heading, menu.page_shown)&.reject { |line| line.setting == :scale }
    [menu.open_heading, menu.chosen_line, lines&.map { |line| [line.label, words_of(menu, line)] }, menu.controls.notice,
     words_over(menu, shown)]
  end

  private def words_over(menu, shown)
    drawn = menu.drawing(width: 720, height: 480, density: 1.0, held: menu.open?, variables: shown.fetch("read_vars").to_a,
                         frame_work: (shown.fetch("frame_work") if menu.settings.frame_time))
    words = drawn.grep(Live::WindowMenu::Words).map(&:text).join(" ").split
    menu.open? ? words.first(page_words_over(shown).size) : words
  end

  private def page_words_over(shown) = shown.fetch("over").join(" ").split

  # The lines of +heading+, or of the page +page+ one of them opened.
  private def shown_lines(headings, heading, page)
    lines = headings.find { |each| each.name == heading }&.lines
    page ? lines.find { |line| line.label == page }.opens : lines
  end

  private def words_of(menu, line)
    case line.kind
    when :page then ">"
    when :back then line.shortcut
    when :button, :hotkey, :gamepad then menu.controls.text_for(line).to_s.split(" / ").first
    end
  end

  private def page_as_ruby_says(shown, headings)
    open = shown.fetch("open")
    words = shown.fetch("lines").zip(page_kinds(shown, headings)).map { |(label, right), bound| [label, (right.split(" / ").first if bound)] } if open
    [shown.fetch("heading"), shown.fetch("chosen"), words, shown.fetch("notice"), page_words_over(shown)]
  end

  private def page_kinds(shown, headings)
    lines = shown_lines(headings, shown.fetch("heading"), shown["page"]).reject { |line| line.setting == :scale }
    lines.map { |line| %i[button hotkey gamepad page back].include?(line.kind) }
  end

  # Plays +walk+ through both and fails at the first step they differ. A step is a key for the menu,
  # :toggle, a key chosen for a button (a number), a key typed into the window of variables (its
  # browser name), a key for that window (ON_VARIABLES), "play N" for frames of the game, or
  # :console_button, a console button pressed, which answers what is shown over the picture.
  # "pad connect" plugs a gamepad in. +before+ is script run before the page's game is made, and
  # +problems+ what the page is to show it could not use of what it had stored.
  private def assert_same_menu(walk, game = walking_game, before: "", problems: nil)
    buttons = VBlank::Console.described(game.consoles.first).buttons
    headings = Live::WindowMenu.headings(buttons: buttons, players: seated(game), gamepads: walk.include?("pad connect") ? [1] : [])
    said = page_says(walk.map { |step| page_code(step) }, game, before: before)
    menu = new_ruby_menu(game, problems)
    [nil, *walk].each_with_index do |step, at|
      play_in_ruby(menu, step) if step
      assert_equal ruby_says(menu, headings, said.fetch(at)), page_as_ruby_says(said.fetch(at), headings), "after step #{at}, #{step}"
    end
    said
  end

  # The Ruby copy as a page of +game+ starts, saying +problems+ over the picture if there are any.
  private def new_ruby_menu(game, problems)
    controls = VBlank::IR::ComputerControls.runtime_numbers(computer_program(game).computer_controls)
    buttons = VBlank::Console.described(game.consoles.first).buttons
    settings = Live::Settings.new(key_names: KeyNames.new, game_controls: controls, buttons: buttons,
                                  players: seated(game))
    menu = Live::Menu.new(controls: settings, states: EmptySlots.new)
    menu.show_problems(problems, title: JS::MenuData::PROBLEMS_TITLE, intro: JS::MenuData::PROBLEMS_INTRO) if problems
    menu
  end

  private def seated(game) = computer_program(game).max_players || 1

  # +step+ played through the Ruby menu.
  private def play_in_ruby(menu, step)
    case step
    when :toggle then menu.toggle
    when Integer then menu.controls.capture_key(step)
    when :console_button then menu.answer_messages
    when :escape then menu.leave_page
    when *ON_VARIABLES.keys then menu.press_on_variables(ON_VARIABLES.fetch(step).first)
    when /\Aplay / then nil
    when "pad connect" then menu.gamepads = [1]
    when String then menu.type_key(TYPED.fetch(step))
    else menu.press(step)
    end
  end

  # What the page is handed for +step+: a key's name, or frames to play.
  private def page_code(step)
    case step
    when :toggle then "F1"
    when Integer then CHOSEN.fetch(step)
    when :console_button then "ArrowRight"
    when :escape then "Escape"
    when *ON_VARIABLES.keys then ON_VARIABLES.fetch(step).last
    when String then step
    else MOVES.fetch(step)
    end
  end

  def test_the_page_menu_walks_as_the_ruby_menu_does
    assert_same_menu([:toggle, :right, :right, :down, :down, :up, :up, :left, :left, :left, :left, :right, :toggle])
  end

  # --- Developer: the window of the game's variables, the frame time, and the stored settings' box ---

  # More variables than the window shows at once, one of them counting frames, so the window is
  # scrolled and read as the game plays.
  private def many_variables_game
    VBlank.game "MANY VARS", consoles: %i[gba] do
      screen :bitmap
      frames = 0
      %w[score lives ball_x ball_y paddle_x speed level best_score timer state hits misses].each_with_index do |name, at|
        var name.to_sym, (at * 37) - 100
      end
      game_loop do
        frames += 1
        clear_screen :black
      end
    end
  end

  # Developer is the last heading, so left from Game reaches it.
  TO_DEVELOPER = %i[toggle left down].freeze

  # The window opened from its line, read after frames, scrolled past its end and back, found by
  # typed letters (S, C, O, an underscore, a digit, Backspace), the menu opened over it, and shut by
  # Escape and by its line; then Show frame time switched on, read after a second of frames, and off.
  def test_the_variables_window_and_the_frame_time_go_as_they_do_in_ruby
    steps_shown = assert_same_menu([*TO_DEVELOPER, :enter, "play 3", *[:scroll_down] * 4, :scroll_up, "KeyS", "KeyC", "KeyO", "Backspace",
                      "Backspace", "Minus", "Digit1", "Backspace", "Backspace", "Backspace", "play 2", :toggle, :toggle,
                      :shut, *TO_DEVELOPER, :enter, *TO_DEVELOPER, :enter,
                      *TO_DEVELOPER, :down, :enter, :toggle, "play 70", *TO_DEVELOPER, :down, :enter, :toggle], many_variables_game)
    over = steps_shown.map { |shown| shown.fetch("over").join(" ") }

    assert over.any? { |words| words.include?("lives -63") }, "a variable read as the game plays"
    assert over.any? { |words| words.include?("1 to 12 of 16") }
    assert_includes over, "Game variables sc Name Value score -100 best_score 159 1 to 2 of 2", "found by the letters typed"
    assert over.any? { |words| words.match?(/\A\d+\.\d\d ms of work a frame\z/) }, "the frame time, after a second of frames"
  end

  # What the page kept that it cannot use is shown over the picture, named, until a console button
  # answers it; the rest of what it kept is used.
  def test_stored_settings_the_page_cannot_use_are_shown_until_a_button_answers
    kept = { volume: 300, muted: "yes", fast_forward_speed: 6, frame_time: 1, keys: { right: "KeyQ" }, pads: "x" }
    problems = "vblank-settings, in this site's storage:\n" \
               "volume is a whole number from 0 to 100, not 300.\n" \
               "muted is on or off, not \"yes\".\n" \
               "frame_time is on or off, not 1.\n" \
               "pads is the controller buttons of each button by name, not \"x\", so all of them stay as they were.\n" \
               "keys.right is a list of keys, not \"KeyQ\", so Right keeps the keys it had."
    before = "localStorage.setItem(\"vblank-settings\", #{JSON.generate(JSON.generate(kept))});"
    assert_same_menu(["play 2", :toggle, :toggle, :console_button, "play 1"], before: before, problems: problems)
    shown = page_says(["F1"], before: before).last
    assert_includes shown.fetch("lines"), ["Fast forward", "6x"], "what the page could use is used"
  end

  def test_choosing_keys_on_the_page_goes_as_it_does_in_ruby
    to_keys = [:toggle, :right, :right, :right]
    assert_same_menu([*to_keys, :down, :enter, 20, :down, :enter, 20, 26, :down, :enter, Live::Settings::ESCAPE, :down, :enter, 19,
                      Live::Settings::ESCAPE, :toggle])
  end

  def test_the_hotkeys_heading_goes_as_it_does_in_ruby
    assert_same_menu([:toggle, :right, :right, :right, :right, :down, :enter, 20, :enter, 29, Live::Settings::ESCAPE,
                      *[:down] * 7, :enter, :toggle])
  end

  # The key is the button at once, and is kept for the next visit.
  def test_a_key_chosen_on_the_page_plays_the_game_and_is_remembered
    choose_q_for_right = ["down F1", "up F1", *(["down ArrowRight", "up ArrowRight"] * 3), *(["down ArrowDown", "up ArrowDown"] * 5),
                          "down Enter", "up Enter", "down KeyQ", "up KeyQ", "down F1", "up F1"]
    chosen = pictures_in(played_page([*choose_q_for_right, "down KeyQ", "play 10", "picture one"], html: page_with_menu)).first
    arrows = pictures_in(played_page(["down ArrowRight", "play 10", "picture"])).first

    assert_same_picture arrows, chosen, "after ten frames holding the key chosen for Right"
    kept = played_page([*choose_q_for_right, 'js localStorage.getItem("vblank-settings")'], html: page_with_menu).grep(/\Ajs /).first
    assert_equal ["KeyQ", nil], JSON.parse(kept.delete_prefix("js ")).dig("keys", "right")
  end

  def test_a_controller_button_chosen_on_the_page_swaps_with_the_one_that_had_it
    steps = ["pad connect", "down F1", "up F1", *(["down ArrowRight", "up ArrowRight"] * 3), "down ArrowDown", "up ArrowDown",
             "down Enter", "up Enter", "pad press 1", "play 1", "pad release 1", asked_of_page]
    shown = JSON.parse(played_page(steps, html: page_with_menu).grep(/\Ajs /).last.delete_prefix("js "))

    assert_equal "X / east", shown.fetch("lines")[0].last
    assert_equal "Z / south", shown.fetch("lines")[1].last
  end

  # --- two players (a game whose players: seats two or more) ---

  # A square for each of Up, Right and Left that each of two players holds.
  private def two_player_game
    VBlank.game "TWO", consoles: %i[gba], players: { computer: 1..2, else: 1 } do
      screen :bitmap
      game_loop do
        clear_screen :black
        (1..2).each do |player|
          %i[up right left].each_with_index { |button, i| fill_rect i * 10, player * 10, 8, 8, :white if held(button, player: player) }
        end
      end
    end
  end

  # From a closed menu: Controls, its line for Player 2, and that page's Up chosen for Q.
  CHOOSE_Q_FOR_PLAYER_TWOS_UP = ["F1", *["ArrowRight"] * 3, *["ArrowDown"] * 2, "Enter", *["ArrowDown"] * 7, "Enter",
                                 "KeyQ", "F1"].freeze
  # From a closed menu: gamepad 1's line, under the two players under Controls, given the next
  # player.
  GIVE_GAMEPAD_TO_PLAYER_TWO = ["F1", *["ArrowRight"] * 3, *["ArrowDown"] * 3, "Enter", "F1"].freeze

  private def typed(codes) = codes.flat_map { |code| ["down #{code}", "up #{code}"] }

  private def assert_two_players_hold(steps, held, moment, browser: [])
    game = two_player_game
    lines = played_page([*steps, "play 3", "picture one"], game, html: page_with_menu(game), browser: browser)
    interpreter = Reference.new.input_each_frame { |frame| frame >= 1 ? held : [] }
                           .run(game.checked_program(err: nil, console: :gba), frames: 3)

    assert_same_picture interpreter.screen.shown, pictures_in(lines).first, moment
  end

  # Controls lists the two players. A player's page opens in its place and is left by its Back line,
  # by Escape, by moving to another heading, or by closing the menu.
  def test_each_players_page_opens_and_is_left_as_in_ruby
    to_player_two = [:toggle, *[:right] * 3, :down, :down, :enter]
    choose_up = [*[:down] * 7, :enter, 20, :down, :enter, 29, Live::Settings::ESCAPE]
    leave = [*[:up] * 8, :enter, :enter, :escape, :enter, :right, :left, :down, :enter, :up, :down, :enter, :enter,
             :toggle, :toggle, *[:right] * 3, :down, :toggle]

    assert_same_menu(to_player_two + choose_up + leave, two_player_game)
  end

  def test_the_gamepads_lines_go_as_they_do_in_ruby
    walk = ["pad connect", :toggle, *[:right] * 3, *[:down] * 3, :enter, :enter, :up, :enter, :down, :toggle]

    assert_same_menu(walk, two_player_game)
  end

  # A controller's B goes from a page back to the list, with its line chosen, and closes the menu
  # from there.
  def test_a_controllers_b_goes_from_a_page_back_to_the_list
    open_page = ["pad connect", *typed(["F1", *["ArrowRight"] * 3, "ArrowDown", "ArrowDown", "Enter"])]
    press_b = ["pad press 1", "play 1", "pad release 1", "play 1"]
    asked = "[games[0].menu.open, games[0].menu.chosen, games[0].menu.page]"

    assert_equal [true, "Back", "Player 2"], two_say(open_page, asked)
    assert_equal [true, "Player 2", nil], two_say([*open_page, *press_b], asked)
    assert_equal [false, nil, nil], two_say([*open_page, *press_b, *press_b], asked)
  end

  def test_the_chosen_gamepad_stays_chosen_as_controllers_come_and_go
    steps = ["pad 0 connect", "pad 1 connect", *typed(["F1", *["ArrowRight"] * 3, *["ArrowDown"] * 4])]
    asked = "[games[0].menu.heading, games[0].menu.chosen]"

    assert_equal ["Controls", "Gamepad 2"], two_say(steps, asked)
    assert_equal ["Controls", "Gamepad 2"], two_say([*steps, "pad 0 disconnect"], asked)
    assert_equal ["Controls", nil], two_say([*steps, "pad 1 disconnect"], asked)
  end

  def test_player_twos_key_chosen_on_the_page_plays_and_is_kept
    Dir.mktmpdir do |dir|
      browser = ["local-storage:#{File.join(dir, "kept.json")}"]
      assert_two_players_hold([*typed(CHOOSE_Q_FOR_PLAYER_TWOS_UP), "down KeyQ"], %i[p2_up], "with Q held", browser: browser)
      assert_two_players_hold(["down KeyQ", "down KeyW"], %i[p2_up], "on the next visit, with Q and W held", browser: browser)
    end
  end

  def test_a_gamepad_given_to_player_two_on_the_page_plays_player_two_and_is_kept
    Dir.mktmpdir do |dir|
      browser = ["local-storage:#{File.join(dir, "kept.json")}"]
      steps = ["pad connect", *typed(GIVE_GAMEPAD_TO_PLAYER_TWO), "pad press 15", "down ArrowLeft"]
      assert_two_players_hold(steps, %i[p2_right left], "with the gamepad's Right and the left arrow", browser: browser)
      assert_two_players_hold(["pad connect", "pad press 15"], %i[p2_right], "on the next visit", browser: browser)
    end
  end

  # A setting kept before each player had keys of their own opens with no complaint, and player 2
  # has the page's own keys and gamepad.
  def test_a_setting_kept_before_each_player_had_keys_opens_in_a_game_for_two
    kept = { volume: 40, keys: { "up" => ["KeyT"] } }
    before = "localStorage.setItem(\"vblank-settings\", #{JSON.generate(JSON.generate(kept))});"
    game = two_player_game
    lines = played_page(["down KeyW", "down ArrowUp", "play 3", "picture one", "js JSON.stringify(games[0].menu.message)"],
                        game, html: page_with_menu(game, before: before))
    interpreter = Reference.new.input_each_frame { |frame| frame >= 1 ? %i[p2_up up] : [] }
                           .run(game.checked_program(err: nil, console: :gba), frames: 3)

    assert_same_picture interpreter.screen.shown, pictures_in(lines).first, "with W and the up arrow held"
    assert_equal "js null", lines.grep(/\Ajs /).first, "no problem is shown"
  end

  def test_player_twos_keys_and_gamepad_do_not_work_the_menu
    asked = "js JSON.stringify([games[0].menu.open, games[0].menu.row])"
    pad = ->(at, number) { ["pad #{at} press #{number}", "play 1", "pad #{at} release #{number}", "play 1", asked] }
    steps = ["pad 0 connect", "pad 1 connect", *pad.call(1, 16), *pad.call(0, 16), *pad.call(1, 13), "down KeyS", asked,
             *pad.call(0, 13)]
    game = two_player_game
    said = played_page(steps, game, html: page_with_menu(game)).grep(/\Ajs /).map { |line| JSON.parse(line.delete_prefix("js ")) }

    assert_equal [[false, -1], [true, -1], [true, -1], [true, -1], [true, 0]], said
  end

  private def kept_before(kept) = "localStorage.setItem(\"vblank-settings\", #{JSON.generate(JSON.generate(kept))});"

  # What the page's +code+ comes to, as JSON, after +steps+ on a game for two.
  private def two_say(steps, code, before: "", browser: [], game: two_player_game)
    said = played_page([*steps, "js JSON.stringify(#{code})"], game, html: page_with_menu(game, before: before), browser: browser)
    JSON.parse(said.grep(/\Ajs /).last.delete_prefix("js "))
  end

  KEPT_NOW = 'JSON.parse(localStorage.getItem("vblank-settings"))'
  # From a closed menu: Reset on the Player 2 page.
  RESET_PLAYER_TWO = ["F1", *["ArrowRight"] * 3, *["ArrowDown"] * 2, "Enter", *["ArrowDown"] * 11, "Enter"].freeze

  # The Advance has no X button, so its Reset leaves what a Super Nintendo game on the same site
  # kept for X.
  def test_reset_leaves_the_keys_of_buttons_the_console_does_not_have
    kept = { player_keys: { "2" => { "x" => ["KeyU", nil], "up" => ["KeyT", nil] } } }
    now = two_say(typed(RESET_PLAYER_TWO), KEPT_NOW, before: kept_before(kept))

    assert_equal({ "x" => ["KeyU", nil] }, now.fetch("player_keys").fetch("2"))
  end

  def test_a_gamepad_kept_for_a_player_the_game_does_not_seat_takes_its_own_seat
    before = kept_before(gamepads: { "1" => 3 })
    game = two_player_game
    lines = played_page(["pad connect", "pad press 15", "play 3", "picture one"], game, html: page_with_menu(game, before: before))
    interpreter = Reference.new.input_each_frame { |frame| frame >= 1 ? %i[right] : [] }
                           .run(game.checked_program(err: nil, console: :gba), frames: 3)

    assert_same_picture interpreter.screen.shown, pictures_in(lines).first, "with the gamepad's Right held"
    assert two_say(["pad connect", "pad press 16", "play 1"], "games[0].menu.open", before: before), "its guide opens the menu"
    assert_equal({ "1" => 3 }, two_say(["pad connect", "play 1", *typed(RESET_PLAYER_TWO.first(2))], "games[0].menu.open && " \
                 "(games[0].setPauseWhenUnfocused(true), #{KEPT_NOW}.gamepads)", before: before), "the line stays")
  end

  # Gamepad 2 holds B, which closes the menu, as player 1 gives it player 1's seat. Held already,
  # it does nothing; pressed again, it closes the menu.
  def test_a_gamepad_just_given_to_player_one_acts_on_a_button_pressed_after
    give = ["pad 0 connect", "pad 1 connect", "pad 1 press 1", "play 1", *typed(["F1", *["ArrowRight"] * 3, *["ArrowDown"] * 4, "Enter"]),
            "play 2"]

    assert two_say(give, "games[0].menu.open"), "a button held as the gamepad was given closed the menu"
    refute two_say([*give, "pad 1 release 1", "play 1", "pad 1 press 1", "play 1"], "games[0].menu.open")
  end

  def test_damaged_and_clashing_kept_keys_are_cleared_and_named
    message = "games[0].menu.message.texts.join(' ')"
    damaged = two_say([], message, before: kept_before(player_keys: { "1" => 5 }))
    both = kept_before(player_keys: { "1" => { "up" => ["KeyT"] }, "2" => { "up" => ["KeyT"] } })
    escape = two_say([], message, before: kept_before(player_keys: { "2" => { "up" => ["Escape"] } }))

    assert_includes damaged, "player_keys.1 is the keys of each button by name, not 5, so all of them stay as they were."
    assert_includes two_say([], message, before: both),
                    "T is used for both player 1's Up and player 2's Up. It stays with player 1's Up and is taken off player 2's Up."
    assert_includes escape, "Escape gives up choosing a key, so player 2's Up cannot use it and has no key."
    game = two_player_game
    lines = played_page(["down KeyT", "play 3", "picture one"], game, html: page_with_menu(game, before: both))
    interpreter = Reference.new.input_each_frame { |frame| frame >= 1 ? %i[up] : [] }
                           .run(game.checked_program(err: nil, console: :gba), frames: 3)
    assert_same_picture interpreter.screen.shown, pictures_in(lines).first, "with T held, which only player 1 has"
  end

  def test_reset_takes_a_players_default_key_back_from_a_hotkey
    before = kept_before(hotkeys: { mute: "KeyW" })
    now = two_say(typed(RESET_PLAYER_TWO), "[games[0].menu.notice, #{KEPT_NOW}.hotkeys.mute, games[0].menu.lines[7]]", before: before)

    assert_equal ["Keys are back as they were. W is used for both player 2's Up and Mute. It stays with player 2's Up and " \
                  "is taken off Mute.", nil, ["Up", "W / d-pad up"]], now
  end

  # Player 2's A key and gamepad leave the box over the picture; player 1's answer it.
  def test_only_player_one_closes_the_box_over_the_picture
    before = kept_before(volume: "loud")
    shown = "games[0].menu.message !== null"

    assert two_say([*typed(["KeyH"]), "pad 0 connect", "pad 1 connect", "pad 1 press 0", "play 1"], shown, before: before)
    refute two_say(typed(["KeyX"]), shown, before: before)
  end

  # The value of the line chosen is drawn on the blue in the colour its label is, not in grey.
  def test_the_chosen_lines_value_is_readable_on_the_blue
    game = two_player_game
    chosen = "(() => { const parts = (part) => [part, ...part.children.flatMap(parts)]; " \
             "const all = parts(document.getElementById('one').vblank_menu); " \
             "const row = all.find((part) => part.children.length === 2 && part.style.cssText.includes('rgba(66,150,250')); " \
             "return [row.children[1].textContent, row.children[1].style.cssText]; })()"
    a_line = typed(["F1", *["ArrowRight"] * 3, "ArrowDown", "Enter", "ArrowDown"])
    words, style = two_say(a_line, chosen, browser: ["dom"], game: game)

    assert_match(%r{X, \. / }, words)
    assert_includes style, "rgba(255,255,255,1.0)"
  end

  # The list has a line across between the players and the gamepads, as the other menus have.
  def test_a_line_is_drawn_between_the_players_and_the_gamepads
    rows = "(() => { const parts = (part) => [part, ...part.children.flatMap(parts)]; " \
           "const row = (part) => part.children.length === 2; " \
           "const box = parts(document.getElementById('one').vblank_menu)" \
           ".find((part) => part.children.some((child) => row(child) && child.children[0].textContent === 'Player 1')); " \
           "return box.children.map((child) => (row(child) ? child.children[0].textContent : child.style.cssText.split(';')[0])); })()"
    steps = ["pad 0 connect", "pad 1 connect", *typed(["F1", *["ArrowRight"] * 3])]

    assert_equal ["Player 1", "Player 2", "height:1px", "Gamepad 1", "Gamepad 2"], two_say(steps, rows, browser: ["dom"])
  end

  # --- the game's own keys (computer_keys, computer_gamepad) ---

  # The walking game, with D for Right besides the right arrow, and the north button too.
  private def game_with_keys
    VBlank.game "PAGE KEYS", consoles: %i[gba] do
      computer_keys right: :d
      computer_gamepad right: :north
      screen :bitmap
      x = 0
      game_loop do
        x += 1 if held(:right)
        clear_screen :black
        draw_rect_at x, 20, 4, 4, :green
      end
    end
  end

  def test_the_controls_show_the_games_keys_and_reset_puts_them_back_as_in_ruby
    to_keys = [:toggle, :right, :right, :right]
    assert_same_menu([*to_keys, *[:down] * 5, :enter, 20, *[:down] * 6, :enter, :toggle], game_with_keys)
  end

  def test_a_games_key_plays_the_button_with_the_menu_and_without
    arrows = pictures_in(played_page(["down ArrowRight", "play 10", "picture"], game_with_keys)).first
    with_d = pictures_in(played_page(["down KeyD", "play 10", "picture"], game_with_keys)).first
    in_menu_page = pictures_in(played_page(["down KeyD", "play 10", "picture one"], game_with_keys, html: page_with_menu(game_with_keys))).first

    assert_same_picture arrows, with_d, "after ten frames holding D"
    assert_same_picture arrows, in_menu_page, "after ten frames holding D on a page with the menu"
  end

  def test_the_games_keys_are_not_kept_for_every_game_on_the_site
    steps = ["down KeyM", "up KeyM", 'js localStorage.getItem("vblank-settings")']
    kept_line = played_page(steps, game_with_keys, html: page_with_menu(game_with_keys)).grep(/\Ajs /).first
    kept = JSON.parse(kept_line.delete_prefix("js "))

    assert_equal ["ArrowRight", nil], kept.dig("keys", "right")
    assert_equal [15, nil], kept.dig("pads", "right")
  end

  # --- the buttons only some consoles have: X, Y and C ---

  # A square lit along the top for each of +console+'s buttons held, in IR::Buttons::NAMES order.
  private def buttons_game_for(console)
    buttons = VBlank::Console.described(console).buttons
    VBlank.game "BUTTONS", consoles: [console] do
      screen :bitmap
      game_loop do
        clear_screen :black
        buttons.each_with_index { |button, i| fill_rect i * 10, 0, 8, 8, :white if held(button) }
      end
    end
  end

  def test_the_c_key_and_the_left_controller_button_press_c_on_a_genesis_page
    pressed_c = played_page(["down KeyC", "play 3", "picture one"], buttons_game_for(:genesis), html: page_with_menu(buttons_game_for(:genesis)))
    pad_c = played_page(["pad connect", "pad press 2", "play 3", "picture one"], buttons_game_for(:genesis),
                        html: page_with_menu(buttons_game_for(:genesis)))
    nothing = played_page(["play 3", "picture one"], buttons_game_for(:genesis), html: page_with_menu(buttons_game_for(:genesis)))

    refute_equal pictures_in(nothing).first, pictures_in(pressed_c).first, "the C key lights C's square"
    assert_same_picture pictures_in(pressed_c).first, pictures_in(pad_c).first, "with the left controller button held"
  end

  # A page keeps one set of settings for every game. Another console's Y, saved on the left face
  # button, is not the Genesis's, so C stays alone there, and saving keeps it.
  def test_a_genesis_page_leaves_the_other_consoles_y_as_it_was_kept
    game = buttons_game_for(:genesis)
    before = "localStorage.setItem(\"vblank-settings\", #{JSON.generate(JSON.generate({ pads: { y: [2, nil] } }))});"
    pressed_c = played_page(["down KeyC", "play 3", "picture one"], game, html: page_with_menu(game))
    lines = played_page(["pad connect", "pad press 2", "play 3", "picture one", "down KeyM", "up KeyM",
                         'js localStorage.getItem("vblank-settings")'], game, html: page_with_menu(game, before: before))
    kept = JSON.parse(lines.grep(/\Ajs /).first.delete_prefix("js "))

    assert_same_picture pictures_in(pressed_c).first, pictures_in(lines).first, "with the left controller button held"
    assert_equal [[2, nil], [5, nil]], kept.fetch("pads").values_at("y", "genesis_y")
  end

  def test_w_and_q_press_x_and_y_on_a_super_nintendo_page
    game = buttons_game_for(:snes)
    keys = played_page(["down KeyW", "down KeyQ", "play 3", "picture one"], game, html: page_with_menu(game))
    pad = played_page(["pad connect", "pad press 3", "pad press 2", "play 3", "picture one"], game, html: page_with_menu(game))
    nothing = played_page(["play 3", "picture one"], game, html: page_with_menu(game))

    refute_equal pictures_in(nothing).first, pictures_in(keys).first
    assert_same_picture pictures_in(keys).first, pictures_in(pad).first, "with the top and left controller buttons held"
  end

  # The Advance has no X, Y or C, so W, Q and C hold nothing and :any stays false.
  def test_w_q_and_c_press_nothing_on_an_advance_page
    game = VBlank.game "ANY", consoles: %i[gba] do
      screen :bitmap
      x = 0
      game_loop do
        x += 1 if held(:any)
        clear_screen :black
        draw_rect_at x, 20, 4, 4, :green
      end
    end
    pressed = played_page(["down KeyW", "down KeyQ", "down KeyC", "play 5", "picture one"], game, html: page_with_menu(game))
    nothing = played_page(["play 5", "picture one"], game, html: page_with_menu(game))

    assert_same_picture pictures_in(nothing).first, pictures_in(pressed).first, "after five frames holding W, Q and C"
  end

  # A Genesis page's Controls heading lists C and no Select, as vblank run's does.
  def test_a_genesis_pages_controls_heading_goes_as_it_does_in_ruby
    assert_same_menu([:toggle, :right, :right, :right, *[:down] * 8, :enter, 26, :toggle], buttons_game_for(:genesis))
  end

  def test_p_pauses_the_page_and_the_menu_holds_the_game
    paused = pictures_in(played_page(["play 3", "down KeyP", "up KeyP", "play 5", "picture one"], ticking_game, html: page_with_menu(ticking_game))).first
    in_menu = pictures_in(played_page(["play 3", "down F1", "up F1", "play 5", "picture one"], ticking_game, html: page_with_menu(ticking_game))).first
    three = pictures_in(played_page(["play 3", "picture"], ticking_game)).first

    assert_same_picture three, paused, "paused after three frames"
    assert_same_picture three, in_menu, "the menu opened after three frames"
  end

  def test_tab_held_plays_at_the_fast_forward_speed
    fast = pictures_in(played_page(["down Tab", "play 3", "picture one"], ticking_game, html: page_with_menu(ticking_game))).first
    nine = pictures_in(played_page(["play 9", "picture"], ticking_game)).first

    assert_same_picture nine, fast, "one frame as the game starts, then two of the browser's at four times the speed"
  end

  def test_a_host_that_does_not_ask_has_no_menu_and_its_p_is_its_own
    html = page_with_menu(ticking_game).gsub("menu: true", "menu: false")
    lines = played_page(["play 3", "down KeyP", "up KeyP", "play 5", "picture one", asked_of_page], ticking_game, html: html)

    assert_same_picture pictures_in(played_page(["play 8", "picture"], ticking_game)).first, pictures_in(lines).first, "P does nothing"
    assert_includes lines, "js null"
  end

  # A page cannot close its tab, so Quit leaves the game's last picture up, each colour a quarter as
  # bright, with the words to reload lit white in the middle. Quit is the third line of Game.
  def test_quit_dims_the_last_picture_and_says_to_reload
    quit = ["play 3", *%w[F1 ArrowDown ArrowDown ArrowDown Enter].flat_map { |code| ["down #{code}", "up #{code}"] }, "play 5", "picture one"]
    quitted = pictures_in(played_page(quit, ticking_game, html: page_with_menu(ticking_game))).first
    three = pictures_in(played_page(["play 3", "picture"], ticking_game)).first

    assert_same_picture stopped_over(three, VBlank::Graphics::Fonts.default), quitted, "after Quit"
  end

  # On a page Escape closes the menu and leaves fullscreen, so Quit names no key there.
  def test_quit_names_no_key_on_a_page
    shown = page_says(["F1"]).last

    assert_includes shown.fetch("lines"), ["Quit", ""]
  end

  # +picture+ dimmed and the stopped words in +font+ lit over it, as the page draws them.
  private def stopped_over(picture, font)
    words = JS::MenuData.stopped_words(font)
    want = picture.map { |color| (color >> 2) & 0x1CE7 }
    left = (240 - words.width) / 2
    top = (160 - words.height) / 2
    words.points.each_slice(2) { |x, y| want[((top + y) * 240) + left + x] = 0x7FFF }
    want
  end

  def test_the_stopped_words_are_in_the_font_the_game_writes_in
    # A block six pixels wide for every letter the words need.
    blocks = "STOPEDRLAYGIN.H".chars.to_h { |char| [char, Array.new(7) { [1] * 6 }] }
    game = VBlank.game "WRITES", consoles: %i[gba] do
      screen :bitmap
      font :wide, glyphs: blocks, fold: :upper
      game_loop do
        draw_number 7, 0, 0, :white, font: :tiny
        draw_text "HI", 0, 10, :white, font: :wide
      end
    end

    font = JS::MenuData.game_font(game.program, 240)
    assert_equal 6, font.width, "the first font with letters, after a font of digits alone"
    assert_equal VBlank::Graphics::Fonts.default, JS::MenuData.game_font(ticking_game.program, 240), "a game that writes nothing"
  end

  def test_a_game_that_says_it_has_no_menu_has_none_on_the_page
    game = VBlank.game("NOMENU", consoles: %i[gba], menu: false) { game_loop {} }

    assert_includes played_page([asked_of_page], html: page_with_menu(game)), "js null"
  end
end
