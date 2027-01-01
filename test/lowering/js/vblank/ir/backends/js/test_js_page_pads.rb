# frozen_string_literal: true

require "test_helper"
require "web_page"
require "json"

# The controllers a web page reads (runtime/rg_page_pads.js), as a browser gives them: laid out the
# standard way, numbered its own way where the page knows the numbers, numbered its own way where
# it does not, and not given at all. The harness's stand-ins say what each is (page_harness.js).
class TestJSPagePads < Minitest::Test
  include WebPage

  # The button of each name on the "mac-xbox" stand-in, by Firefox's numbers for it on macOS.
  MAC_XBOX = { up: 0, down: 1, left: 2, right: 3, start: 4, select: 5, l: 8, r: 9, a: 11, b: 12 }.freeze
  MAC = ["platform:MacIntel"].freeze

  # Down the Controls menu to its first button's line, which is A's, and choosing it.
  CHOOSE_A = ["F1", *["ArrowRight"] * 3, "ArrowDown", "Enter"].flat_map { |code| ["down #{code}", "up #{code}"] }.freeze

  private def picture_after(steps, game = buttons_game, browser: MAC)
    pictures_in(played_page([*steps, "play 3", "picture"], game, browser: browser)).first
  end

  # The interpreter's picture of +game+ with +held+ held.
  private def picture_holding(held, game = buttons_game, console: :gba)
    Reference.new.input_each_frame { held }.run(game.checked_program(err: nil, console: console, for_computer: true), frames: 3)
             .screen.shown
  end

  private def assert_holds(held, steps, moment, browser: MAC)
    assert_same_picture picture_holding(held), picture_after(steps, browser: browser), moment
  end

  private def said(steps, game = walking_game, browser: MAC)
    played_page([*steps, "play 2", "text controller"], game, browser: browser).grep(/\Atext controller /).last
  end

  # What +code+ comes to in a page with the menu, after +steps+.
  private def asked(steps, code, game = buttons_game, before: "", browser: MAC)
    lines = played_page([*steps, "play 1", "js #{code}"], game, html: page_with_menu(game, before: before), browser: browser)
    lines.grep(/\Ajs /).last.delete_prefix("js ")
  end

  # --- a controller the browser numbers its own way, which the page knows ---

  def test_each_button_of_a_controller_the_browser_numbers_its_own_way_reaches_the_game
    [%i[up right a], %i[down left b], %i[start l], %i[select r]].each do |held|
      steps = ["pad connect mac-xbox", *held.map { |name| "pad press #{MAC_XBOX.fetch(name)}" }]

      assert_holds held, steps, "with #{held.join(', ')} held"
    end
  end

  def test_the_same_controller_on_another_system_is_read_as_it_is_given
    assert_holds %i[a], ["pad connect mac-xbox", "pad press 0"], "with the browser's button 0 held", browser: []
  end

  def test_its_stick_is_the_d_pad
    assert_holds %i[left down], ["pad connect mac-xbox", "pad axis 0 -0.9", "pad axis 1 0.9"], "with the stick down and left"
  end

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

  private def assert_pulls(held, steps, moment)
    assert_same_picture picture_holding(held, triggers_game, console: :ps1),
                        picture_after(["pad connect mac-xbox", *steps], triggers_game), moment
  end

  # Its triggers are axes, which read 0 until the browser first hears of them and -1 at rest.
  def test_a_trigger_that_has_not_moved_or_is_at_rest_is_not_pulled
    assert_pulls [], [], "with neither trigger ever moved"
    assert_pulls [], ["play 1", "pad axis 4 -1", "pad axis 5 -1"], "with both triggers at rest"
  end

  def test_a_trigger_is_as_far_pulled_as_its_axis_says
    assert_pulls [{ l2: 50 }, { r2: 100 }], ["pad axis 4 0.0039", "pad axis 5 1"], "with one trigger half way and one all the way"
  end

  def test_its_buttons_work_the_menu
    press = ->(number) { ["pad press #{number}", "play 1", "pad release #{number}", "play 1"] }
    connect = ["pad connect mac-xbox"]

    assert_equal "true", asked([*connect, *press.call(10)], "games[0].menu.open"), "its guide button"
    assert_equal "true", asked([*connect, "pad press 5", "pad press 4", "play 1"], "games[0].menu.open"), "Select and Start"
    walked = [*connect, *press.call(10), *press.call(3), *press.call(3), *press.call(3), *press.call(1)]
    assert_equal "Controls A", asked(walked, "[games[0].menu.heading, games[0].menu.chosen].join(' ')"), "its d-pad moves"
  end

  # Chosen with its own buttons, and kept as the standard layout's number for the one pressed.
  def test_a_button_chosen_in_the_menu_is_kept_by_the_standard_layouts_number
    steps = ["pad connect mac-xbox", *CHOOSE_A, "pad press 12", "play 1", "pad release 12", "play 1", "down Escape",
             "play 1", "pad press 12"]
    lines = played_page([*steps, "play 3", "picture one", "js JSON.parse(localStorage.getItem('vblank-settings')).pads.a[0]"],
                        buttons_game, html: page_with_menu(buttons_game), browser: MAC)

    assert_equal "js 1", lines.grep(/\Ajs /).last, "the right face button, by the standard layout"
    assert_same_picture picture_holding(%i[a]), pictures_in(lines).first, "with the button chosen for A held"
  end

  # --- a controller the page does not know ---

  def test_a_controller_nobody_knows_plays_by_its_own_numbers_and_its_first_two_axes
    steps = ["pad connect unknown", "pad press 0", "play 1", "pad axis 0 -0.4", "play 1", "pad axis 0 -1"]

    assert_holds %i[a left], steps, "with button 0 held and the stick to the left"
  end

  # A d-pad some controllers give as axes 0 and 1 reads exactly -1 on the first press of left or up.
  def test_an_unknown_controllers_axis_that_first_reads_minus_one_is_a_direction
    first = ["pad connect unknown", "play 1", "pad axis 0 -1", "pad axis 1 -1"]

    assert_holds %i[left up], first, "with two axes gone from nothing to -1"
    assert_holds %i[left], [*first, "play 1", "pad axis 0 0", "pad axis 1 0", "play 1", "pad axis 0 -1"],
                 "with left pressed again"
  end

  # A d-pad some controllers give as one axis: past 1 at rest, then -1 for up and round clockwise.
  def test_an_unknown_controllers_hat_is_the_d_pad
    rest = ["pad connect unknown", "pad axis 3 1.2857", "play 1"]
    { "-1" => %i[up], "-0.714285" => %i[up right], "-0.428571" => %i[right], "0.142857" => %i[down],
      "0.714285" => %i[left], "1" => %i[up left], "1.2857" => [] }.each do |value, held|
      assert_holds held, [*rest, "pad axis 3 #{value}"], "with the hat at #{value}"
    end
  end

  # A hat numbered from 1 rests below -1, which is no way to point.
  def test_an_axis_below_minus_one_presses_nothing
    rest = ["pad connect unknown", "pad axis 3 1.2857", "pad axis 0 -1.2857", "play 1"]

    assert_holds %i[a], [*rest, "pad axis 3 -1.2857", "pad press 0"], "with button 0 held and two axes below -1"
  end

  def test_a_button_of_an_unknown_controller_is_chosen_by_pressing_it
    steps = ["pad connect unknown", *CHOOSE_A, "pad press 11", "play 1", "pad release 11", "play 1", "down Escape",
             "play 1", "pad press 11"]
    lines = played_page([*steps, "play 3", "picture one"], buttons_game, html: page_with_menu(buttons_game))

    assert_same_picture picture_holding(%i[a]), pictures_in(lines).first, "with the button chosen for A held"
  end

  def test_the_page_says_it_does_not_know_an_unknown_controller_and_what_to_do
    words = said(["pad connect unknown"])

    assert_includes words, "1234-abcd-Some Pad, player 1."
    assert_match(/does not know.*F1.*Controls/, words)
    refute_match(/does not know/, said(["pad connect mac-xbox"]))
    refute_match(/does not know/, said(["pad connect"]))
  end

  # A phone has no F1 to press.
  def test_the_page_names_no_key_where_a_finger_points
    words = played_page(["pad connect unknown", "play 2", "text controller"], pointer: :finger, browser: MAC)
            .grep(/\Atext controller /).last

    assert_match(/does not know/, words)
    refute_match(/F1|press/, words)
  end

  # The same id with another number of buttons is another driver's list, whose numbers nobody knows.
  def test_the_measured_id_with_other_counts_is_unknown
    steps = ["pad connect mac-xbox-other-driver", "pad press 0"]

    assert_holds %i[a], steps, "with the browser's button 0 held"
    assert_match(/does not know/, said(steps))
  end

  # --- each of the row's numbers that the Advance's buttons do not show ---

  private def face_game
    VBlank.game "FACES", consoles: %i[ps1] do
      screen :bitmap
      game_loop do
        clear_screen :black
        fill_rect 0, 10, 8, 8, :white if held(:x)
        fill_rect 10, 10, 8, 8, :white if held(:y)
      end
    end
  end

  def test_the_left_and_top_buttons_are_the_ones_on_those_sides
    { 13 => :y, 14 => :x }.each do |number, button|
      assert_same_picture picture_holding([button], face_game, console: :ps1),
                          picture_after(["pad connect mac-xbox", "pad press #{number}"], face_game),
                          "with the browser's button #{number} held"
    end
  end

  # No button starts on a stick's click, so it is read as the menu keeps it.
  def test_each_stick_click_is_kept_by_its_own_standard_number
    { 6 => "10", 7 => "11" }.each do |number, standard|
      steps = ["pad connect mac-xbox", *CHOOSE_A, "pad press #{number}", "play 1"]

      assert_equal standard, asked(steps, "#{KEPT}.pads.a[0]"), "the browser's button #{number}"
    end
  end

  # --- who plays, and what is not there ---

  private def two_player_game
    VBlank.game "TWO", consoles: %i[gba], players: { computer: 1..2, else: 1 } do
      screen :bitmap
      game_loop do
        clear_screen :black
        fill_rect 0, 0, 8, 8, :white if held(:right)
        fill_rect 10, 0, 8, 8, :white if held(:right, player: 2)
      end
    end
  end

  def test_the_page_says_which_player_each_controller_is
    words = said(["pad 0 connect", "pad 1 connect mac-xbox"], two_player_game)

    assert_includes words, "Stand-in Controller (STANDARD GAMEPAD), player 1."
    assert_includes words, "045e-028e-Controller, player 2."
  end

  # Down the Controls menu of a game for two to its first controller's line.
  FIRST_PAD_LINE = ["F1", *["ArrowRight"] * 3, *["ArrowDown"] * 3, "Enter"].flat_map { |code| ["down #{code}", "up #{code}"] }.freeze

  def test_the_page_says_the_player_the_menu_gives_a_controller
    assert_includes said(["pad connect", "play 1", *FIRST_PAD_LINE], two_player_game), "(STANDARD GAMEPAD), player 2."
  end

  # What the page learned from a controller's axes goes with it: plugged in again, its hat has to
  # rest before it is a hat.
  def test_a_controller_that_has_gone_is_forgotten
    rest = ["pad connect unknown", "pad axis 3 1.2857", "play 1", "pad disconnect"]

    assert_includes said(rest), "connect it and press a button"
    assert_holds [], [*rest, "play 1", "pad connect unknown", "pad axis 3 -1"], "with the axis of the one plugged in again at -1"
  end

  # A browser that tells of no controller going before another takes its place.
  def test_a_controller_in_anothers_place_is_read_fresh
    steps = ["pad connect unknown", "pad axis 3 1.2857", "play 1", "pad connect other-unknown", "pad axis 3 -1"]

    assert_holds [], steps, "with the second controller's axis at -1"
  end

  # macOS can list a controller with nothing on it beside the stand-in that has its buttons.
  def test_a_controller_with_no_buttons_takes_no_players_place
    steps = ["pad 0 connect buttonless", "pad 1 connect mac-xbox", "pad 1 press 3"]

    assert_same_picture picture_holding(%i[right], two_player_game), picture_after(steps, two_player_game),
                        "with the second controller's right held"
    words = said(steps, two_player_game)
    assert_includes words, "045e-028e-Controller, player 1."
    refute_includes words, "0b12"
  end

  # In a frame not allowed controllers the browser throws when asked for them. A browser may refuse
  # the page its storage there too.
  def test_a_page_refused_controllers_plays_as_with_none
    refused = %w[refuse-gamepads no-local-storage]

    assert_holds %i[right], ["down ArrowRight"], "with the keyboard's right held", browser: refused
    assert_equal "true", asked(["down F1", "up F1"], "games[0].menu.open", browser: refused)
    assert_match(/not allowed to use a controller/, said([], browser: refused))
  end

  # Where a page is refused once and answered after, it names what it then finds.
  def test_a_controller_is_found_once_the_browser_answers
    once = "let calls = 0; const answer = navigator.getGamepads; " \
           "navigator.getGamepads = () => { calls += 1; if (calls === 1) throw new Error('no'); return answer(); };"
    html = page_with_menu(buttons_game, before: once, more: TELL)
    told = played_page(["pad connect", "play 2", "js window.told"], buttons_game, html: html).grep(/\Ajs /).last

    assert_includes told, "Stand-in Controller"
  end

  # --- controller buttons that are kept, and whose numbers they are in ---

  private def kept_before(settings) = "localStorage.setItem('vblank-settings', #{JSON.generate(JSON.generate(settings))});"

  TELL = ", onMessage: (kind, text) => { if (kind === 'controller') window.told = text; }"
  KEPT = "JSON.parse(localStorage.getItem('vblank-settings'))"
  UNKNOWN_ID = "1234-abcd-Some Pad"

  # The picture with what was kept before, after +steps+.
  private def assert_kept_holds(held, steps, moment, kept:)
    lines = played_page([*steps, "play 3", "picture one"], buttons_game,
                        html: page_with_menu(buttons_game, before: kept_before(kept)), browser: MAC)
    assert_same_picture picture_holding(held), pictures_in(lines).first, moment
  end

  # An earlier page kept a browser's own numbers with no mark of whose they were.
  def test_controller_buttons_kept_with_no_mark_are_not_read
    kept = { "pads" => { "a" => [3, nil] }, "keys" => { "b" => ["KeyQ", nil] }, "volume" => 40 }

    assert_kept_holds %i[a], ["pad connect", "pad press 0"], "with the bottom button held", kept: kept
    assert_kept_holds %i[b], ["down KeyQ"], "with the kept key held", kept: kept
    muted = ["down KeyM", "up KeyM"]
    assert_equal "0 standard 40", asked(muted, "[#{KEPT}.pads.a[0], #{KEPT}.pad_numbers, #{KEPT}.volume].join(' ')",
                                        before: kept_before(kept))
  end

  def test_a_choice_in_the_standard_layouts_numbers_holds_for_the_controllers_numbered_so
    kept = { "pads" => { "a" => [12, nil], "up" => [0, nil] }, "pad_numbers" => "standard" }

    assert_kept_holds %i[a], ["pad connect", "pad press 12"], "with a standard controller's d-pad up held", kept: kept
    assert_kept_holds %i[a], ["pad connect mac-xbox", "pad press 0"], "with a translated controller's d-pad up held", kept: kept
    assert_kept_holds %i[a], ["pad connect unknown", "pad press 0"], "with an unknown controller's button 0 held", kept: kept
  end

  def test_a_choice_made_on_an_unknown_controller_holds_for_that_controller_alone
    kept = { "pads" => { "a" => [11, nil] }, "pad_numbers" => UNKNOWN_ID }

    assert_kept_holds %i[a], ["pad connect unknown", "pad press 11"], "with its button 11 held", kept: kept
    assert_kept_holds [], ["pad connect other-unknown", "pad press 11"], "with another controller's button 11 held", kept: kept
    assert_kept_holds %i[up], ["pad connect mac-xbox", "pad press 0"], "with a translated controller's button 0 held", kept: kept
    assert_kept_holds %i[a], ["pad connect", "pad press 0"], "with a standard controller's bottom button held", kept: kept
  end

  # A and B exchanged on a standard controller, then A chosen on an unknown one: the exchange is not
  # carried into the other numbers, where it would leave two buttons on one.
  def test_choosing_on_a_controller_numbered_otherwise_starts_the_buttons_again
    kept = { "pads" => { "a" => [1, nil], "b" => [0, nil] }, "pad_numbers" => "standard" }
    steps = ["pad connect unknown", *CHOOSE_A, "pad press 11", "play 1"]

    assert_equal "#{UNKNOWN_ID} 11 1",
                 asked(steps, "[#{KEPT}.pad_numbers, #{KEPT}.pads.a[0], #{KEPT}.pads.b[0]].join(' ')", before: kept_before(kept))
  end

  def test_reset_puts_the_buttons_back_in_the_standard_layouts_numbers
    kept = { "pads" => { "a" => [11, nil] }, "pad_numbers" => UNKNOWN_ID }
    reset = ["F1", *["ArrowRight"] * 3, *["ArrowDown"] * 11, "Enter"].flat_map { |code| ["down #{code}", "up #{code}"] }

    assert_equal "standard 0",
                 asked(reset, "[#{KEPT}.pad_numbers, #{KEPT}.pads.a[0]].join(' ')", before: kept_before(kept))
  end
end
