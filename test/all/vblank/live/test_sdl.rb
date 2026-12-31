# frozen_string_literal: true

require "test_helper"
require "digest"
require "open3"
require "rbconfig"
require "timeout"
require "tmpdir"
require "vblank/live"

# The window a game is played live in: SDL3, reached through Fiddle. These open it with SDL's
# dummy video driver, which makes windows nobody sees, so they need no screen. A machine without
# SDL3 fails the ones that open a window, saying what to install: the suite needs it as it needs zig.
class TestSDL < Minitest::Test
  # SDL's driver is chosen from the process's settings, and Fiddle calls into C from the main
  # Ractor only.
  runs_on_the_main_ractor!

  SDL = VBlank::Live::SDL
  RATE = 48_000
  FRAME_SAMPLES = 804 # a frame's share of a second at RATE, near enough
  # Refreshes of a 60 a second screen that close a whole second, one more than 60 for the sum of
  # sixtieths falling just short of 1.
  SECOND_OF_REFRESHES = 61

  def setup
    @drivers_before = ENV.to_h.slice("SDL_VIDEODRIVER", "SDL_AUDIODRIVER")
    ENV["SDL_VIDEODRIVER"] = "dummy"
    ENV["SDL_AUDIODRIVER"] = "dummy"
  end

  def teardown
    %w[SDL_VIDEODRIVER SDL_AUDIODRIVER].each { |name| ENV[name] = @drivers_before[name] }
  end

  # A frame's sound goes to the speaker as it is, with no silence put in ahead of it: the speaker
  # may still be playing what it took last, and silence put in then is a gap a person hears. The
  # session keeps a few frames waiting itself, and where the speaker does run out, SDL plays silence.
  def test_the_sound_a_window_is_handed_waits_for_the_speaker
    window = open_window
    window.play_sound(Array.new(FRAME_SAMPLES, 1000), RATE)

    assert_operator window.sound_waiting, :>, 0
    assert_operator window.sound_waiting, :<=, FRAME_SAMPLES.fdiv(RATE)
  ensure
    window&.close
  end

  # A picture said to repeat the one before is no new picture, so a game of two refreshes a pass
  # reads half the rate.
  #
  # The window's first second begins on the real clock as it opens, before the test stubs the
  # clock, so it is short by however long that took. The second counted is the next one, which
  # begins and ends on the stubbed clock.
  def test_the_frame_rate_leaves_out_a_repeated_picture
    window = open_window
    sleep 0.1 # time a busy machine loses between the window opening and the clock being stubbed
    clock = window.now
    window.define_singleton_method(:now) { clock }
    pixels = Array.new(240 * 160, 0)
    refreshes = 0
    show_refresh = lambda do
      clock += 1.0 / 60
      window.repeating_picture = refreshes.odd?
      window.show(pixels, 240, 160)
      refreshes += 1
    end
    show_refresh.call while window.frame_rate.zero? && refreshes <= SECOND_OF_REFRESHES
    SECOND_OF_REFRESHES.times { show_refresh.call }

    assert_includes 29..31, window.frame_rate
  ensure
    window&.close
  end

  # Before any sound there is no speaker, so the session plays the window on the clock until the
  # first frame's sound opens one.
  def test_a_window_has_no_speaker_until_it_is_handed_sound
    window = open_window

    assert_nil window.sound_waiting
  ensure
    window&.close
  end

  # A game far ahead of the speaker — played uncapped, for measuring — has the sound past a few
  # frames' worth thrown away, rather than heard ever later.
  def test_sound_far_ahead_of_the_speaker_is_not_kept
    window = open_window
    30.times { window.play_sound(Array.new(FRAME_SAMPLES, 1000), RATE) }

    kept = SDL::SOUND_BEHIND_FRAMES + 1 # the frame that takes it past the most is still kept
    assert_operator window.sound_waiting, :>, 0, "the speaker was never opened"
    assert_operator window.sound_waiting, :<=, (kept * FRAME_SAMPLES).fdiv(RATE)
  ensure
    window&.close
  end

  def test_a_window_shows_a_picture_and_holds_no_buttons_until_one_is_pressed
    window = open_window
    window.show(Array.new(240 * 160, 0x001F), 240, 160)

    assert_empty window.held_buttons(1)
    refute window.stop?
  ensure
    window&.close
  end

  # Closing the window, which SDL hears as the last window gone, stops the play once the window
  # has read what it heard.
  def test_closing_the_window_stops_the_play
    window = open_window
    push_event([SDL::EVENT_QUIT].pack("L"))
    window.show(Array.new(240 * 160, 0), 240, 160)

    assert window.stop?
  ensure
    window&.close
  end

  # P pauses, as it does in the desktop build: the window holds, with the sound queued before the
  # pause thrown away, until P is pressed again.
  def test_p_pauses_the_window_until_it_is_pressed_again
    window = open_window
    window.play_sound(Array.new(FRAME_SAMPLES, 1000), RATE)
    press_key(SDL::PAUSE)
    window.show(Array.new(240 * 160, 0), 240, 160)
    press_key(SDL::PAUSE)

    assert window.hold_while_paused
    assert_equal 0, window.sound_waiting
    refute window.hold_while_paused, "the second P should have ended the pause"
  ensure
    window&.close
  end

  # N while paused lets the game play one frame and then holds again, as the desktop build's step
  # does. Not paused, it does nothing. The window closed after the step is read only once the
  # pause holds again, so a step that did not happen ends the play rather than waiting forever.
  def test_n_steps_a_paused_window_one_frame
    window = open_window
    press_key(SDL::STEP)
    press_key(SDL::PAUSE)
    press_key(SDL::STEP)
    window.show(Array.new(240 * 160, 0), 240, 160)
    push_event([SDL::EVENT_QUIT].pack("L"))

    assert window.hold_while_paused
    refute window.stop?, "the step should have let one frame play before the pause held again"
    assert window.hold_while_paused, "the pause should hold again after the step"
    assert window.stop?
  ensure
    window&.close
  end

  # F5 while paused is done at once: the pause lets the game play one frame, as a step does, so the game
  # reaches the frame boundary where a state is taken, and then holds again. The request is left for the
  # game to take there.
  def test_f5_while_paused_lets_one_frame_play_so_the_state_is_taken_at_once
    name = "vblank-test-states #{Process.pid}"
    window = open_window(state_folder_name: name)
    press_key(SDL::PAUSE)
    press_key(62)
    window.show(Array.new(240 * 160, 0), 240, 160)
    push_event([SDL::EVENT_QUIT].pack("L"))

    assert window.hold_while_paused
    refute window.stop?, "the request should have let one frame play before the pause held again"
    assert_equal VBlank::Live::WindowMenu::StateRequest.new(action: :save, slot: 0), window.take_state_request
    assert window.hold_while_paused, "the pause should hold again after the frame"
  ensure
    FileUtils.rm_rf(window.folder_for(name)) if window
    window&.close
  end

  # A shell's window offers states only while its game plays: F5 asks for nothing before, or after.
  def test_a_window_offers_states_only_between_offer_and_withdraw
    name = "vblank-test-states #{Process.pid}"
    window = open_window
    press_key(62)
    window.show(Array.new(240 * 160, 0), 240, 160)
    refute window.hold_while_paused
    assert_nil window.take_state_request, "no states are offered until the game plays"
    assert_nil window.save_file, "and no save file is kept until the game plays"

    assert window.offer_states(name)
    assert_instance_of VBlank::Live::SaveFile, window.save_file
    press_key(62)
    window.show(Array.new(240 * 160, 0), 240, 160)
    window.hold_while_paused
    assert_equal VBlank::Live::WindowMenu::StateRequest.new(action: :save, slot: 0), window.take_state_request

    window.withdraw_states
    assert_nil window.save_file
    press_key(62)
    window.show(Array.new(240 * 160, 0), 240, 160)
    window.hold_while_paused
    assert_nil window.take_state_request
  ensure
    FileUtils.rm_rf(window.folder_for(name)) if window
    window&.close
  end

  # Tab fast forwards for as long as it is held, as it does in the desktop build.
  def test_tab_fast_forwards_while_it_is_held
    window = open_window
    press_key(SDL::FAST_FORWARD)
    window.show(Array.new(240 * 160, 0), 240, 160)
    held = window.fast_forward_speed(1)
    press_key(SDL::FAST_FORWARD, down: false)
    window.show(Array.new(240 * 160, 0), 240, 160)

    assert_equal 4, held
    assert_equal 1, window.fast_forward_speed(1)
  ensure
    window&.close
  end

  # F1 opens the menu, as in the desktop build, and the game is held while it is open: Enter goes
  # into the first heading's lines, and Enter on Resume, the first of them, carries on.
  def test_f1_opens_the_menu_and_holds_the_game_until_resume
    window = open_window
    press_key(SDL::MENU)
    window.show(Array.new(240 * 160, 0), 240, 160)
    2.times { press_key(SDL::MENU_KEYS.key(:enter)) }

    assert window.hold_while_paused
    refute window.hold_while_paused, "Resume should have closed the menu"
  ensure
    window&.close
  end

  # The key above Tab opens it too, which a Mac keyboard presses without fn.
  def test_the_key_above_tab_opens_the_menu
    window = open_window
    press_key(SDL::GRAVE)
    window.show(Array.new(240 * 160, 0), 240, 160)
    press_key(SDL::GRAVE)

    assert window.hold_while_paused
  ensure
    window&.close
  end

  # What the menu changes, the window does: here it is made twice the picture's size and quieter.
  def test_the_menu_changes_the_window
    window = open_window
    window.play_sound(Array.new(FRAME_SAMPLES, 0), RATE)
    press_key(SDL::MENU)
    window.show(Array.new(240 * 160, 0), 240, 160)
    # To Window, into Size, one bigger; back up to the bar, on to Sound, into Volume, one step down.
    %i[right down right up right down left].each { |key| press_key(SDL::MENU_KEYS.key(key)) }
    press_key(SDL::MENU)
    window.hold_while_paused

    assert_equal [480, 320], window.window_size
    assert_in_delta 0.9, window.speaker_volume, 0.001
  ensure
    window&.close
  end

  # A game whose variables a window reads, counting how often it is asked.
  class CountedVariables
    attr_reader :asked

    def initialize = @asked = 0

    def vars
      @asked += 1
      { "score" => 120, "lives" => 3 }
    end
  end

  # Developer, Game variables: the window reads the game's variables each time it draws while the
  # window of them is open, and never while it is shut. The keys that type a name are the window's
  # then, and do nothing else: P, the pause's key, types a P and pauses nothing.
  def test_game_variables_are_read_while_their_window_is_open_and_its_letters_are_the_windows
    window = open_window
    game = CountedVariables.new
    window.read_variables_from(game)
    window.show(Array.new(240 * 160, 0), 240, 160)
    assert_equal 0, game.asked, "a window that is shut reads nothing"

    press_key(SDL::MENU)
    window.show(Array.new(240 * 160, 0), 240, 160)
    %i[left down enter].each { |key| press_key(SDL::MENU_KEYS.key(key)) }
    window.hold_while_paused
    press_key(SDL::PAUSE)
    window.show(Array.new(240 * 160, 0), 240, 160)

    assert_operator game.asked, :>=, 1
    refute window.hold_while_paused, "the game plays on under the window, and P was typed into it"
  ensure
    window&.close
  end

  # Developer, Show frame time is a setting the settings file keeps.
  def test_show_frame_time_is_written_to_the_settings_file
    Dir.mktmpdir do |dir|
      path = File.join(dir, "settings.txt")
      window = open_window(settings_file: path)
      press_key(SDL::MENU)
      window.show(Array.new(240 * 160, 0), 240, 160)
      %i[left down down enter].each { |key| press_key(SDL::MENU_KEYS.key(key)) }
      press_key(SDL::MENU)
      window.hold_while_paused
      window.close

      assert_includes File.read(path), "frame_time = on\n"
    ensure
      window&.close
    end
  end

  # Quit in the menu stops the play.
  def test_quit_in_the_menu_stops_the_play
    window = open_window
    press_key(SDL::MENU)
    window.show(Array.new(240 * 160, 0), 240, 160)
    3.times { press_key(SDL::MENU_KEYS.key(:down)) }
    press_key(SDL::MENU_KEYS.key(:enter))
    window.hold_while_paused

    assert window.stop?
  ensure
    window&.close
  end

  # A gamepad works the menu: Back and Start pressed together open it, the D-pad moves, A does what
  # a line says. Here: into Game's lines, and Resume.
  def test_a_gamepad_opens_and_works_the_menu
    window = open_window
    press_pad(:back)
    press_pad(:start)
    window.show(Array.new(240 * 160, 0), 240, 160)
    press_pad(:dpad_down)
    press_pad(:a)

    assert window.hold_while_paused
    refute window.hold_while_paused, "Resume should have closed the menu"
  ensure
    window&.close
  end

  # The guide button opens it alone, and B closes it.
  def test_the_guide_button_opens_the_menu_and_b_closes_it
    window = open_window
    press_pad(:guide)
    window.show(Array.new(240 * 160, 0), 240, 160)
    press_pad(:b)

    assert window.hold_while_paused
    refute window.hold_while_paused
  ensure
    window&.close
  end

  # B closes the menu and leaves a pause from before it as it was; only Resume carries on. Still
  # paused, the window goes on waiting, and so reads the window being closed after B.
  def test_b_leaves_a_pause_from_before_the_menu
    window = open_window
    press_key(SDL::PAUSE)
    press_pad(:guide)
    window.show(Array.new(240 * 160, 0), 240, 160)
    press_pad(:b)
    push_event([SDL::EVENT_QUIT].pack("L"))

    assert window.hold_while_paused
    assert window.stop?, "B ended the pause from before the menu"
  ensure
    window&.close
  end

  # Back alone is the console's Select, and opens nothing.
  def test_back_alone_opens_no_menu
    window = open_window
    press_pad(:back)
    window.show(Array.new(240 * 160, 0), 240, 160)

    refute window.hold_while_paused
  ensure
    window&.close
  end

  # A game that says it has no menu has none: F1 does nothing.
  def test_a_window_with_no_menu_ignores_f1
    window = open_window(menu: false)
    press_key(SDL::MENU)
    window.show(Array.new(240 * 160, 0), 240, 160)

    refute window.hold_while_paused
  ensure
    window&.close
  end

  # Closing the window while the game is paused ends the pause and stops the play.
  def test_closing_a_paused_window_stops_the_play
    window = open_window
    press_key(SDL::PAUSE)
    window.show(Array.new(240 * 160, 0), 240, 160)
    push_event([SDL::EVENT_QUIT].pack("L"))

    assert window.hold_while_paused
    assert window.stop?
  ensure
    window&.close
  end

  # A window given a settings file opens as it says, and its keys are the file's: here a bigger
  # window, and Q to pause.
  def test_a_window_plays_as_its_settings_file_says
    Dir.mktmpdir do |dir|
      path = File.join(dir, "settings.txt")
      File.write(path, "scale = 2\nhotkey.pause = Q\n")
      window = open_window(settings_file: path)
      press_key(20) # Q
      window.show(Array.new(240 * 160, 0), 240, 160)
      press_key(20)

      assert_equal [480, 320], window.window_size
      assert window.hold_while_paused
    ensure
      window&.close
    end
  end

  # What the menu changes is written to the file, there for the next window, and the desktop build.
  def test_a_change_in_the_menu_is_written_to_the_settings_file
    Dir.mktmpdir do |dir|
      path = File.join(dir, "settings.txt")
      window = open_window(settings_file: path)
      press_key(SDL::MENU)
      window.show(Array.new(240 * 160, 0), 240, 160)
      %i[right right down left].each { |key| press_key(SDL::MENU_KEYS.key(key)) }
      press_key(SDL::MENU)
      window.hold_while_paused
      window.close

      assert_includes File.read(path), "volume = 90\n"
    end
  end

  # A key chosen in the menu works at once, is kept from the game until it comes up, and is written
  # to the file for the next play.
  def test_a_key_chosen_in_the_menu_is_that_button_and_is_written
    Dir.mktmpdir do |dir|
      path = File.join(dir, "settings.txt")
      window = open_window(settings_file: path)
      press_key(SDL::MENU)
      window.show(Array.new(240 * 160, 0), 240, 160)
      %i[right right right down enter].each { |key| press_key(SDL::MENU_KEYS.key(key)) }
      window.show(Array.new(240 * 160, 0), 240, 160)
      press_key(20) # Q
      window.show(Array.new(240 * 160, 0), 240, 160)
      press_key(SDL::MENU)
      window.hold_while_paused
      window.close

      assert_includes File.read(path), "key.a = Q\n"
    end
  end

  # A Genesis game's window has C in its Controls heading, after the D-pad, and a key chosen there
  # is C's, written to the file every console's window reads.
  def test_a_genesis_window_lists_c_and_a_key_chosen_for_it_is_written
    flunk "SDL3 is not installed: #{SDL::INSTALL_LINE}" unless SDL.available?
    Dir.mktmpdir do |dir|
      path = File.join(dir, "settings.txt")
      window = SDL.new(title: "TEST", settings_file: path, buttons: VBlank::Console::GENESIS.buttons)
      press_key(SDL::MENU)
      window.show(Array.new(240 * 160, 0), 240, 160)
      %i[right right right].each { |key| press_key(SDL::MENU_KEYS.key(key)) }
      10.times { press_key(SDL::MENU_KEYS.key(:down)) }
      press_key(SDL::MENU_KEYS.key(:enter))
      window.show(Array.new(240 * 160, 0), 240, 160)
      press_key(7) # D
      window.show(Array.new(240 * 160, 0), 240, 160)
      press_key(SDL::MENU)
      window.hold_while_paused
      window.close

      assert_includes File.read(path), "key.c = D\n"
    end
  end

  # In a game for two, player 2's Up is changed on the Player 2 page, moves player 2 at once, and is
  # there the next time. Player 2's old key then moves nobody.
  def test_player_twos_key_chosen_in_the_menu_moves_player_two_and_is_kept
    Dir.mktmpdir do |dir|
      path = File.join(dir, "settings.txt")
      window = open_two_player_window(settings_file: path)
      open_player_twos_page(window)
      tap(*[DOWN] * 7, ENTER) # Up
      show(window)
      tap(I_KEY)
      tap(SDL::MENU)
      window.hold_while_paused

      assert_equal %i[p2_up], held_with_key(window, I_KEY)
      assert_empty held_with_key(window, W_KEY)

      window.close
      window = open_two_player_window(settings_file: path)

      assert_equal %i[p2_up], held_with_key(window, I_KEY)
    ensure
      window&.close
    end
  end

  # Player 2's keys neither open the menu nor move in it.
  def test_player_twos_keys_do_nothing_in_the_menu
    window = open_two_player_window(settings_file: nil)
    tap(W_KEY, S_KEY)
    show(window)

    refute window.hold_while_paused

    tap(SDL::MENU)
    show(window)
    tap(D_KEY, D_KEY, S_KEY, S_KEY, H_KEY)
    show(window)
    tap(DOWN, ENTER) # Game's first line, Resume: the menu never left its first heading
    show(window)

    refute window.hold_while_paused
  ensure
    window&.close
  end

  # One gamepad and two people: its line gives it to player 2, and it is still player 2's the next
  # time. Player 2's gamepad does not work the menu.
  def test_a_gamepad_given_to_player_two_moves_player_two_and_is_kept
    Dir.mktmpdir do |dir|
      path = File.join(dir, "settings.txt")
      window = open_two_player_window(settings_file: path)
      with_virtual_pad(window) do |pad|
        assert_equal %i[up], held_with_pad(window, pad, :dpad_up)

        open_controls_list(window)
        tap(DOWN, DOWN, ENTER) # past the two players, to the gamepad's line
        show(window)
        tap(SDL::MENU)
        window.hold_while_paused

        assert_equal %i[p2_up], held_with_pad(window, pad, :dpad_up)

        press_virtual_pad(window, pad, :guide)

        refute window.hold_while_paused, "player 2's gamepad opened the menu"
      end
      window.close
      window = open_two_player_window(settings_file: path)
      with_virtual_pad(window) do |pad|
        assert_equal %i[p2_up], held_with_pad(window, pad, :dpad_up)
      end
    ensure
      window&.close
    end
  end

  # On a player's page Escape goes back to the list, where it stops the play as it does anywhere;
  # a hotkey and F1 do what they do anywhere.
  def test_escape_on_a_players_page_goes_back_to_the_list
    window = open_reading_window(settings_file: nil)
    window.seat_players(2)
    open_player_twos_page(window)
    tap(M_KEY)
    show(window)
    assert window.muted?

    tap(SDL::ESCAPE)
    show(window)
    refute window.stop?
    assert_includes window.menu_words, "Player 2 >"

    tap(ENTER, SDL::MENU)
    show(window)
    refute window.menu_open?

    open_controls_list(window)
    tap(SDL::ESCAPE)
    show(window)
    assert window.stop?
  ensure
    window&.close
  end

  # Escape while a key is being chosen gives up the choice and keeps the window open; pressed again,
  # with nothing being chosen, it stops the play.
  def test_escape_gives_up_choosing_a_key_without_stopping_the_play
    window = open_window
    press_key(SDL::MENU)
    window.show(Array.new(240 * 160, 0), 240, 160)
    %i[right right right down enter].each { |key| press_key(SDL::MENU_KEYS.key(key)) }
    window.show(Array.new(240 * 160, 0), 240, 160)
    press_key(SDL::ESCAPE)
    window.show(Array.new(240 * 160, 0), 240, 160)

    refute window.stop?

    press_key(SDL::ESCAPE, down: false)
    press_key(SDL::ESCAPE)
    window.show(Array.new(240 * 160, 0), 240, 160)

    assert window.stop?
  ensure
    window&.close
  end

  # A folder named for the play (--config-dir) holds the settings folders, the same ones as the
  # desktop build's, and is made if it is not there.
  def test_a_config_dir_holds_the_settings_files
    Dir.mktmpdir do |dir|
      shared = File.join(dir, "new", "(all games)", "settings.txt")
      window = SDL.new(title: "TEST", scale: 1, settings_file: :usual, config_dir: File.join(dir, "new"))
      press_key(SDL::MENU)
      window.show(Array.new(240 * 160, 0), 240, 160)
      %i[right right down left].each { |key| press_key(SDL::MENU_KEYS.key(key)) }
      press_key(SDL::MENU)
      window.hold_while_paused
      window.close

      assert_includes File.read(shared), "volume = 90\n"
    end
  end

  # A size asked for on the command line is for this play: a change in the menu to something else
  # writes that change, and leaves the size the file keeps alone.
  def test_a_size_asked_for_is_not_written_to_the_settings_file
    Dir.mktmpdir do |dir|
      path = File.join(dir, "settings.txt")
      window = SDL.new(title: "TEST", scale: 2, settings_file: path)
      press_key(SDL::MENU)
      window.show(Array.new(240 * 160, 0), 240, 160)
      %i[right right down left].each { |key| press_key(SDL::MENU_KEYS.key(key)) }
      press_key(SDL::MENU)
      window.hold_while_paused
      window.close

      assert_includes File.read(path), "volume = 90\n"
      assert_includes File.read(path), "scale = 3\n"
    end
  end

  # Why a play ended is told in a box over the last picture, and the window waits there until a
  # console button answers it (X, the A button's key to begin with) or the window is closed. On SDL's
  # stand-in display nobody can see the box, so telling why the play ended waits for nothing there.
  # The timeouts only catch a hang.
  def test_why_the_play_ended_waits_in_a_box_until_answered
    window = open_window
    window.show(Array.new(240 * 160, 0x001F), 240, 160)
    told = Timeout.timeout(10) { window.tell_why_play_ended(VBlank::IR::ProgramError.new("list :q is full")) }
    assert_nil told, "nobody can see this window, so nothing is waited for"

    press_key(27)
    Timeout.timeout(10) { window.tell_until_answered("The game went wrong.", title: "The game stopped") }
    refute window.stop?, "a button answers the box and closes nothing"

    push_event([SDL::EVENT_QUIT].pack("L"))
    Timeout.timeout(10) { window.tell_until_answered("The game went wrong.", title: "The game stopped") }
    assert window.stop?, "closing the window ends the wait too"
  ensure
    window&.close
  end

  # A line about the match goes after the window's own title, the caption it opened with, and over the
  # picture, where a player in fullscreen sees it. A second line takes the first's place, and after
  # NOTICE_SECONDS the window says only its own title again.
  def test_a_notice_is_shown_in_the_title_and_over_the_picture_for_a_while
    flunk "SDL3 is not installed: #{SDL::INSTALL_LINE}" unless SDL.available?
    window = SDL.new(title: "TEST", caption: "TEST (watched)", scale: 1)
    clock = window.now
    window.define_singleton_method(:now) { clock }

    window.notice("Player 2 left the match.")
    window.show(Array.new(240 * 160, 0), 240, 160)
    assert_equal "TEST (watched) - Player 2 left the match.", window.window_title
    assert_equal "Player 2 left the match.", window.notice_shown

    window.notice("Player 3 left the match.")
    assert_equal "TEST (watched) - Player 3 left the match.", window.window_title

    clock += SDL::NOTICE_SECONDS
    window.show(Array.new(240 * 160, 0), 240, 160)
    assert_nil window.notice_shown
    assert_equal "TEST (watched)", window.window_title
  ensure
    window&.close
  end

  # A play told how many pictures to show ends after them even with the menu left open: a picture drawn
  # while the game is held counts. The timeout only catches a hang.
  def test_a_play_with_a_picture_limit_ends_with_the_menu_left_open
    window = open_window
    window.picture_limit = 5
    press_key(SDL::MENU)
    window.show(Array.new(240 * 160, 0), 240, 160)

    assert Timeout.timeout(10) { window.hold_while_paused }
    assert window.stop?
  ensure
    window&.close
  end

  # A match chosen in the menu ends the play, so the window can start the game again as the match,
  # and is handed over once.
  def test_a_match_chosen_in_the_menu_stops_the_play_and_is_handed_over_once
    window = open_window
    window.offer_match(4)
    [SDL::MENU, SDL::KEY_CODES[:right], SDL::KEY_CODES[:down], SDL::KEY_CODES[:down], SDL::KEY_CODES[:enter]].each do |key|
      press_key(key)
      press_key(key, down: false)
    end
    window.show(Array.new(240 * 160, 0), 240, 160)

    assert window.stop?
    assert_equal VBlank::Live::WindowMenu::MatchRequest.new(does: :host, text: nil, players: 2), window.take_match_request
    refute window.stop?
  ensure
    window&.close
  end

  # Escape stops the play, and a waiting match chosen in the menu takes it back (#take_escape) so the
  # game plays on; a window closed is closed whatever was pressed before.
  def test_escape_can_be_taken_back_and_a_closed_window_cannot
    window = open_window
    press_key(SDL::ESCAPE)
    window.show(Array.new(240 * 160, 0), 240, 160)
    assert window.stop?
    assert window.take_escape
    refute window.stop?

    press_key(SDL::ESCAPE)
    push_event([SDL::EVENT_QUIT].pack("L"))
    window.show(Array.new(240 * 160, 0), 240, 160)
    refute window.take_escape
    assert window.stop?
  ensure
    window&.close
  end

  # Escape while an address is typed gives up the typing, not the play; the letters typed are the
  # menu's, never the game's.
  def test_escape_while_typing_an_address_gives_up_the_typing
    window = open_window
    window.offer_match(4)
    [SDL::MENU, SDL::KEY_CODES[:right], *[SDL::KEY_CODES[:down]] * 4, SDL::KEY_CODES[:enter], 4].each do |key|
      press_key(key)
      press_key(key, down: false) unless key == 4
    end
    window.show(Array.new(240 * 160, 0), 240, 160)
    assert_empty window.held_buttons(1), "the letter typed is not the game's"

    press_key(SDL::ESCAPE)
    window.show(Array.new(240 * 160, 0), 240, 160)

    refute window.stop?
    assert_nil window.take_match_request
  ensure
    window&.close
  end

  # A box too big for the window makes the window bigger, a whole number of times the picture, as the
  # desktop build's does: a Color game's window at the least scale is its 160 by 144 screen, too small
  # for what is wrong with a settings file. Answered, the window goes back to the player's size.
  def test_a_box_too_big_for_the_window_makes_the_window_bigger
    flunk "SDL3 is not installed: #{SDL::INSTALL_LINE}" unless SDL.available?
    Dir.mktmpdir do |dir|
      path = File.join(dir, "settings.txt")
      File.write(path, "scale = 1\nvolume = loud\nkey.a = Nonesuch\n")
      window = SDL.new(title: "TEST", width: 160, height: 144, settings_file: path)
      window.show(Array.new(160 * 144, 0), 160, 144)
      wide, high = window.window_size

      assert_operator wide, :>, 160, "the window grew for the box"
      assert_equal [wide / 160, 0, 0], [high / 144, wide % 160, high % 144], "a whole number of times the screen"
      press_key(27) # X, the A button's key to begin with, answers the box
      window.show(Array.new(160 * 144, 0), 160, 144)
      assert_equal [160, 144], window.window_size
    ensure
      window&.close
    end
  end

  # What a settings file says that cannot be used is kept for the window's player to be told.
  def test_a_settings_file_that_cannot_all_be_used_says_what
    Dir.mktmpdir do |dir|
      path = File.join(dir, "settings.txt")
      File.write(path, "volume = loud\n")
      window = open_window(settings_file: path)

      assert_match(/Line 1: volume is a whole number/, window.settings_problems.join("\n"))
    ensure
      window&.close
    end
  end

  # A gamepad's buttons are the console's in its own layout, as the desktop build sets them to begin
  # with: A on the right, B below it, and the D-pad the directions.
  def test_a_gamepads_buttons_are_the_consoles
    held = SDL.pad_buttons(down: [SDL::PAD_EAST, SDL::PAD_SOUTH, SDL::PAD_DPAD_UP, SDL::PAD_START], stick_x: 0, stick_y: 0)

    assert_equal %i[a b up start].sort, held.sort
  end

  # The left stick moves too, once it is pushed past a little way from the middle, so a stick that
  # rests slightly off centre moves nothing.
  def test_the_left_stick_moves_past_its_dead_zone
    resting = SDL.pad_buttons(down: [], stick_x: 4000, stick_y: -4000)
    pushed = SDL.pad_buttons(down: [], stick_x: 30_000, stick_y: -30_000)

    assert_empty resting
    assert_equal %i[right up].sort, pushed.sort
  end

  # A picture of a size the window was not opened for is refused in words, never read past.
  def test_a_picture_of_another_size_is_refused
    window = open_window

    error = assert_raises(ArgumentError) { window.show(Array.new(160 * 144, 0), 160, 144) }
    assert_match(/240x160 picture/, error.message)
  ensure
    window&.close
  end

  # A game of big pixels hands the window its small picture, and the window opens as big as the
  # console's whole screen would at that scale: each of the picture's pixels a square of four.
  def test_a_picture_of_big_pixels_opens_the_window_the_consoles_size
    flunk "SDL3 is not installed: #{SDL::INSTALL_LINE}" unless SDL.available?
    window = SDL.new(title: "TEST", scale: 2, width: 120, height: 80, pixel_size: 2)
    window.show(Array.new(120 * 80, 0), 120, 80)

    assert_equal [480, 320], window.window_size
  ensure
    window&.close
  end

  # A window opened before its game is built (vblank run opens it at the console's size while a
  # helper builds the game) takes the game's picture once it is known: words while it waits, then
  # the game's size, at the scale it was opened at, and a picture of the old size is refused.
  def test_a_window_waits_in_words_then_fits_the_game
    flunk "SDL3 is not installed: #{SDL::INSTALL_LINE}" unless SDL.available?
    window = SDL.new(title: "TEST", scale: 2, width: 240, height: 160)
    window.show_waiting(["Building TEST", "Checking for mistakes  3/9"])
    problems = window.fit_game(width: 160, height: 144, pixel_size: 1)
    window.show(Array.new(160 * 144, 0), 160, 144)

    assert_nil problems
    assert_equal [320, 288], window.window_size
    assert_raises(ArgumentError) { window.show(Array.new(240 * 160, 0), 240, 160) }
  ensure
    window&.close
  end

  # The menu's size of a window of big pixels is the console's whole screen times the scale, as for
  # any game.
  def test_the_menu_sizes_a_window_of_big_pixels_as_the_consoles_screen
    flunk "SDL3 is not installed: #{SDL::INSTALL_LINE}" unless SDL.available?
    window = SDL.new(title: "TEST", scale: 1, width: 120, height: 80, pixel_size: 2)
    press_key(SDL::MENU)
    window.show(Array.new(120 * 80, 0), 120, 80)
    %i[right down right].each { |key| press_key(SDL::MENU_KEYS.key(key)) }
    press_key(SDL::MENU)
    window.hold_while_paused

    assert_equal [480, 320], window.window_size
  ensure
    window&.close
  end

  # A device keeps the console's time on the machine's own clock.
  def test_the_window_waits_on_the_machines_clock
    window = open_window
    start = window.now
    window.wait_until(start + 0.02)

    assert_operator window.now - start, :>=, 0.02
  ensure
    window&.close
  end

  # SDL3 somewhere it is not is said in plain words, naming where it looked and what to install.
  def test_sdl3_not_found_says_what_to_install
    error = assert_raises(SDL::Missing) { SDL.new(title: "TEST", scale: 1, library: "/nowhere/libSDL3.dylib") }

    assert_match(%r{cannot open SDL3 at /nowhere/libSDL3.dylib}, error.message)
    assert_match(/brew install sdl3/, error.message) unless Gem.win_platform?
  end

  # Windows is told its own way to install SDL3 and looks for SDL3.dll, never a Mac or Linux file.
  def test_windows_is_told_its_own_way_to_install_sdl3
    assert_match(/mingw-w64-ucrt-x86_64-sdl3/, SDL.install_line(windows: true))
    assert_match(/SDL3\.dll/, SDL.install_line(windows: true))
    refute_match(/brew/, SDL.install_line(windows: true))
    assert_equal "SDL3.dll", SDL.libraries(windows: true).first
    assert(SDL.libraries(windows: true).all? { |name| name.end_with?("SDL3.dll") })
    refute_includes SDL.libraries(windows: false), "SDL3.dll"
  end

  # F8 records, in a window that keeps a folder for the game: a recording starts at the next frame
  # boundary, into the folder's recordings.
  def test_f8_starts_and_stops_a_recording_in_the_games_folder
    name = "vblank-test-recordings #{Process.pid}"
    window = open_window(state_folder_name: name)
    recorder = window.input_recorder
    recorder.begin_play(Rational(1, 60))
    refute recorder.recording?

    press_key(65)
    window.show(Array.new(240 * 160, 0), 240, 160)
    assert recorder.recording?
    recorder.boundary(state_loaded: false) { "state\n" }
    assert_equal File.join(window.folder_for(name), "recordings"), File.dirname(recorder.path)

    press_key(65)
    window.show(Array.new(240 * 160, 0), 240, 160)
    refute recorder.recording?
  ensure
    FileUtils.rm_rf(window.folder_for(name)) if window
    window&.close
  end

  def test_a_window_with_no_folder_for_the_game_records_nothing
    window = open_window
    press_key(65)
    window.show(Array.new(240 * 160, 0), 240, 160)

    assert_nil window.input_recorder
  ensure
    window&.close
  end

  def test_a_window_records_only_between_offer_and_withdraw
    name = "vblank-test-recordings #{Process.pid}"
    window = open_window
    assert window.offer_states(name)
    recorder = window.input_recorder
    recorder.begin_play(Rational(1, 60))
    press_key(65)
    window.show(Array.new(240 * 160, 0), 240, 160)
    recorder.boundary(state_loaded: false) { "state\n" }

    window.withdraw_states
    assert_nil window.input_recorder
    refute recorder.recording?
    assert_predicate VBlank::Live::InputRecording.read(recorder.path), :complete?
  ensure
    FileUtils.rm_rf(window.folder_for(name)) if window
    window&.close
  end

  # --- the recordings screen ---

  RUBY = RbConfig.ruby # read at load: a Ractor cannot read it

  StandInGame = Data.define(:source, :handed_file, :build_digest) do
    def vars = {}
    def source_digest = Digest::SHA256.hexdigest(source)
    def handed_digest = handed_file && Digest::SHA256.hexdigest(handed_file)
    def recorded_source = source
  end

  # A video being made, ended as soon as it is looked at once +outcome+ is set.
  class StandInJob
    attr_accessor :outcome
    attr_reader :frames, :frames_done, :cancelled

    def finished? = !outcome.nil?
    def wait = outcome
    def cancel = @cancelled = true
  end

  # A window whose videos are stand-ins and whose folder opening is only noted, with a system that
  # ties a child window to it when +tied+, which SDL's stand-in display cannot, and a window of
  # +density+ pixels a point.
  class RecordingSDL < SDL
    attr_accessor :tied, :density, :job
    attr_reader :started, :urls, :corner_pixel

    private

    def make_modal(_child) = !!tied
    def window_density(window) = density || super

    def open_url(url)
      (@urls ||= []) << url
      true
    end

    def start_video(path, source, data_pack, kept)
      (@started ||= []) << [path, source, data_pack, kept]
      @job = StandInJob.new
    end

    # Notes the colour near the bottom right corner of what is about to be put up.
    def present_recordings(renderer)
      sdl = SDL.binding_for(nil)
      surface = sdl.SDL_RenderReadPixels(renderer, nil)
      rgb = sdl.SDL_ConvertSurface(surface, PIXELFORMAT_RGB24)
      width, height, pitch = rgb[8, 12].unpack("l3")
      pixels = Fiddle::Pointer.new(rgb[24, 8].unpack1("J"))
      @corner_pixel = pixels[((height - 40) * pitch) + ((width - 40) * 3), 3].unpack("C3")
      sdl.SDL_DestroySurface(rgb)
      sdl.SDL_DestroySurface(surface)
      super
    end
  end

  PIXELFORMAT_RGB24 = 0x17101803
  F8 = 65
  F11 = 68
  H_KEY = 11
  I_KEY = 12
  W_KEY = 26
  X_KEY = 27
  M_KEY = 16
  D_KEY = 7
  S_KEY = 22
  W_KEY = 26
  RIGHT_KEY = 79
  TAB = 43
  LEFT = 80
  DOWN = 81
  ENTER = 40
  A_KEY = 27

  # SDL's binding with what only these tests ask of it.
  private def sdl_for_tests
    sdl = SDL.binding_for(nil)
    return sdl if sdl.respond_to?(:SDL_RenderReadPixels)

    sdl.module_eval do
      extern "void* SDL_RenderReadPixels(void*, void*)"
      extern "void* SDL_ConvertSurface(void*, unsigned int)"
      extern "void SDL_DestroySurface(void*)"
      extern "void* SDL_GetWindows(void*)"
      extern "unsigned int SDL_AttachVirtualJoystick(void*)"
      extern "int SDL_DetachVirtualJoystick(unsigned int)"
      extern "void* SDL_OpenJoystick(unsigned int)"
      extern "void SDL_CloseJoystick(void*)"
      extern "int SDL_SetJoystickVirtualButton(void*, int, int)"
    end
    sdl
  end

  # A window told its game seats two, as the session tells it before the first pass.
  # In a match over a network the machine is one player, so every gamepad on it is that player,
  # whatever it is numbered or given, and each of them works the menu.
  def test_in_a_match_every_gamepad_is_the_machines_one_player
    window = open_reading_window(settings_file: nil)
    window.in_match = true
    window.seat_players(2)
    with_virtual_pad(window) do |first|
      with_virtual_pad(window) do |second|
        with_virtual_pad(window) do |third|
          [first, second, third].each { |pad| assert_equal %i[a], held_with_pad(window, pad, :a) }
          press_virtual_pad(window, third, :guide)
          assert window.menu_open?
          tap(*[RIGHT_KEY] * 3)
          show(window)
          assert_includes window.menu_words, "Player 1"
          refute_includes window.menu_words, "Gamepad 1"
        end
      end
    end
  ensure
    window&.close
  end

  # The problems found when the game's seats are read are said over the picture, and player 2's
  # keys and gamepad leave them there; player 1's answer them.
  def test_a_clash_between_two_players_keys_is_told_and_only_player_one_answers_it
    Dir.mktmpdir do |dir|
      path = File.join(dir, "settings.txt")
      File.write(path, "key.p1.up = I\nkey.p2.up = I\n")
      window = open_reading_window(settings_file: path)
      window.seat_players(2)
      assert_includes window.menu_words, "player 1's Up and player"

      tap(W_KEY, H_KEY)
      show(window)
      with_virtual_pad(window) do |_first|
        with_virtual_pad(window) do |second|
          held_with_pad(window, second, :a)
          assert window.told?, "player 2's key or gamepad answered the box"
        end
      end
      tap(X_KEY)
      show(window)
      refute window.told?
    ensure
      window&.close
    end
  end

  # A window whose menu a test can read: what it writes, and whether it is open or has something
  # to tell.
  class ReadingSDL < SDL
    def menu_words
      @menu.drawing(width: 720, height: 480, density: 1).grep(VBlank::Live::WindowMenu::Words).map(&:text).join(" ")
    end

    def menu_open? = @menu.open?
    def muted? = @menu.settings.muted
    def told? = @menu.messages_shown?
  end

  private def open_reading_window(settings_file:)
    flunk "SDL3 is not installed: #{SDL::INSTALL_LINE}" unless SDL.available?

    ReadingSDL.new(title: "TEST", scale: (1 unless settings_file), settings_file: settings_file)
  end

  private def open_two_player_window(settings_file:)
    window = open_window(settings_file: settings_file)
    window.seat_players(2)
    window
  end

  private def open_player_twos_page(window)
    open_controls_list(window)
    tap(DOWN, ENTER)
  end

  # The menu opened on Controls, its first line chosen: in a game for two, Player 1.
  private def open_controls_list(window)
    tap(SDL::MENU)
    show(window)
    tap(*[RIGHT_KEY] * 3, DOWN)
  end

  # The buttons held with the key down, as SDL's own record of the keyboard has it.
  private def held_with_key(window, scancode)
    keys = SDL.binding_for(nil).SDL_GetKeyboardState(nil)
    keys[scancode] = 1
    window.held_buttons(1)
  ensure
    keys[scancode] = 0 if keys
  end

  # A gamepad SDL makes up, plugged in while the block runs, which the window opens as it would a
  # real one. Gives the block SDL's handle for pressing its buttons.
  private def with_virtual_pad(window)
    sdl = sdl_for_tests
    description = Fiddle::Pointer.malloc(VIRTUAL_PAD_BYTES, Fiddle::RUBY_FREE)
    description[0, VIRTUAL_PAD_BYTES] = virtual_pad_description
    id = sdl.SDL_AttachVirtualJoystick(description)
    pad = sdl.SDL_OpenJoystick(id)
    show(window)
    yield pad
  ensure
    sdl.SDL_CloseJoystick(pad) if pad
    sdl.SDL_DetachVirtualJoystick(id) if id
    show(window)
  end

  VIRTUAL_PAD_BYTES = 136 # SDL_VirtualJoystickDesc on a 64-bit machine, which it takes as its version

  # SDL_VirtualJoystickDesc of a gamepad with every button and six axes: its version, type
  # (gamepad), no vendor or product, six axes, fifteen buttons, and which of each it has.
  private def virtual_pad_description
    fields = [VIRTUAL_PAD_BYTES, 1, 0, 0, 0, 6, 15, 0, 0, 0, 0, 0, 0, 0x7FFF, 0x3F].pack("L S12 L2")
    fields.ljust(VIRTUAL_PAD_BYTES, "\0".b)
  end

  # SDL reads the made-up pad on the poll after the one that empties its queue of events, so the
  # window is shown twice.
  private def press_virtual_pad(window, pad, button, down: true)
    sdl_for_tests.SDL_SetJoystickVirtualButton(pad, SDL::PAD_CODES.fetch(button), down ? 1 : 0)
    2.times { show(window) }
  end

  private def held_with_pad(window, pad, button)
    press_virtual_pad(window, pad, button)
    held = window.held_buttons(1)
    press_virtual_pad(window, pad, button, down: false)
    held
  end

  private def windows_up
    count = Fiddle::Pointer.malloc(4, Fiddle::RUBY_FREE)
    list = sdl_for_tests.SDL_GetWindows(count)
    SDL.binding_for(nil).SDL_free(list)
    count[0, 4].unpack1("l")
  end

  # A window with a folder of recordings of its own, holding one for each of +names+, and a game.
  private def with_recordings_window(*names, tied: false)
    flunk "SDL3 is not installed: #{SDL::INSTALL_LINE}" unless SDL.available?

    sdl_for_tests
    folder_name = "vblank-test-recordings-#{Process.pid}-#{object_id}"
    window = RecordingSDL.new(title: "TEST", scale: 1, settings_file: nil, state_folder_name: folder_name)
    window.tied = tied
    window.read_variables_from(StandInGame.new(source: "the game", handed_file: "PACK", build_digest: "aaaa"))
    FileUtils.rm_rf(window.input_recorder.folder)
    FileUtils.mkdir_p(window.input_recorder.folder)
    names.each { |name| write_recording(window, name) }
    yield window
  ensure
    FileUtils.rm_rf(window.folder_for(folder_name)) if window
    window&.close
  end

  # A window that makes real videos, with an empty folder of recordings.
  private def with_real_recordings_window
    flunk "SDL3 is not installed: #{SDL::INSTALL_LINE}" unless SDL.available?

    folder_name = "vblank-test-real-recordings-#{Process.pid}-#{object_id}"
    window = SDL.new(title: "TEST", scale: 1, settings_file: nil, state_folder_name: folder_name)
    FileUtils.rm_rf(window.input_recorder.folder)
    yield window
  ensure
    FileUtils.rm_rf(window.folder_for(folder_name)) if window
    window&.close
  end

  private def write_recording(window, name)
    File.write(File.join(window.input_recorder.folder, "#{name}.recording"),
               "vblank-recording 1\ntitle T\nmade #{name[0, 10]} 10:00:00\nrate 60 1\nstate 2\nvblank-state 1\n" \
               "build gba aaaa\n60 0\nend\n")
  end

  NEWER = "2026-12-27 10-00-01"
  OLDER = "2026-12-27 10-00-00"

  private def show(window) = window.show([0] * (240 * 160), 240, 160)

  # Each key down and up again.
  private def tap(*scancodes)
    scancodes.each do |scancode|
      press_key(scancode)
      press_key(scancode, down: false)
    end
  end

  private def open_recordings(window)
    tap(SDL::MENU, LEFT, LEFT, DOWN, DOWN, ENTER)
    show(window)
  end

  private def failed_outcome = VBlank::Live::VideoJob::Outcome.new(state: :failed, words: "No room.")

  # SDL told a key went down in the window numbered +id+.
  private def press_key_in(id, scancode)
    event = "\0".b * SDL::EVENT_BYTES
    event[0, 4] = [SDL::EVENT_KEY_DOWN].pack("L")
    event[16, 4] = [id].pack("L")
    event[SDL::KEY_SCANCODE_AT, 4] = [scancode].pack("L")
    event[SDL::KEY_DOWN_AT] = "\1"
    push_event(event)
  end

  # SDL told a key held down was heard again.
  private def repeat_key(scancode)
    event = "\0".b * SDL::EVENT_BYTES
    event[0, 4] = [SDL::EVENT_KEY_DOWN].pack("L")
    event[SDL::KEY_SCANCODE_AT, 4] = [scancode].pack("L")
    event[SDL::KEY_DOWN_AT] = "\1"
    event[SDL::KEY_REPEAT_AT] = "\1"
    push_event(event)
  end

  private def close_window_numbered(id)
    event = "\0".b * SDL::EVENT_BYTES
    event[0, 4] = [SDL::EVENT_WINDOW_CLOSE_REQUESTED].pack("L")
    event[16, 4] = [id].pack("L")
    push_event(event)
  end

  # SDL told a mouse's button went down at +x+, +y+ in points.
  private def click_at(x, y, button: 1)
    event = "\0".b * SDL::EVENT_BYTES
    event[0, 4] = [SDL::EVENT_MOUSE_BUTTON_DOWN].pack("L")
    event[24] = [button].pack("C")
    event[28, 8] = [x, y].pack("e2")
    push_event(event)
  end

  # SDL told the wheel turned, +up+ being how far up.
  private def turn_wheel(up)
    event = "\0".b * SDL::EVENT_BYTES
    event[0, 4] = [SDL::EVENT_MOUSE_WHEEL].pack("L")
    event[28, 4] = [up].pack("e")
    push_event(event)
  end

  def test_show_recordings_draws_the_screen_over_the_game_where_no_window_can_be_tied
    with_recordings_window do |window|
      open_recordings(window)

      assert_predicate window, :recordings_open?
      assert_nil window.recordings_window_id
      tap(SDL::ESCAPE)
      show(window)

      refute_predicate window, :recordings_open?
      refute_predicate window, :stop?
    end
  end

  def test_the_screen_has_a_window_of_its_own_whose_keys_and_close_button_are_its_alone
    with_recordings_window(tied: true) do |window|
      open_recordings(window)
      id = window.recordings_window_id

      refute_nil id
      tap(SDL::ESCAPE) # in the game's window, behind the screen
      show(window)

      assert_predicate window, :recordings_open?
      refute_predicate window, :stop?
      press_key_in(id, SDL::ESCAPE)
      show(window)

      refute_predicate window, :recordings_open?
      assert_nil window.recordings_window_id
      refute_predicate window, :stop?
    end
  end

  def test_the_screen_is_drawn_in_its_own_window
    with_recordings_window(tied: true) do |window|
      open_recordings(window)
      show(window)

      assert_equal [720, 480], window.recordings_screen.drawn_size
      assert_equal VBlank::Live::RecordingsScreen::BACKGROUND.first(3), window.corner_pixel
    end
  end

  def test_the_screens_window_is_destroyed_as_it_shuts
    with_recordings_window(tied: true) do |window|
      assert_equal 1, windows_up
      open_recordings(window)
      assert_equal 2, windows_up
      press_key_in(window.recordings_window_id, SDL::ESCAPE)
      show(window)

      assert_equal 1, windows_up
    end
  end

  def test_closing_the_screens_window_leaves_the_game_playing
    with_recordings_window(tied: true) do |window|
      open_recordings(window)

      close_window_numbered(window.recordings_window_id)
      show(window)

      refute_predicate window, :recordings_open?
      refute_predicate window, :stop?
      tap(ENTER) # the menu is still at Show recordings
      show(window)
      assert_predicate window, :recordings_open?
      close_window_numbered(0)
      show(window)

      assert_predicate window, :stop?
    end
  end

  def test_fullscreen_opens_no_second_window
    with_recordings_window(tied: true) do |window|
      tap(F11)
      open_recordings(window)

      assert_predicate window, :recordings_open?
      assert_nil window.recordings_window_id
    end
  end

  def test_a_key_pressed_in_the_screen_does_not_reach_the_game
    with_recordings_window do |window|
      state = SDL.binding_for(nil).SDL_GetKeyboardState(nil)
      state[A_KEY] = 1
      assert_includes window.held_buttons(1), :a
      open_recordings(window)
      press_key(A_KEY)
      show(window)
      state[A_KEY] = 1 # SDL reads the keyboard again as it reads its events

      refute_includes window.held_buttons(1), :a
    ensure
      state[A_KEY] = 0 if state
    end
  end

  def test_a_gamepad_button_pressed_in_the_screen_does_not_reach_the_game
    with_recordings_window do |window|
      open_recordings(window)

      press_pad(:start)
      show(window)

      assert window.pad_button_kept?(SDL::PAD_CODES.fetch(:start))
    end
  end

  def test_a_gamepads_a_makes_the_video_and_b_shuts_the_screen
    with_recordings_window(NEWER) do |window|
      open_recordings(window)

      press_pad(:a)
      show(window)
      assert_equal 1, window.started.to_a.size
      press_pad(:b)
      show(window)

      refute_predicate window, :recordings_open?
    end
  end

  def test_the_d_pad_moves_the_choice
    with_recordings_window(NEWER, OLDER) do |window|
      open_recordings(window)

      press_pad(:dpad_down)
      show(window)

      assert_includes window.recordings_screen.chosen_path, OLDER
    end
  end

  def test_the_wheel_turned_down_moves_down_the_list
    with_recordings_window(*Array.new(40) { |at| format("2026-12-27 10-00-%02d", at) }) do |window|
      open_recordings(window)
      assert_includes window.recordings_screen.chosen_path, "10-00-39"

      turn_wheel(-1.0)
      show(window)

      assert_includes window.recordings_screen.chosen_path, "10-00-38"
    end
  end

  def test_a_click_is_where_it_is_in_the_windows_pixels
    with_recordings_window do |window|
      window.density = 2.0
      open_recordings(window)

      click_at(115, 5) # in points: Back, at the right of 240 pixels, is half as far across
      show(window)

      refute_predicate window, :recordings_open?
    end
  end

  def test_only_the_main_button_of_the_mouse_clicks
    with_recordings_window do |window|
      open_recordings(window)

      click_at(window.window_size.first - 5, 5, button: 3)
      show(window)
      assert_predicate window, :recordings_open?
      click_at(window.window_size.first - 5, 5)
      show(window)

      refute_predicate window, :recordings_open?
    end
  end

  def test_the_job_is_handed_the_games_ruby_and_its_data_pack
    with_recordings_window(NEWER) do |window|
      open_recordings(window)

      tap(ENTER)
      show(window)

      path, source, pack, = window.started.fetch(0)
      assert_includes path, NEWER
      assert_equal ["the game", "PACK"], [source, pack]
    end
  end

  EARLIER = "b" * 64

  OLD_GAME = "the old game"
  OLD_GAME_SHA = Digest::SHA256.hexdigest(OLD_GAME)

  private def write_earlier_recording(window, name, data: nil, game: OLD_GAME_SHA)
    File.write(File.join(window.input_recorder.folder, "#{name}.recording"),
               "vblank-recording 1\ntitle T\nmade #{name[0, 10]} 10:00:00\nrate 60 1\n#{"data #{data}\n" if data}" \
               "game #{game}\nstate 2\nvblank-state 1\nbuild gba #{EARLIER}\n60 0\nend\n")
  end

  def test_the_job_is_handed_the_kept_game_of_an_earlier_build
    with_recordings_window do |window|
      write_earlier_recording(window, NEWER)
      VBlank::Live::KeptGames.keep(window.input_recorder.folder, OLD_GAME_SHA, OLD_GAME)
      open_recordings(window)

      tap(ENTER)
      show(window)

      _, source, _, kept = window.started.fetch(0)
      assert_equal ["the old game", true], [source, kept]
    end
  end

  def test_a_damaged_kept_game_is_told_and_no_job_starts
    with_recordings_window do |window|
      write_earlier_recording(window, NEWER)
      File.write(File.join(window.input_recorder.folder, "#{OLD_GAME_SHA}.game.rb"), "cut")
      open_recordings(window)

      tap(ENTER)
      show(window)

      assert_match(/is damaged, so no video/, window.recordings_screen.dialog_text)
      assert_nil window.started
    end
  end

  def test_a_recording_whose_data_pack_has_changed_is_refused
    with_recordings_window do |window|
      write_earlier_recording(window, NEWER, data: "c" * 64)
      VBlank::Live::KeptGames.keep(window.input_recorder.folder, OLD_GAME_SHA, OLD_GAME)
      open_recordings(window)

      tap(ENTER)
      show(window)

      assert_match(/data pack has changed/, window.recordings_screen.dialog_text)
      assert_nil window.started
    end
  end

  # The job itself, not the stand-in: a kept game that cannot be played is told as one.
  def test_the_video_of_a_kept_game_that_cannot_be_played_is_told_as_one
    begin
      VBlank::Live::RecordingVideo.find_ffmpeg
    rescue VBlank::Live::RecordingVideo::Failed => e
      skip_for_machine e.message
    end
    with_real_recordings_window do |window|
      FileUtils.mkdir_p(window.input_recorder.folder)
      window.read_variables_from(StandInGame.new(source: "the game", handed_file: nil, build_digest: "aaaa"))
      broken = "def broken(\n"
      write_earlier_recording(window, NEWER, game: Digest::SHA256.hexdigest(broken))
      VBlank::Live::KeptGames.keep(window.input_recorder.folder, Digest::SHA256.hexdigest(broken), broken)
      open_recordings(window)
      tap(ENTER)

      # The guard only catches a job that never ends.
      Timeout.timeout(60) do
        show(window) until window.recordings_screen.dialog_text
      end

      assert_match(/was kept, but this version of VBlank cannot play it/, window.recordings_screen.dialog_text)
    end
  end

  def test_the_screen_names_the_players_key_that_records
    with_recordings_window do |window|
      open_recordings(window)
      show(window)

      words = window.recordings_screen.drawing(width: 720, height: 480, density: 1.0)
                    .grep(VBlank::Live::WindowMenu::Words).map(&:text).join(" ")
      assert_includes words, "Press F8"
    end
  end

  def test_the_videos_end_is_taken_while_the_game_plays
    with_recordings_window(NEWER) do |window|
      open_recordings(window)
      tap(ENTER)
      show(window)

      window.job.outcome = failed_outcome
      show(window)

      assert_equal "No room.", window.recordings_screen.dialog_text
    end
  end

  def test_the_videos_end_is_taken_while_the_game_is_held
    with_recordings_window(NEWER) do |window|
      open_recordings(window)
      tap(ENTER)
      show(window)

      window.job.outcome = failed_outcome
      window.picture_limit = 3 # a held window draws this many, then stops
      window.hold_while_paused

      assert_equal "No room.", window.recordings_screen.dialog_text
    end
  end

  def test_a_held_window_waits_only_a_frame_while_a_video_is_made
    with_recordings_window(NEWER) do |window|
      assert_equal(-1, window.wait_milliseconds)
      open_recordings(window)
      tap(ENTER)
      show(window)

      assert_equal 16, window.wait_milliseconds
    end
  end

  def test_news_of_a_video_is_shown_once_the_screen_is_shut
    with_recordings_window(NEWER) do |window|
      open_recordings(window)
      tap(ENTER, SDL::ESCAPE)
      show(window)

      window.job.outcome = VBlank::Live::VideoJob::Outcome.new(state: :done, words: nil)
      show(window)

      assert_equal "The video is made", window.notice_shown
    end
  end

  def test_a_video_goes_on_when_the_windows_game_is_another
    with_recordings_window(NEWER) do |window|
      open_recordings(window)
      tap(ENTER, SDL::ESCAPE)
      show(window)

      window.read_variables_from(StandInGame.new(source: "another", handed_file: nil, build_digest: "aaaa"))
      tap(ENTER) # the menu is still at Show recordings
      show(window)
      tap(ENTER)
      show(window)

      assert_equal "Stop making this video?", window.recordings_screen.dialog_text
      assert_equal 1, window.started.size
    end
  end

  def test_the_screen_goes_as_the_window_stops_keeping_states
    with_recordings_window(tied: true) do |window|
      open_recordings(window)

      window.withdraw_states

      refute_predicate window, :recordings_open?
      assert_nil window.recordings_window_id
      assert_equal 1, windows_up
    end
  end

  def test_fast_forward_ends_as_the_screen_opens
    with_recordings_window do |window|
      press_key(TAB)
      show(window)
      assert_operator window.fast_forward_speed(1), :>, 1

      open_recordings(window)

      assert_equal 1, window.fast_forward_speed(1)
    end
  end

  def test_a_held_enter_heard_again_does_nothing_in_the_screen
    with_recordings_window(NEWER) do |window|
      open_recordings(window)

      repeat_key(ENTER)
      show(window)

      assert_nil window.started
    end
  end

  def test_an_enter_held_as_the_screen_opens_counts_again_only_once_let_go
    with_recordings_window(NEWER) do |window|
      tap(SDL::MENU, LEFT, LEFT, DOWN, DOWN)
      press_key(ENTER) # still down as the screen opens
      show(window)
      press_key(ENTER) # a desktop can tell the new window of it as a new press
      show(window)

      assert_nil window.started
      tap(ENTER) # let go, and pressed
      press_key(ENTER)
      show(window)

      assert_equal 1, window.started.to_a.size
    end
  end

  def test_an_escape_held_as_the_screen_shuts_does_not_stop_the_play
    with_recordings_window do |window|
      open_recordings(window)

      press_key(SDL::ESCAPE) # shuts the screen, and stays down
      show(window)
      press_key(SDL::ESCAPE) # told again to the game's window as a new press
      show(window)

      refute_predicate window, :stop?
      tap(SDL::ESCAPE) # let go
      press_key(SDL::ESCAPE)
      show(window)

      assert_predicate window, :stop?
    end
  end

  def test_a_gamepads_a_held_as_the_screen_opens_counts_again_only_once_let_go
    with_recordings_window(NEWER) do |window|
      tap(SDL::MENU, LEFT, LEFT, DOWN, DOWN)
      press_pad(:a) # chooses Show recordings, and stays down
      show(window)
      press_pad(:a)
      show(window)

      assert_predicate window, :recordings_open?
      assert_nil window.started
      press_pad(:a, down: false)
      press_pad(:a)
      show(window)

      assert_equal 1, window.started.to_a.size
    end
  end

  def test_a_gamepads_b_held_as_the_screen_shuts_leaves_the_menu_up
    with_recordings_window do |window|
      open_recordings(window)

      press_pad(:b)
      press_pad(:b)
      show(window)

      refute_predicate window, :recordings_open?
      assert_equal "Show recordings", window.menu_line
    end
  end

  def test_open_the_folder_opens_it
    with_recordings_window do |window|
      tap(SDL::MENU, LEFT, LEFT, DOWN, DOWN, DOWN, ENTER)
      show(window)

      assert_equal 1, window.urls.to_a.size
      assert_match(%r{\Afile:///.*/recordings\z}, window.urls.first)
    end
  end

  def test_the_menu_starts_a_recording_and_then_says_stop
    with_recordings_window do |window|
      window.input_recorder.begin_play(Rational(1, 60))

      tap(SDL::MENU, LEFT, LEFT, DOWN, ENTER)
      show(window)
      assert_predicate window.input_recorder, :recording?
      tap(SDL::MENU, LEFT, LEFT, DOWN)
      show(window)

      assert_equal "Stop recording", window.menu_line
    end
  end

  # vblank run's window, opened by the window process's own code with only what that process loads.
  def test_the_window_processs_window_keeps_the_game_a_recording_is_made_on
    flunk "SDL3 is not installed: #{SDL::INSTALL_LINE}" unless SDL.available?

    name = "vblank-test-window-keeps-#{Process.pid}-#{object_id}"
    parts = VBlank::IR::Backends::Ruby::SCRIPT_PARTS + VBlank::Live::WindowProcess::RECORDINGS_PARTS +
            ["vblank/ir/backends/ruby/runtime/rg_window_main.rb"]
    loaded = parts.flat_map { |part| ["-r", VBlank.root.join("lib", part).to_s] }
    Dir.mktmpdir do |config|
      script = <<~RUBY
        launch = { "title" => "T", "width" => 240, "height" => 160, "pixel_size" => 1, "menu" => true,
                   "state_folder" => #{name.inspect}, "buttons" => %w[a b start select up down left right l r] }
        window = VBlankWindow.open_window(launch, { "config-dir": #{config.inspect} })
        recorder = window.input_recorder
        recorder.begin_play(Rational(1, 60), VBlank::IR::Backends::Ruby::LiveGame.new("puts 1\\n"))
        recorder.toggle
        recorder.boundary(state_loaded: false) { "state\\n" }
        recorder.end_play
        puts Dir.children(recorder.folder).grep(/\.game\.rb/).size
        puts window.folder_for(#{name.inspect})
        window.close
      RUBY

      words, = Open3.capture2e(VBlank::IR::Backends::Ruby::PROGRAM_ENVIRONMENT.merge(ENV.to_h.slice("SDL_VIDEODRIVER",
                                                                                                    "SDL_AUDIODRIVER")),
                               RUBY, *loaded, "-e", script)
      count, folder = words.lines(chomp: true).last(2)

      assert_equal "1", count, words
      FileUtils.rm_rf(folder)
    end
  end

  # What vblank run's window process loads, loaded alone as it loads it.
  def test_the_window_process_loads_all_the_recordings_screen_needs
    parts = VBlank::IR::Backends::Ruby::SCRIPT_PARTS + VBlank::Live::WindowProcess::RECORDINGS_PARTS
    loaded = parts.flat_map { |part| ["-r", VBlank.root.join("lib", part).to_s] }
    script = <<~RUBY
      VBlank::Live::RecordingsScreen.new(list: VBlank::Live::RecordingList.new("none", digest: ""), record_key: nil,
                                         start_video: nil, open_folder: nil).drawing(width: 320, height: 240, density: 1.0)
      VBlank::Live::RecordingVideo.find_ffmpeg
      VBlank::Live::RecordingsWindow
      VBlank::Live::VideoJob
      puts "loaded"
    RUBY

    words, = Open3.capture2e(VBlank::IR::Backends::Ruby::PROGRAM_ENVIRONMENT, RUBY, *loaded, "-e", script)

    assert_equal "loaded\n", words
  end

  private

  # A window one picture big, or the size a settings file says when it is given one.
  def open_window(menu: true, settings_file: nil, state_folder_name: nil)
    flunk "SDL3 is not installed: #{SDL::INSTALL_LINE}" unless SDL.available?

    SDL.new(title: "TEST", scale: (1 unless settings_file), menu: menu, settings_file: settings_file,
            state_folder_name: state_folder_name)
  end

  # SDL told a key went down, or came up, as a keyboard would tell it.
  def press_key(scancode, down: true)
    event = "\0".b * SDL::EVENT_BYTES
    event[0, 4] = [down ? SDL::EVENT_KEY_DOWN : SDL::EVENT_KEY_UP].pack("L")
    event[SDL::KEY_SCANCODE_AT, 4] = [scancode].pack("L")
    event[SDL::KEY_DOWN_AT] = down ? "\1" : "\0"
    push_event(event)
  end

  # SDL told a gamepad's button went down, or came up, as a gamepad would tell it.
  def press_pad(button, down: true)
    event = "\0".b * SDL::EVENT_BYTES
    event[0, 4] = [down ? SDL::EVENT_PAD_BUTTON_DOWN : SDL::EVENT_PAD_BUTTON_UP].pack("L")
    event[SDL::PAD_ID_AT, 4] = [7].pack("L")
    event[SDL::PAD_BUTTON_AT] = [SDL::PAD_CODES.fetch(button)].pack("C")
    event[SDL::PAD_BUTTON_AT + 1] = down ? "\1" : "\0"
    push_event(event)
  end

  def push_event(bytes)
    event = Fiddle::Pointer.malloc(SDL::EVENT_BYTES, Fiddle::RUBY_FREE)
    event[0, bytes.bytesize] = bytes
    SDL.binding_for(nil).SDL_PushEvent(event)
  end
end
