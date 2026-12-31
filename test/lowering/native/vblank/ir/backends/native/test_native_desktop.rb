# frozen_string_literal: true

require "test_helper"
require "native_comparison"
require "border_frame_tests"
require "fileutils"
require "open3"
require "tmpdir"
ShareableConstants.require_file(VBlank.root.join("examples/pong").to_s)

# The program a player runs — pong with its window, built with SDL — is the same program the
# tests drive, and it stands on its own.
#
# Only under `rake test:lowering:native SDL=1`: the first desktop build fetches SDL's source over the
# network and compiles it, which no ordinary run of the suite should have to wait for. One test
# of pong, because each desktop build is a whole game built with SDL — and one of a game of a few
# lines that saves, since pong keeps nothing and the window's save file is the window's own code —
# and one of a game that counts its frames and the console buttons held, since what a player does
# to the window (hotkeys, pause, fast forward, volume, the settings file, the menu) is judged by
# what the game did and did not see, and what the speaker was given.
class TestNativeDesktop < Minitest::Test
  include NativeComparison

  RUN = Ractor.make_shareable({ 10 => %i[down], 14 => %i[up], 20 => %i[a] })
  FRAMES = 40

  # The title's menus worked the way a person works them, each button held for several frames:
  # down to the music row and A to turn it off, down to difficulty and A to open it, up to normal
  # and A to choose it.
  MENU_RUN = Ractor.make_shareable(
    NativeComparison.held_for([10..15, :down], [30..38, :a], [50..55, :down], [70..78, :a], [95..100, :up], [115..122, :a])
  )
  MENU_FRAMES = 140

  # SDL's stand-ins for a display and for sound, so the window needs no screen and a test does
  # not play pong out of the speakers of whoever runs it.
  NO_SCREEN_OR_SPEAKER = { "SDL_VIDEO_DRIVER" => "dummy", "SDL_AUDIO_DRIVER" => "dummy" }.freeze

  def test_the_program_a_player_runs
    Dir.mktmpdir do |dir|
      exe = Native.new.build_desktop(PongGame::GAME, File.join(dir, "pong"), err: nil)

      assert_runs_headless_like_the_interpreter(exe)
      assert_keys_work_the_menus_through_the_window(exe)
      assert_says_how_evenly_its_pictures_were_shown(exe)
      assert_keeps_running_with_its_window(exe)
      assert_needs_nothing_installed(exe) if RUBY_PLATFORM.include?("darwin")
    end
  end

  # A build that takes minutes says each step as it goes, the cartridge's and then its own, so it
  # never sits on one line looking hung. Written to a file, each step is a line once it ends.
  def test_the_build_says_each_step_as_it_goes
    Dir.mktmpdir do |dir|
      said = StringIO.new
      Native.new.build_desktop(game_that_counts, File.join(dir, "windowed"), err: nil,
                                                                             progress: VBlank::Messages::Progress.to(said))
      steps = said.string.lines.map { |line| line.strip[/\A\D+?(?=\s{2})/] }

      assert_includes steps, "Checking for mistakes"
      assert_equal ["Writing C", "Compiling C"], steps.last(2)
    end
  end

  # A game for both consoles, built as the Color, plays on the Color's screen as the interpreter
  # plays it there: its corner square is drawn from screen_width, so the picture says which
  # screen it had.
  def test_the_program_is_built_as_the_console_asked_for
    game = VBlank.game("CORNERS", consoles: %i[gba gbc]) do
      screen :bitmap
      x = 0
      game_loop do
        clear_screen :black
        fill_rect screen_width - 8, 0, 8, 8, :green
        x += 1
      end
    end
    Dir.mktmpdir do |dir|
      exe = Native.new.build_desktop(game, File.join(dir, "corners"), console: :gbc, err: nil)
      program = Native.new.checked_program(game, console: :gbc, err: nil)
      frames = 6
      input = "0\n" * frames
      actual = parse_snapshots(Computer::ProgramRun.run(exe, args: ["--headless", frames, "--every-picture"], input: input), program)
      expected = reference_snapshots(program, frames: frames, buttons: {})

      assert_equal 160, program.described_console.screen_width
      assert_equal expected.map(&:heading), actual.map(&:heading)
      assert_same_moments(program, expected, actual, :desktop)
    end
  end

  # A press of A on two frames of a short run, for the game below.
  KEPT_RUN = Ractor.make_shareable({ 3 => %i[a], 7 => %i[a] })
  KEPT_FRAMES = 12

  # A game that keeps one number in save memory: 5 on a new cartridge, and two more at each
  # press of A. Made where it is used, since a game is not something a test may keep in a
  # constant.
  private def game_that_keeps_a_count
    VBlank.game("KEEPER", consoles: %i[gba]) do
      screen :bitmap
      best = save_var :best, 5
      game_loop do
        clear_screen :black
        best += 2 if pressed(:a)
      end
    end
  end

  # The window keeps the game's save in a file, holding the bytes the interpreter's save memory
  # holds after the same presses — a .sav file, as an emulator keeps one.
  def test_the_program_a_player_runs_keeps_its_save_in_a_file
    game = game_that_keeps_a_count
    saved = SaveImage.new
    Reference.new(save: saved).input_each_frame { |frame| KEPT_RUN.fetch(frame, []) }
             .run(Native.new.checked_program(game, err: nil), frames: KEPT_FRAMES)
    assert_equal 9, saved.word(VBlank::IR::SaveLayout.save_var_at(0)), "two presses should take the count from 5 to 9"

    Dir.mktmpdir do |dir|
      exe = Native.new.build_desktop(game, File.join(dir, "keeper"), err: nil)

      assert_keeps_its_save_in_the_file_it_is_told(exe, File.join(dir, "told.sav"), saved)
      assert_writes_its_save_while_it_is_still_running(exe, File.join(dir, "running.sav"))
      assert_refuses_a_file_that_is_not_its_save(exe, File.join(dir, "other.sav"))
    end
  end

  # A game that keeps a number in save memory and stops on a fault at the second press of B, when it
  # pushes onto a list of one that is full. Its screen is blue, so its last picture shows behind a box.
  private def game_that_stops_at_the_second_b(consoles: %i[gba])
    VBlank.game("STOPPER", consoles: consoles) do
      screen :bitmap
      save_var :best, 5
      full = list :full, capacity: 1
      game_loop do
        clear_screen :blue
        full.push 1 if pressed(:b)
      end
    end
  end

  # What ends the program is told in the window, never in a pop-up of the system's: a save file that
  # is not the game's, and a game that stopped on a fault. Each is a box over the last picture, under
  # a title of its own, with the words on the error stream as well, and the program ends once a
  # button answers it, or with nobody to answer it, once the script runs out. --told writes a line
  # for each box the window draws and for each pop-up of the system's it shows.
  def test_what_ends_the_program_is_told_in_the_window
    Dir.mktmpdir do |dir|
      exe = Native.new.build_desktop(game_that_stops_at_the_second_b, File.join(dir, "stopper"), err: nil)
      plain, = picture_of_window(exe, dir, [], frames: 12, options: ["--save-file", File.join(dir, "plain.sav")])
      foot = [40...680, 300...470]

      assert_a_fault_is_told_in_the_window_until_answered(exe, dir, plain, foot)
      assert_a_save_file_cut_short_is_told_in_the_window(exe, dir, plain, foot)
    end
  end

  # A box too big for the window makes the window bigger. A Color game's window at the least scale
  # is its 160 by 144 screen, where a save file's path would run off it: the window is made a whole
  # number of times the screen that holds the box, while the settings file keeps the player's size.
  def test_a_box_too_big_for_the_window_makes_the_window_bigger
    Dir.mktmpdir do |dir|
      exe = Native.new.build_desktop(game_that_stops_at_the_second_b(consoles: %i[gbc]), File.join(dir, "stopper"), console: :gbc, err: nil)
      settings = File.join(dir, "small.txt")
      File.write(settings, "scale = 1\n")
      small, = picture_of_window(exe, dir, [], frames: 5, options: ["--settings-file", settings, "--save-file", File.join(dir, "new.sav")])
      path = File.join(dir, "short.sav")
      File.binwrite(path, "x" * 100)
      grown, _, told = told_in_window(exe, dir, [], frames: 5, options: ["--settings-file", settings, "--save-file", path], succeeds: false)

      assert_equal [160, 144], [small.width, small.height]
      assert_equal 1, told.size
      assert_operator grown.width, :>, 160, "the window grew for the box"
      assert_equal [0, 0], [grown.width % 160, grown.height % 144], "a whole number of times the screen"
      assert_equal grown.width / 160, grown.height / 144, "and the screen's shape"
      assert_includes File.read(settings), "scale = 1", "the player's size is kept"
    end
  end

  # Told nothing, it keeps the save where the operating system keeps a program's own files for
  # the person using the computer, in a folder named for the game. The test says where that
  # person's files are, in the two ways a Mac and a Linux machine are told, so nothing is
  # written among the files of whoever runs it.
  def test_the_program_a_player_runs_keeps_its_save_among_the_files_of_whoever_plays
    skip_for_machine "only a Mac and Linux can be told where a person's files are" unless RUBY_PLATFORM.match?(/darwin|linux/)

    game = game_that_keeps_a_count
    saved = SaveImage.new
    Reference.new(save: saved).input_each_frame { |frame| KEPT_RUN.fetch(frame, []) }
             .run(Native.new.checked_program(game, err: nil), frames: KEPT_FRAMES)
    Dir.mktmpdir do |dir|
      exe = Native.new.build_desktop(game, File.join(dir, "keeper"), err: nil)

      assert_keeps_its_save_among_the_files_of_whoever_plays(exe, File.join(dir, "home"), saved)
    end
  end

  # A game that keeps what the cartridge's clock says in variables, every pass.
  private def game_that_reads_the_clock
    VBlank.game("CLOCKED", consoles: %i[gba]) do
      screen :bitmap
      now = clock
      present = 0
      set = 0
      readings = %i[year month day hour minute].to_h { |name| [name, var(name, -1)] }
      game_loop do
        clear_screen :black
        present = 1 if now.present?
        set = 1 if now.set?
        readings[:year] = now.year
        readings[:month] = now.month
        readings[:day] = now.day
        readings[:hour] = now.hour
        readings[:minute] = now.minute
      end
    end
  end

  # The window's clock is the computer's, in its local time: the game is told there is a clock,
  # that it was set, and the date and the minute the computer says — at the start of the run or
  # at its end, should a minute turn over between the two.
  def test_the_program_a_player_runs_reads_the_computers_clock
    Dir.mktmpdir do |dir|
      exe = Native.new.build_desktop(game_that_reads_the_clock, File.join(dir, "clocked"), err: nil)
      before = Time.now
      read = play_window(exe, dir, [], frames: 3).variables
      after = Time.now
      said = ->(time) { [time.year, time.month, time.day, time.hour, time.min] }

      assert_equal [1, 1], read.values_at(:present, :set)
      assert_includes [said.call(before), said.call(after)], read.values_at(:year, :month, :day, :hour, :minute)
    end
  end

  # --help (or -h) says what the program's keys are and what it takes, and opens no window: it
  # needs no display, so nothing stands in for one here.
  def test_the_program_a_player_runs_says_how_to_use_it
    Dir.mktmpdir do |dir|
      exe = Native.new.build_desktop(game_that_counts, File.join(dir, "windowed"), err: nil)
      said, status = Open3.capture2e(exe, "--help", chdir: dir)

      assert status.success?, said
      assert_match(/\AUsage: windowed \[options\]/, said)
      assert_match(/^  A +X$/, said, "the A button's key, as the window starts")
      assert_match(/^  Select +Backspace, Right Shift$/, said, "a button with two keys says both")
      assert_match(/^  Pause +P$/, said, "and the window's own keys")
      assert_match(/^Press F1, or the key above Tab, to open the menu/, said)
      %w[--save-file --settings-file --config-dir].each { |option| assert_includes said, option }
      refute_includes said, "--refresh-rate", "the tests' own options are not a player's"
      assert_empty said.lines.map(&:chomp).select { |line| line.length > 80 }, "it fits in 80 columns"
      assert_equal said, Open3.capture2e(exe, "-h", chdir: dir).first, "-h says the same"
    end
  end

  # A game's own keys (computer_keys): the window starts with them, beside VBlank's. How the window
  # keeps them is tested with no window (test_native_window.rb); this is that the game's build hands
  # them to it.
  def test_the_window_starts_with_the_keys_the_game_adds
    Dir.mktmpdir do |dir|
      game = VBlank.game("ADDS KEYS", consoles: %i[gba]) do
        computer_keys a: :d
        screen :bitmap
        frames = 0
        held_a = 0
        held_right = 0
        game_loop do
          clear_screen :black
          frames += 1
          held_a += 1 if held(:a)
          held_right += 1 if held(:right)
        end
      end
      exe = Native.new.build_desktop(game, File.join(dir, "adds"), err: nil)
      help, = Open3.capture2e(exe, "--help", chdir: dir)
      held_d = play_window(exe, dir, ["0", "0 keydown:D", "0", "0", "0", "0 keyup:D", "0 keydown:Right", "0", "0 keyup:Right"], frames: 12)

      assert_match(/^  A +X, D$/, help)
      assert_match(/^  Right +Right$/, help, "the right arrow is still Right")
      refute_match(/More players/, help, "a game that names no players has no player 2 keys")
      assert_operator held_d.variables[:held_a], :>=, 3, "D presses A"
      assert_operator held_d.variables[:held_right], :>=, 1, "and the right arrow still presses Right"
    end
  end

  # A Genesis pad's C: the C key presses it in a Genesis game's window, and --help names it among
  # the Genesis's buttons alone. Which key starts on which button is tested with no window
  # (test_native_window.rb); this is that the build tells the window its console's buttons.
  def test_the_c_key_presses_c_in_a_genesis_game
    Dir.mktmpdir do |dir|
      game = VBlank.game("PRESSES C", consoles: %i[genesis]) do
        screen :bitmap
        held_c = 0
        game_loop do
          clear_screen :black
          held_c += 1 if held(:c)
        end
      end
      exe = Native.new.build_desktop(game, File.join(dir, "c"), err: nil)
      help, = Open3.capture2e(exe, "--help", chdir: dir)
      played = play_window(exe, dir, ["0", "0 keydown:C", "0", "0", "0", "0 keyup:C", "0"], frames: 10)

      assert_match(/^  C +C$/, help)
      refute_match(/^  Select /, help, "a Genesis pad has no Select")
      assert_operator played.variables[:held_c], :>=, 3, "the C key presses C"
    end
  end

  # A PlayStation pad's L2 and R2: E and R, all or nothing, and --help names them.
  def test_e_and_r_press_l2_and_r2_in_a_playstation_game
    Dir.mktmpdir do |dir|
      game = VBlank.game("PRESSES L2", consoles: %i[ps1]) do
        screen :bitmap
        held_l2 = 0
        pulled_r2 = 0
        game_loop do
          clear_screen :black
          held_l2 += 1 if held(:l2)
          pulled_r2 += pulled(:r2)
        end
      end
      exe = Native.new.build_desktop(game, File.join(dir, "l2"), err: nil)
      help, = Open3.capture2e(exe, "--help", chdir: dir)
      played = play_window(exe, dir, ["0", "0 keydown:E keydown:R", "0", "0", "0", "0 keyup:E keyup:R", "0"], frames: 10)

      assert_match(/^  L2 +E$/, help)
      assert_operator played.variables[:held_l2], :>=, 3, "E presses L2"
      assert_equal 0, played.variables[:pulled_r2] % 100, "a key pulls R2 all the way"
      assert_operator played.variables[:pulled_r2], :>=, 300, "R presses R2"
    end
  end

  # Player 2's X and Y in a Super Nintendo game for two: Y and T, and --help names them.
  def test_y_and_t_are_player_twos_x_and_y_in_a_super_nintendo_game
    Dir.mktmpdir do |dir|
      game = VBlank.game("TWO SNES", consoles: %i[snes], players: { computer: 1..2, else: 1 }) do
        screen :bitmap
        x_two = 0
        y_two = 0
        game_loop do
          clear_screen :black
          x_two += 1 if held(:x, player: 2)
          y_two += 1 if held(:y, player: 2)
        end
      end
      exe = Native.new.build_desktop(game, File.join(dir, "two"), err: nil)
      help, = Open3.capture2e(exe, "--help", chdir: dir)
      played = play_window(exe, dir, ["0", "0 keydown:Y", "0", "0 keydown:T", "0", "0 keyup:Y keyup:T", "0"], frames: 10)

      assert_match(/Y is X/, help)
      assert_operator played.variables[:x_two], :>=, 3, "Y is player 2's X"
      assert_operator played.variables[:y_two], :>=, 2, "T is player 2's Y"
    end
  end

  # Player 2 moves with W A S D in a game for two, and player 1 has the arrows and keys beside them.
  # Which key starts on which button is tested with no window (test_native_window.rb); this is that
  # the window hands each player's buttons to the game. --help names both players' keys.
  def test_player_two_moves_with_w_a_s_d
    Dir.mktmpdir do |dir|
      game = VBlank.game("TWO AT ONE", consoles: %i[gba], players: { computer: 1..2, else: 1 }) do
        screen :bitmap
        frames = 0
        right_one = 0
        right_two = 0
        a_two = 0
        game_loop do
          clear_screen :black
          frames += 1
          right_one += 1 if held(:right)
          right_two += 1 if held(:right, player: 2)
          a_two += 1 if held(:a, player: 2)
        end
      end
      exe = Native.new.build_desktop(game, File.join(dir, "two"), err: nil)
      help, = Open3.capture2e(exe, "--help", chdir: dir)
      played = play_window(exe, dir, ["0", "0 keydown:D", "0", "0", "0 keydown:H", "0 keyup:D", "0 keyup:H keydown:Right", "0",
                                      "0 keyup:Right"], frames: 12)

      assert_match(/W, A, S and D move/, help)
      assert_match(/H is A/, help)
      assert_match(/under #{VBlank::Live::WindowMenu::CONTROLS_HEADING}, player 1/, help)
      assert_match(/^  A +X, \.$/, help, "player 1's A has a second key by the arrows")
      assert_operator played.variables[:right_two], :>=, 3, "D is player 2's Right"
      assert_operator played.variables[:a_two], :>=, 1, "H is player 2's A"
      assert_operator played.variables[:right_one], :>=, 1, "the right arrow is still player 1's"
      assert_operator played.variables[:right_one], :<=, 3, "and D is not player 1's"
    end
  end

  # Player 1 gives player 2 a new key for Up, and a gamepad to player 2, in the menu; both are still
  # so when the window opens again. Player 2's gamepad does not open the menu.
  def test_player_twos_key_and_gamepad_are_chosen_in_the_menu_and_kept
    Dir.mktmpdir do |dir|
      exe = Native.new.build_desktop(game_for_two_to_choose_in, File.join(dir, "two"), err: nil)
      settings = File.join(dir, "two.txt")
      window = lambda do |lines, frames: 80|
        play_window(exe, dir, lines, frames: frames, options: ["--settings-file", settings]).variables
      end
      down = ->(rights) { ["0 key:Down"] * rights }

      unchosen = window.call(["0 padplug:1", "0 padplug:2", "0", "0 paddown:2:guide", "0 padup:2:guide",
                              "0 paddown:2:dpad_right", "0", "0", "0 padup:2:dpad_right"], frames: 20)
      assert_operator unchosen[:right_two], :>=, 2, "the second gamepad is player 2, and its guide button opens nothing"

      choose_key = ["0 key:F1", *["0 key:Right"] * 3, *down.call(2), "0 key:Return", *down.call(7), "0 key:Return", "0 key:Q",
                    "0 key:F1"]
      new_key = window.call([*choose_key, "0 keydown:Q", "0", "0", "0 keyup:Q keydown:W", "0", "0", "0 keyup:W"])
      assert_includes 2..4, new_key[:up_two], "Q is player 2's Up, and W is not"

      give_pad = ["0 padplug:1", "0", "0 paddown:1:guide", "0 padup:1:guide", *["0 key:Right"] * 3, *down.call(3),
                  "0 key:Return", "0 key:F1"]
      held = ["0 paddown:1:dpad_right", "0", "0", "0 padup:1:dpad_right"]
      given = window.call([*give_pad, *held])
      assert_operator given[:right_two], :>=, 2, "the first gamepad is player 2's now"
      assert_equal 0, given[:right_one]

      kept = window.call(["0 padplug:1", "0 keydown:Q", "0", *held, "0 keyup:Q"], frames: 20)
      assert_operator kept[:up_two], :>=, 2, "Q is player 2's Up on the next run"
      assert_operator kept[:right_two], :>=, 2, "and the gamepad is player 2's"
    end
  end

  # On a player's page Escape goes back to the list, and from the list it stops the play: the game
  # goes on once the menu is shut only where the play was not stopped.
  def test_escape_on_a_players_page_goes_back_to_the_list
    Dir.mktmpdir do |dir|
      exe = Native.new.build_desktop(game_for_two_to_choose_in, File.join(dir, "two"), err: nil)
      page = ["0 key:F1", *["0 key:Right"] * 3, "0 key:Down", "0 key:Return"]
      played = lambda do |escapes|
        lines = [*page, *["0 key:Escape"] * escapes, "0 key:F1"]
        play_window(exe, dir, lines, frames: 40, options: ["--settings-file", File.join(dir, "two.txt")]).variables[:frames]
      end

      assert_operator played.call(1), :>=, 20, "Escape on the page stopped the play"
      assert_operator played.call(2), :<, 5, "Escape on the list did not"
    end
  end

  # Player 2's gamepad leaves what the window says over the picture, and player 1's answers it.
  def test_only_player_ones_gamepad_answers_the_box_over_the_picture
    Dir.mktmpdir do |dir|
      exe = Native.new.build_desktop(game_for_two_to_choose_in, File.join(dir, "two"), err: nil)
      settings = File.join(dir, "two.txt")
      File.write(settings, "volume = loud\n")
      words_left = lambda do |press|
        lines = ["0 padplug:1", "0 padplug:2", "0", *press, "0"]
        window, = picture_of_window(exe, dir, lines, frames: 8, options: ["--settings-file", settings])
        window.text_in(0...window.width, (window.height / 4)...window.height)
      end

      told = words_left.call(["0", "0"])
      assert_operator told, :>, 500, "the box is over the picture"
      assert_equal told, words_left.call(["0 paddown:2:east", "0 padup:2:east"]), "player 2's gamepad answered it"
      assert_operator words_left.call(["0 paddown:1:east", "0 padup:1:east"]), :<, told / 2, "player 1's did not"
    end
  end

  private def game_for_two_to_choose_in
    VBlank.game("TWO CHOOSE", consoles: %i[gba], players: { computer: 1..2, else: 1 }) do
      screen :bitmap
      frames = 0
      up_two = 0
      right_two = 0
      right_one = 0
      game_loop do
        clear_screen :black
        frames += 1
        up_two += 1 if held(:up, player: 2)
        right_two += 1 if held(:right, player: 2)
        right_one += 1 if held(:right)
      end
    end
  end

  # A game that counts its frames and, for each console button, the frames it was held: what the
  # window does to itself must leave every one of these as a run with none of it would, and what a
  # button does must show in its own. It plays a long note so there is a sound to hear.
  private def game_that_counts
    VBlank.game("WINDOWED", consoles: %i[gba]) do
      screen :bitmap
      song :tune do
        tempo 240
        voice :melody do
          duty :half
          30.times do
            note :A4, :whole
            note :C5, :whole
          end
        end
      end
      play_song :tune
      frames = 0
      # `var`: one number for each button, its name made from the button's, read back by name.
      counters = TestNativeDesktop::BUTTONS.map { |name| var(:"held_#{name}", 0) }
      game_loop do
        clear_screen :black
        frames += 1
        TestNativeDesktop::BUTTONS.each_index { |at| counters[at] += 1 if held(TestNativeDesktop::BUTTONS[at]) }
      end
    end
  end

  BUTTONS = %i[a b select start right left up down r l].freeze
  BUTTONS_HELD = BUTTONS.map { |name| :"held_#{name}" }.freeze

  # What a player does to the window, judged by what the game saw and what came out: hotkeys, pause
  # and step, fast forward, the volume, the settings file and the menu over the picture. The logic
  # of each is tested with no window (test_native_window.rb); this is that the window does it.
  def test_the_window_a_player_controls
    Dir.mktmpdir do |dir|
      exe = Native.new.build_desktop(game_that_counts, File.join(dir, "windowed"), err: nil)

      assert_hotkeys_never_reach_the_game(exe, dir)
      assert_pause_holds_the_game_and_a_step_runs_one_frame(exe, dir)
      assert_a_pause_is_not_the_game_running_late(exe, dir)
      assert_fast_forward_plays_faster_with_the_game_none_the_wiser_and_no_sound(exe, dir)
      assert_volume_and_mute_change_what_the_speaker_is_given(exe, dir)
      assert_the_window_opens_the_size_it_was_left_at(exe, dir)
      assert_the_keys_can_be_chosen_in_the_settings_file(exe, dir)
      assert_a_script_cannot_hold_a_button_with_no_key(exe, dir)
      assert_a_changed_setting_is_written_to_the_file_and_read_back(exe, dir)
      assert_a_file_that_cannot_be_used_is_said_and_the_game_plays_on(exe, dir)
      assert_the_menu_is_drawn_over_the_picture(exe, dir)
      assert_the_menu_holds_the_game_and_keeps_its_keys(exe, dir)
      assert_save_states_are_kept_beside_the_save_and_put_back(exe, dir)
      assert_the_frame_time_shows_without_the_frame_rate(exe, dir)
      assert_the_game_variables_window_lists_and_finds_them(exe, dir)
    end
  end

  # A game with no menu (menu: false) builds a program that plays with no menu over its picture:
  # F1 opens nothing, and the game sees every frame. No program has Dear ImGui in it, a game with a
  # menu or without, and one with no word on it keeps its menu.
  def test_a_game_with_menu_false_builds_and_opens_no_menu
    Dir.mktmpdir do |dir|
      no_menu = VBlank.game("NOMENU", consoles: %i[gba], menu: false) do
        screen :bitmap
        frames = 0
        game_loop do
          clear_screen :black
          frames += 1
        end
      end
      exe = Native.new.build_desktop(no_menu, File.join(dir, "nomenu"), err: nil)
      with_menu = Native.new.build_desktop(game_that_counts, File.join(dir, "windowed"), err: nil)
      asked, played = picture_of_window(exe, dir, ["0", "0 hotkey:menu", "0 key:F1"], frames: 20)
      opened, = picture_of_window(with_menu, dir, ["0", "0 hotkey:menu"], frames: 20)
      bar = [0...(asked.width / 2), 0...20]

      assert_equal 0, asked.lit_in(*bar), "F1 opens no menu in a game that has none"
      assert_equal 20, played.variables[:frames], "and nothing holds the game"
      assert_operator opened.lit_in(*bar), :>, opened.width * 5, "a game with no word on it keeps its menu"
      [exe, with_menu].each { |program| refute_includes File.binread(program), "ImGui", "#{program} has Dear ImGui in it" }
    end
  end

  # A Mac's retina screen has two pixels to a point each way, and SDL's stand-in display has one, so
  # only a real window can show the menu drawn at the screen's own scale. Drawn at the wrong one it
  # lands at half its size in the top left, away from the mouse, with its text cut off. A real
  # window opens on this Mac's screen for a few seconds, so it runs only when asked for:
  # VBLANK_REAL_WINDOW=1.
  def test_the_menu_is_drawn_at_the_screens_own_scale
    skip_for_machine "only a Mac's own screen is checked here; the stand-in display has no scale" unless RUBY_PLATFORM.include?("darwin")
    skip_for_machine "it opens a real window on your screen; run it with VBLANK_REAL_WINDOW=1" unless ENV["VBLANK_REAL_WINDOW"] == "1"

    Dir.mktmpdir do |dir|
      exe = Native.new.build_desktop(game_that_counts, File.join(dir, "windowed"), err: nil)
      window, = picture_of_window(exe, dir, ["0 hotkey:menu"], frames: 40, env: { "SDL_VIDEO_DRIVER" => nil })
      top = 0...(window.height / 6)

      assert_operator window.text_in((window.width * 3 / 4)...window.width, top), :>, 50,
                      "the frame rate is written in the top right corner of the whole window"
      assert_operator window.text_in((window.width / 8)...(window.width / 4), 0...(window.height / 24)), :>, 50,
                      "the menu's bar is drawn full size, its last headings past an eighth of the way along"
    end
  end

  # One file for every game and one for each, both read, the game's over the player's; a change is
  # written to the game's file where there is one and otherwise the player's. The test says where
  # the person's files are, in the two ways a Mac and a Linux machine are told, so nothing is
  # written among the files of whoever runs it.
  def test_the_players_settings_file_and_the_games_own
    skip_for_machine "only a Mac and Linux can be told where a person's files are" unless RUBY_PLATFORM.match?(/darwin|linux/)

    Dir.mktmpdir do |dir|
      exe = Native.new.build_desktop(game_that_counts, File.join(dir, "windowed"), err: nil)

      assert_the_players_file_and_the_games_file_are_read_and_the_games_wins(exe, dir)
    end
  end

  # The console's own start-up plays before an Advance game built to use the player's BIOS (bios:)
  # where the player has it, and the game then plays its own frames as it would have. A scripted
  # run plays it only when told
  # (--start-up), and says how many frames it played. Without a BIOS the game starts at once and
  # nothing is said; a file named as the BIOS that is not one is said, and the game plays anyway.
  def test_the_console_start_up_plays_first_with_the_players_bios
    bios = ENV.fetch("VBLANK_GBA_BIOS", nil)
    unless bios && File.file?(bios)
      skip_for_machine "the console's start-up needs the player's Game Boy Advance BIOS, and VBLANK_GBA_BIOS " \
                           "does not name one here"
    end

    Dir.mktmpdir do |dir|
      exe = Native.new.build_desktop(game_that_counts, File.join(dir, "windowed"), bios: true, err: nil)
      played = play_window(exe, dir, [], frames: 10, options: ["--start-up"], env: { "VBLANK_GBA_BIOS" => bios })

      assert_operator played.printed[/^start_up_frames (\d+)$/, 1].to_i, :>, 200, "about four and a half seconds of it"
      assert_equal 10, played.variables[:frames], "and then the game's own frames"
      assert_empty played.said
    end
  end

  # A game laid out for the Game Boy Color, built for the Advance in a border, fills the Advance's
  # window: 240×160 three times over, the border round the game's screen (test/border_frame_tests.rb
  # holds every pixel of it), and the game's red bar at its corner, (40, 8).
  def test_a_color_game_in_a_border_fills_the_advances_window
    Dir.mktmpdir do |dir|
      exe = Native.new.build_desktop(BorderFrameTests::PLAIN, File.join(dir, "bordered"), console: :gba, err: nil)
      window, = picture_of_window(exe, dir, [], frames: 5)
      border = VBlank::Graphics::Border.default(whole: [240, 160], inner: [160, 144])
      seen_at = ->(x, y) { window.pixels[(((y * 3) + 1) * window.width) + (x * 3) + 1] }
      sum_of = ->(color) { [0, 5, 10].sum { |shift| ((color >> shift) & 0x1F).then { |level| (level << 3) | (level >> 2) } } }

      assert_equal [720, 480], [window.width, window.height]
      [[0, 0], [239, 159], [39, 80], [120, 7]].each do |x, y|
        assert_equal sum_of.call(border[(y * 240) + x]), seen_at.call(x, y), "the border at (#{x}, #{y})"
      end
      assert_equal 255, seen_at.call(40, 8), "the game's red bar at its screen's corner"
    end
  end

  # A game of big pixels (`pixel_size: 2`) draws a 120×80 picture and opens the Advance's window all
  # the same: 240×160 three times over, each of its pixels a square of six of the window's. Its
  # white last pixel fills the window's last six rows and columns, and the blue beside it starts
  # just past them.
  def test_a_game_of_big_pixels_opens_the_window_the_consoles_size
    game = VBlank.game("BIGWINDOW", consoles: %i[gba]) do
      screen :bitmap, pixel_size: 2
      game_loop do
        clear_screen :blue
        pixel screen_width - 1, screen_height - 1, :white
      end
    end
    Dir.mktmpdir do |dir|
      exe = Native.new.build_desktop(game, File.join(dir, "big"), console: :gba, err: nil)
      window, = picture_of_window(exe, dir, [], frames: 5)
      seen_at = ->(x, y) { window.pixels[(y * window.width) + x] }

      assert_equal [720, 480], [window.width, window.height]
      assert_equal [765] * 4, [[714, 474], [719, 474], [714, 479], [719, 479]].map { |x, y| seen_at.call(x, y) }, "the white pixel"
      assert_equal [255] * 2, [[713, 479], [719, 473]].map { |x, y| seen_at.call(x, y) }, "the blue beside it"
    end
  end

  # A console the program cannot use a BIOS for yet, and a build with no cartridge for the BIOS to
  # read, are refused before anything is built, saying what to leave out.
  def test_a_bios_the_program_cannot_use_is_refused
    Dir.mktmpdir do |dir|
      color = VBlank.game("COLOR", consoles: %i[gbc]) { game_loop { wait_vblank } }
      no_cartridge = assert_raises(VBlank::IR::Backends::Computer::LoweringError) do
        Native.new.build_desktop(game_that_counts, File.join(dir, "packless"), bios: true, pack_at_start: true, err: nil)
      end
      no_bios = assert_raises(VBlank::IR::Backends::Computer::LoweringError) do
        Native.new.build_desktop(color, File.join(dir, "color"), bios: true, err: nil)
      end

      assert_match(/leave out --bios or --pack-at-start/, no_cartridge.message)
      assert_match(/cannot use a Game Boy Color BIOS yet/, no_bios.message)
    end
  end

  def test_without_a_bios_the_game_starts_at_once_and_nothing_is_said
    Dir.mktmpdir do |dir|
      exe = Native.new.build_desktop(game_that_counts, File.join(dir, "windowed"), bios: true, err: nil)
      none = play_window(exe, dir, [], frames: 10, options: ["--start-up"], env: { "VBLANK_GBA_BIOS" => nil })
      not_one = File.join(dir, "not_a_bios.bin")
      File.binwrite(not_one, "\0".b * 16_384)
      refused = play_window(exe, dir, [], frames: 10, options: ["--start-up"], env: { "VBLANK_GBA_BIOS" => not_one })

      refute_includes none.printed, "start_up_frames"
      assert_equal 10, none.variables[:frames]
      assert_empty none.said
      refute_includes refused.printed, "start_up_frames"
      assert_includes refused.said, "cannot use #{not_one} as the Game Boy Advance BIOS"
      assert_equal 10, refused.variables[:frames], "the game plays anyway"
    end
  end

  private

  Played = Struct.new(:variables, :printed, :said, :audio, keyword_init: true)

  # A run of the window (on SDL's stand-ins, and for a settings file of its own unless it is
  # given one) of +frames+ frames with a script's lines, a line each, as --scripted-keys reads
  # them; the frames' worth of lines are made up to with idle ones. +audio+ saves what the
  # speaker was given, through SDL's disk driver, and tells where.
  # +succeeds+ false is a run that must end with a failing status, as one the window stops does.
  def play_window(exe, dir, lines, frames:, options: [], env: {}, audio: false, own_settings: true, succeeds: true)
    script = lines + ["0"] * [frames - lines.length, 0].max
    needs_a_file = own_settings && !options.include?("--settings-file") && !options.include?("--usual-settings")
    settings = needs_a_file ? ["--settings-file", File.join(dir, "none-#{rand(1 << 30)}.txt")] : []
    environment = NO_SCREEN_OR_SPEAKER.merge(env)
    raw = File.join(dir, "audio-#{rand(1 << 30)}.raw")
    environment = environment.merge("SDL_AUDIO_DRIVER" => "disk", "SDL_AUDIO_DISK_OUTPUT_FILE" => raw) if audio
    printed, said, status = Open3.capture3(environment, exe, "--scripted-keys", frames.to_s, *settings, *options,
                                           stdin_data: script.map { |line| "#{line}\n" }.join)
    assert_equal succeeds, status.success?, said
    Played.new(variables: Native::HeadlessRun.variables_in(printed.lines.map(&:chomp)), printed: printed, said: said,
               audio: audio ? File.binread(raw).unpack("s<*") : nil)
  end

  # What the game itself counted, which nothing the window does may change.
  def game_saw(played) = played.variables.slice(:frames, *BUTTONS_HELD)

  # How many pictures a run with --frame-times showed.
  def pictures_shown(played) = Integer(played.said[/^pictures: (\d+),/, 1])

  # Every key the window keeps for itself, pressed by the key and by the hotkey's name (so also
  # held and let go for fast forward), among the frames of a game being played. The game sees
  # none of them: it counts the same frames and no button. (The menu's key holds the game, so it
  # has a test of its own.)
  def assert_hotkeys_never_reach_the_game(exe, dir)
    words = { 3 => "key:F3", 4 => "key:M", 6 => "key:F11", 7 => "keydown:Tab", 9 => "keyup:Tab",
              12 => "hotkey:frame_rate", 13 => "hotkey:mute", 15 => "hotkey:fullscreen",
              16 => "hotkeydown:fast_forward", 20 => "hotkeyup:fast_forward" }
    lines = (1..30).map { |frame| ["0", words[frame]].compact.join(" ") }
    plain = play_window(exe, dir, [], frames: 30)
    pressed = play_window(exe, dir, lines, frames: 30)

    assert_equal game_saw(plain), game_saw(pressed), "a hotkey must never reach the game"
    assert_equal [0] * 10, game_saw(pressed).values_at(*BUTTONS_HELD)
    assert_operator pressed.variables[:frames], :>, 25, "and the game still played its frames"
  end

  # A pause holds the game where it is: lines that come while it is paused are not frames, and the
  # game has played the same frames at the end as if they had never been. A step lets one more frame
  # run, and only one.
  def assert_pause_holds_the_game_and_a_step_runs_one_frame(exe, dir)
    paused_at_three = ["0", "0", "0 hotkey:pause"]
    held = play_window(exe, dir, paused_at_three + ["0"] * 30, frames: 100)
    held_less = play_window(exe, dir, paused_at_three + ["0"] * 5, frames: 100)
    one_step = play_window(exe, dir, paused_at_three + ["0"] * 5 + ["0 hotkey:step"] + ["0"] * 5, frames: 100)
    two_steps = play_window(exe, dir, paused_at_three + ["0 hotkey:step", "0", "0 hotkey:step"] + ["0"] * 5, frames: 100)

    assert_equal game_saw(held), game_saw(held_less), "the game should not move while it is paused, however long"
    assert_equal game_saw(held)[:frames] + 1, game_saw(one_step)[:frames], "a step runs one frame"
    assert_equal game_saw(held)[:frames] + 2, game_saw(two_steps)[:frames], "two steps run two"

    # Resumed, it plays on from where it was, and has seen the same frames as a game never paused.
    lines = ["0"] * 5 + ["0 hotkey:pause"] + ["0"] * 20 + ["0 hotkey:pause"]
    assert_equal game_saw(play_window(exe, dir, [], frames: 20)), game_saw(play_window(exe, dir, lines, frames: 20))
  end

  # A pause, however short, is not the game falling behind: the frames after it come at the console's
  # pace and never in a rush to make up the time. Two frames' worth of pause is what the rule for a
  # game a frame or two late would have caught up on, with the pictures a few milliseconds apart.
  #
  # Paced by the counted clock (--counted-clock), which moves only by the waits the pacing asks for.
  # On the real clock a busy computer makes a frame late now and then, and the frame after it is
  # rightly rushed to catch up, which this could not tell from a pause counted as lateness.
  def assert_a_pause_is_not_the_game_running_late(exe, dir)
    lines = ["0"] * 10 + ["0 hotkey:pause", "0", "0", "0 hotkey:pause"]
    played = play_window(exe, dir, lines, frames: 40, options: ["--frame-times", "--counted-clock"])
    nearest = played.said[/^pictures: 40, ([\d.]+) to/, 1]

    refute_nil nearest, played.said
    assert_operator nearest.to_f, :>, 10.0, "no frame should have been rushed after the pause: #{played.said}"
  end

  # Fast forward, held, plays several frames for each picture: the game sees the same frames, in a
  # fraction of the time, and the speaker is given next to nothing rather than a pile of sound it
  # would play late. The time is counted in pictures shown, each a wait for the next frame, and not
  # in seconds, which a busy computer stretches.
  def assert_fast_forward_plays_faster_with_the_game_none_the_wiser_and_no_sound(exe, dir)
    normal = play_window(exe, dir, [], frames: 120, audio: true, options: ["--frame-times"])
    fast = play_window(exe, dir, ["0 hotkeydown:fast_forward"], frames: 120, audio: true, options: ["--frame-times"])

    assert_equal game_saw(normal), game_saw(fast), "the game should see ordinary frames"
    assert_operator pictures_shown(fast), :<, pictures_shown(normal) * 0.6, "four frames to a picture should be well under the pictures"
    assert_operator normal.audio.count(&:nonzero?), :>, 50_000, "the game's sound should be heard at its own speed"
    assert_operator fast.audio.count(&:nonzero?), :<, normal.audio.count(&:nonzero?) * 0.2, "fast forward should be near silent"
  end

  # The player's volume is applied as the sound goes to the speaker; mute silences it.
  def assert_volume_and_mute_change_what_the_speaker_is_given(exe, dir)
    settings = File.join(dir, "volume.txt")
    loud = play_window(exe, dir, [], frames: 60, audio: true).audio.map(&:abs).max
    File.write(settings, "volume = 50\n")
    half = play_window(exe, dir, [], frames: 60, audio: true, options: ["--settings-file", settings]).audio.map(&:abs).max
    File.write(settings, "volume = 0\n")
    none = play_window(exe, dir, [], frames: 60, audio: true, options: ["--settings-file", settings]).audio.map(&:abs).max
    muted = play_window(exe, dir, ["0 hotkey:mute"], frames: 60, audio: true).audio

    assert_operator loud, :>, 1000
    assert_in_delta loud / 4.0, half, loud / 4.0 * 0.1, "half the volume is a quarter of the amplitude"
    assert_equal 0, none
    assert_operator muted.count(&:nonzero?), :<, muted.length * 0.1, "mute silences the sound"
  end

  # What is in the BMP the window saves (--window-picture): its size, and the colours of its pixels.
  Window = Struct.new(:width, :height, :pixels) do
    def lit_in(x_range, y_range) = y_range.sum { |y| x_range.count { |x| pixels[(y * width) + x] != 0 } }

    # Pixels near white: the menu's text, which a box drawn with nothing in it does not have.
    def text_in(x_range, y_range) = y_range.sum { |y| x_range.count { |x| pixels[(y * width) + x] > 600 } }
  end

  def window_picture(path)
    bytes = File.binread(path)
    offset, width, height, bits = bytes.unpack("@10V @18l< l< @28v")
    step = bits / 8
    stride = ((width * bits) + 31) / 32 * 4
    pixels = (0...height).flat_map do |y|
      row = bytes.byteslice(offset + ((height - 1 - y) * stride), width * step)
      (0...width).map { |x| row.byteslice(x * step, 3).unpack("C3").sum }
    end
    Window.new(width, height, pixels)
  end

  def picture_of_window(exe, dir, lines, frames:, options: [], env: {}, succeeds: true)
    picture = File.join(dir, "window-#{rand(1 << 30)}.bmp")
    played = play_window(exe, dir, lines, frames: frames, options: ["--window-picture", picture] + options, env: env,
                                          succeeds: succeeds)
    [window_picture(picture), played]
  end

  # A run's picture of the window as it ended, what it said, and the lines --told wrote: a box each.
  def told_in_window(exe, dir, lines, frames:, options: [], succeeds: true)
    told = File.join(dir, "told-#{rand(1 << 30)}.txt")
    window, played = picture_of_window(exe, dir, lines, frames: frames, options: ["--told", told] + options, succeeds: succeeds)
    [window, played, File.exist?(told) ? File.readlines(told, chomp: true) : []]
  end

  # The game's fault, at the second press of B, is a box over its last picture titled The game
  # stopped, and the program waits there for the player and ends failing: once the script runs out,
  # the box still up, or once a button answers it, which closes it and ends the program at once, the
  # script's lines left unread.
  def assert_a_fault_is_told_in_the_window_until_answered(exe, dir, plain, foot)
    save = ["--save-file", File.join(dir, "fault.sav")]
    stopped, played, told = told_in_window(exe, dir, ["0", "2", "0", "2"], frames: 30, options: save, succeeds: false)

    assert_match(/`full` is full/, played.said)
    assert_equal 1, told.size, "one box: #{told.inspect}"
    assert_match(/\AThe game stopped: .*`full` is full/, told.first)
    assert_operator stopped.text_in(*foot), :>, plain.text_in(*foot) + 500, "the fault is told over the picture"
    assert_operator stopped.lit_in(0...720, 0...100), :>, 50_000, "the game's last picture stays behind it"

    answered, _, told = told_in_window(exe, dir, ["0", "2", "0", "2", "0", "0 key:X"], frames: 30, options: save, succeeds: false)
    assert_equal 1, told.size
    assert_equal plain.text_in(*foot), answered.text_in(*foot), "a button pressed answers the box, as its OK does"
  end

  # A save file that is not as big as the game's save memory is told in a box titled The save file,
  # over the window before the game starts, and the program ends failing, the file left as it was.
  def assert_a_save_file_cut_short_is_told_in_the_window(exe, dir, plain, foot)
    path = File.join(dir, "short.sav")
    File.binwrite(path, "x" * 100)
    refused, played, told = told_in_window(exe, dir, [], frames: 5, options: ["--save-file", path], succeeds: false)

    assert_match(/is not a save of this game, whose save is 32768 bytes/, played.said)
    assert_equal 1, told.size, "one box: #{told.inspect}"
    assert_match(/\AThe save file: The file at .*short\.sav is not a save of this game/, told.first)
    assert_operator refused.text_in(*foot), :>, plain.text_in(*foot) + 500, "what is wrong is told over the window"
    assert_equal "x" * 100, File.binread(path)
  end

  # The window opens as large as the settings say, a whole number of times the console's screen.
  def assert_the_window_opens_the_size_it_was_left_at(exe, dir)
    settings = File.join(dir, "scale.txt")
    File.write(settings, "scale = 5\n")
    window, = picture_of_window(exe, dir, [], frames: 5, options: ["--settings-file", settings])
    default, = picture_of_window(exe, dir, [], frames: 5)

    assert_equal [1200, 800], [window.width, window.height]
    assert_equal [720, 480], [default.width, default.height], "and 3x when it has been told nothing"
  end

  # The settings file chooses which key is which console button: the key it names is the button, and
  # the key that was the button no longer is.
  def assert_the_keys_can_be_chosen_in_the_settings_file(exe, dir)
    settings = File.join(dir, "keys.txt")
    File.write(settings, "key.a = Q\nkey.b = Space\nkey.b = Left Alt\n")
    held_q = play_window(exe, dir, ["0", "0 keydown:Q", "0", "0", "0", "0 keyup:Q"], frames: 12, options: ["--settings-file", settings])
    tapped_x = play_window(exe, dir, ["0", "0 key:X"], frames: 12, options: ["--settings-file", settings])
    second_key = play_window(exe, dir, ["0", "0 keydown:Left_Alt", "0", "0 keyup:Left_Alt"], frames: 12, options: ["--settings-file", settings])

    assert_operator held_q.variables[:held_a], :>=, 3, "Q should be A now"
    assert_equal 0, tapped_x.variables[:held_a], "and X is not"
    assert_operator second_key.variables[:held_b], :>=, 1, "a button's second key works as well"
    assert_equal 0, tapped_x.variables[:held_b]
    assert_empty held_q.said.lines.grep(/cannot use/), "a file like that is nothing to complain of"
  end

  # A script holds a console button by pressing a key it has; a button with no key cannot be held
  # from the keyboard at all, and the script stops and says so rather than playing on without it.
  def assert_a_script_cannot_hold_a_button_with_no_key(exe, dir)
    settings = File.join(dir, "no-a.txt")
    File.write(settings, "key.a = none\n")
    _printed, said, status = Open3.capture3(NO_SCREEN_OR_SPEAKER, exe, "--scripted-keys", "3", "--settings-file", settings,
                                            stdin_data: "0\n1\n0\n")

    refute_predicate status, :success?
    assert_match(/A has no key/, said)
  end

  def settings_lines(path) = File.readlines(path, chomp: true).reject { |line| line.empty? || line.start_with?("#") }

  # What a player changes is written back to the file, every setting, and the next run opens that
  # way.
  def assert_a_changed_setting_is_written_to_the_file_and_read_back(exe, dir)
    settings = File.join(dir, "kept.txt")
    play_window(exe, dir, ["0 hotkey:fullscreen hotkey:frame_rate hotkey:mute"], frames: 5, options: ["--settings-file", settings])

    kept = settings_lines(settings)
    assert_includes kept, "fullscreen = on"
    assert_includes kept, "frame_rate = off"
    assert_includes kept, "mute = on"
    assert_includes kept, "scale = 3"
    assert_includes kept, "key.select = Right Shift"
    assert_includes kept, "pad.a = east"
    assert_includes kept, "hotkey.pause = P"
    refute_path_exists "#{settings}.writing"

    # A run that changes nothing writes nothing: the file is as it was left, down to the second.
    before = File.mtime(settings)
    sleep 0.05
    play_window(exe, dir, [], frames: 5, options: ["--settings-file", settings])
    assert_equal before, File.mtime(settings)

    # A window left fullscreen opens fullscreen.
    assert_equal 5, play_window(exe, dir, [], frames: 5, options: ["--settings-file", settings]).variables[:frames]

    # The next run opens with the frame rate hidden: its corner of the window is as black as the
    # game's picture. (And a window told nothing has it, which is how the corner is told.)
    File.write(settings, File.read(settings).sub("fullscreen = on", "fullscreen = off"))
    shown, = picture_of_window(exe, dir, [], frames: 40)
    hidden, = picture_of_window(exe, dir, [], frames: 40, options: ["--settings-file", settings])
    corner = [(shown.width - 140)...(shown.width - 10), 0...50]
    assert_operator shown.text_in(*corner), :>, 50, "the frame rate shows to begin with, its number written in it"
    assert_equal 0, hidden.lit_in(*corner), "and not when the settings say not"
  end

  # A file that cannot be used is said in plain words, on the error stream and in a box over the
  # picture as the window opens, never a pop-up of the system's, and the window opens anyway, as it
  # starts.
  def assert_a_file_that_cannot_be_used_is_said_and_the_game_plays_on(exe, dir)
    plain_window, plain_run = picture_of_window(exe, dir, [], frames: 20)
    garbage = File.join(dir, "garbage.txt")
    File.write(garbage, "{\"this\": \"is not settings\"}\nvolume = loud\nkey.a = Nonesuch\n")
    folder = File.join(dir, "a-folder.txt")
    Dir.mkdir(folder)

    garbage_window, from_garbage = picture_of_window(exe, dir, [], frames: 20, options: ["--settings-file", garbage])
    from_folder = play_window(exe, dir, [], frames: 20, options: ["--settings-file", folder])

    assert_equal game_saw(plain_run), game_saw(from_garbage)
    assert_match(/cannot use some of the settings file/, from_garbage.said)
    assert_match(/Line 2: volume is a whole number/, from_garbage.said)
    assert_match(/Line 3: "Nonesuch" is not a key's name/, from_garbage.said)
    middle = [40...400, 100...400]
    assert_operator garbage_window.lit_in(*middle), :>, plain_window.lit_in(*middle) + 10_000,
                    "what was wrong is said over the picture, for a player with no terminal"
    answered, _, told = told_in_window(exe, dir, ["0", "0 key:X"], frames: 20, options: ["--settings-file", garbage])
    assert_equal plain_window.lit_in(*middle), answered.lit_in(*middle), "a button pressed answers it, as its OK does"
    assert_equal 1, told.size, "one box, and no pop-up of the system's: #{told.inspect}"
    assert_match(/\AThe settings file: .*Line 2: volume is a whole number/, told.first)
    assert_equal game_saw(plain_run), game_saw(from_folder)
    assert_match(/The window cannot read .*a-folder\.txt/, from_folder.said)
  end

  # The game's own file keeps only what it says and what changed while the game played, so a later
  # change to the player's file still reaches the game.
  def assert_the_players_file_and_the_games_file_are_read_and_the_games_wins(exe, dir)
    home = File.join(dir, "settings-home")
    # A Mac keeps a program's files under Library/Application Support in the person's folder; Linux
    # keeps settings in vblank's folder of the one it is told.
    programs = RUBY_PLATFORM.include?("darwin") ? File.join(home, "Library", "Application Support") : home
    everyones = File.join(programs, "vblank", "(all games)", "settings.txt")
    games = File.join(programs, "vblank", "WINDOWED", "settings.txt")
    env = { "XDG_DATA_HOME" => home, "CFFIXED_USER_HOME" => home, "XDG_CONFIG_HOME" => (home unless RUBY_PLATFORM.include?("darwin")) }
    use = ->(lines = [], **more) { picture_of_window(exe, dir, lines, frames: 5, options: ["--usual-settings"], env: env, **more) }

    # A scripted run that was not asked for them leaves the player's files alone.
    play_window(exe, dir, ["0 hotkey:mute"], frames: 3, env: env, own_settings: false)
    refute_path_exists everyones

    # Nothing yet: a change makes the player's file.
    use.call(["0 hotkey:mute"])
    assert_includes settings_lines(everyones), "mute = on"

    # The player's file is read; the game's, once there is one, is read over it.
    FileUtils.mkdir_p(File.dirname(games))
    File.write(everyones, "scale = 4\nfast_forward_speed = 6\n")
    assert_equal 960, use.call.first.width
    File.write(games, "scale = 5\n")
    assert_equal 1200, use.call.first.width
    File.write(games, "scale = 5\nfast_forward_speed = 7\n")
    before = File.read(everyones)
    use.call(["0 hotkey:frame_rate"])
    assert_includes settings_lines(games), "frame_rate = off"
    assert_includes settings_lines(games), "scale = 5"
    assert_includes settings_lines(games), "fast_forward_speed = 7"
    assert_empty settings_lines(games).grep(/^(volume|mute|key\.|pad\.|hotkey\.)/), "the game's file keeps only its own"
    assert_equal before, File.read(everyones), "the player's file is left as it was"

    # A key the player gives A in the shared file afterwards is A in this game too.
    File.write(everyones, "#{before}key.a = Q\n")
    _window, held_q = use.call(["0", "0 keydown:Q", "0", "0 keyup:Q"])
    assert_operator held_q.variables[:held_a], :>=, 1, "the player's file still reaches the game"

    assert_settings_follow_the_folders(exe, dir)
  end

  # $XDG_CONFIG_HOME names where settings go, and carries the player's old file across, once. A
  # folder named with --config-dir takes the place of all of it.
  def assert_settings_follow_the_folders(exe, dir)
    old_place = File.join(dir, "old-home")
    programs = RUBY_PLATFORM.include?("darwin") ? File.join(old_place, "Library", "Application Support") : old_place
    old_file = File.join(programs, "vblank", "(all games)", "settings.txt")
    FileUtils.mkdir_p(File.dirname(old_file))
    File.write(old_file, "key.a = Q\n")
    config = File.join(dir, "xdg-config")
    env = { "XDG_DATA_HOME" => old_place, "CFFIXED_USER_HOME" => old_place, "XDG_CONFIG_HOME" => config }
    carried = File.join(config, "vblank", "(all games)", "settings.txt")

    _window, moved = picture_of_window(exe, dir, ["0", "0 keydown:Q", "0", "0 keyup:Q", "0 hotkey:mute"], frames: 8,
                                       options: ["--usual-settings"], env: env)
    assert_operator moved.variables[:held_a], :>=, 1, "the old file's key came with it"
    assert_includes settings_lines(carried), "mute = on"
    assert_equal "key.a = Q\n", File.read(old_file), "and the old file is left as it was"

    named = File.join(dir, "named-config")
    play_window(exe, dir, ["0 hotkey:mute"], frames: 3, options: ["--config-dir", named], env: env, own_settings: false)
    assert_includes settings_lines(File.join(named, "(all games)", "settings.txt")), "mute = on"
    assert_includes settings_lines(carried), "mute = on", "the usual file is not touched"
  end

  # The menu is drawn over the picture once it is opened (the game's own is black there), its
  # headings written along the top; the frame rate is in the corner; the pause says so; the window
  # of the game's variables draws when it is opened; and none of them is the game's.
  def assert_the_menu_is_drawn_over_the_picture(exe, dir)
    window, = picture_of_window(exe, dir, [], frames: 20)
    opened_menu, = picture_of_window(exe, dir, ["0", "0 hotkey:menu"], frames: 20)
    bar = [0...(window.width / 2), 0...20] # the frame rate is in the right half

    assert_equal 0, window.lit_in(*bar), "the menu opens only when it is asked for"
    assert_operator opened_menu.lit_in(*bar), :>, window.width * 5, "the menu's bar should be along the top"
    assert_operator opened_menu.text_in(0...200, 0...20), :>, 30, "with its headings written in it"

    paused, = picture_of_window(exe, dir, ["0", "0 hotkey:pause"], frames: 20)
    corner = [(window.width - 140)...(window.width - 10), 0...100]
    assert_operator paused.lit_in(*corner), :>, window.lit_in(*corner), "a pause says PAUSED under the frame rate"

    middle = [40...400, 100...400]
    variables, played = picture_of_window(exe, dir, ["0 panel:variables hotkey:pause"], frames: 20)
    assert_operator variables.lit_in(*middle), :>, window.lit_in(*middle) + 10_000
    assert_equal 0, played.variables.values_at(*BUTTONS_HELD).sum, "opening a window of the menu is not a button"
  end

  # The menu holds the game while it is open, and the keys that work it are not the game's: Down and
  # Return are the console's Down and Start, and here they move to Resume and choose it. The game has
  # played its frames and seen no button. Quit in the menu stops the play, and so does Escape.
  def assert_the_menu_holds_the_game_and_keeps_its_keys(exe, dir)
    plain = play_window(exe, dir, [], frames: 20)
    resumed = play_window(exe, dir, ["0", "0 hotkey:menu", "0 key:Down", "0", "0 key:Return"], frames: 20)
    gone_back_to = play_window(exe, dir, ["0", "0 key:F1", "0 keydown:Right", "0", "0 keyup:Right", "0 key:F1"], frames: 20)

    assert_equal game_saw(plain), game_saw(resumed), "the menu's keys never reach the game"
    assert_equal game_saw(plain), game_saw(gone_back_to), "and an arrow held in it is not held in the game"
    let_go = play_window(exe, dir, ["0 keydown:Right", "0", "0 key:F1", "0 keyup:Right", "0 key:F1"], frames: 20)
    assert_operator let_go.variables[:held_right], :<, 5, "an arrow let go of while the menu is open is let go of in the game"

    quit = play_window(exe, dir, ["0", "0 hotkey:menu", "0 key:Down", "0 key:Down", "0 key:Down", "0 key:Return"], frames: 20)
    escaped = play_window(exe, dir, ["0", "0", "0 key:Escape"], frames: 20)
    assert_operator quit.variables[:frames], :<, 5, "Quit stops the play"
    assert_operator escaped.variables[:frames], :<, 5, "Escape stops the play"
  end

  # Save states: F5 saves the quick one and F9 puts it back, between two frames, so the game's count
  # goes back to what it was when F5 was pressed. The menu does the same with a slot: the Save
  # heading's Slot 2, then the Load heading's Slot 2. States are files beside the save asked for
  # (--save-file), and a state another game wrote is refused in plain words and the game plays on.
  def assert_save_states_are_kept_beside_the_save_and_put_back(exe, dir)
    folder = File.join(dir, "states-#{rand(1 << 30)}")
    FileUtils.mkdir_p(folder)
    options = ["--save-file", File.join(folder, "save.sav")]
    plain = play_window(exe, dir, [], frames: 40, options: options)
    quick = play_window(exe, dir, [*["0"] * 9, "0 key:F5", *["0"] * 9, "0 key:F9"], frames: 40, options: options)

    quick_file = Dir.glob(File.join(folder, "*state-quick")).first
    assert quick_file, "the quick state is a file beside the save"
    start = File.basename(quick_file).delete_suffix("state-quick")
    assert_equal "#{VBlank::Cartridge::GameCode.for('WINDOWED')}-", start, "named with the game's code, so games sharing a folder keep apart"
    assert_operator quick.variables[:frames], :<, plain.variables[:frames] - 5, "the count went back to where F5 was pressed"
    assert_match(/Loaded the quick slot/, quick.said)
    to_save = ["0", "0 hotkey:menu", *["0 key:Right"] * 5, "0 key:Down", "0 key:Down", "0 key:Down", "0 key:Return"]
    play_window(exe, dir, [*to_save, *["0"] * 6], frames: 40, options: options)
    assert_path_exists File.join(folder, "#{start}state-2")

    to_load = ["0", "0 hotkey:menu", *["0 key:Right"] * 6, "0 key:Down", "0 key:Down", "0 key:Down", "0 key:Return"]
    loaded = play_window(exe, dir, [*["0"] * 25, *to_load], frames: 50, options: options)
    assert_match(/Loaded slot 2/, loaded.said)

# F5 while paused is done at once, with no resume: the pause lets one frame play (as a step does) to the
    # boundary where a state is taken, and holds again.
    FileUtils.rm_f(quick_file)
    held = play_window(exe, dir, ["0", "0", "0 hotkey:pause", "0 key:F5", "0", "0", "0"], frames: 12, options: options)
    assert_match(/Saved to the quick slot/, held.said)
    assert_path_exists quick_file
    assert_operator held.variables[:frames], :<=, 5, "the game stayed paused after the state was taken"

    File.write(File.join(folder, "#{start}state-3"), "vblank-state 1\nbuild gba 0123456789abcdef\n")
    refused = play_window(exe, dir, [*["0"] * 3, "0 hotkey:menu", *["0 key:Right"] * 6, *["0 key:Down"] * 4, "0 key:Return"], frames: 30,
                                    options: options)
    assert_match(/another build/, refused.said)
    assert_equal 30, refused.variables[:frames]
  end

  # The frame time is the developer's own reading, and shows in the corner with the frame rate hidden.
  def assert_the_frame_time_shows_without_the_frame_rate(exe, dir)
    settings = File.join(dir, "frame-time.txt")
    File.write(settings, "frame_rate = off\nframe_time = on\n")
    shown, = picture_of_window(exe, dir, [], frames: 40, options: ["--settings-file", settings])
    corner = [(shown.width - 200)...(shown.width - 10), 0...50]

    assert_operator shown.text_in(*corner), :>, 50, "the frame time is written in the corner"
  end

  # Developer, Game variables opens a window of the game's variables over the game as it plays, in
  # the top left corner; letters typed find a name, and are not the game's buttons; Show frame time,
  # under it, is a setting the file keeps.
  def assert_the_game_variables_window_lists_and_finds_them(exe, dir)
    to_variables = ["0", "0 hotkey:menu", "0 key:Left", "0 key:Down", "0 key:Return"]
    plain, = picture_of_window(exe, dir, [], frames: 20)
    listed, = picture_of_window(exe, dir, [*to_variables, "0", "0"], frames: 20)
    found, typed = picture_of_window(exe, dir, [*to_variables, "0 key:Z", "0 key:Z", "0 key:Q"], frames: 20)
    rows = [16...260, 90...340] # under the window's heading, where its lines are

    assert_operator listed.text_in(*rows), :>, plain.text_in(*rows) + 500, "a line is written for each variable"
    assert_operator found.text_in(*rows), :<, listed.text_in(*rows) / 4, "no name has zzq in it"
    assert_equal 0, typed.variables[:held_b], "Z typed into the window is not the game's B"
    assert_operator typed.variables[:frames], :>, 10, "the game plays on under the window"

    settings = File.join(dir, "developer.txt")
    File.write(settings, "")
    play_window(exe, dir, ["0", "0 hotkey:menu", "0 key:Left", "0 key:Down", "0 key:Down", "0 key:Return"], frames: 20,
                          options: ["--settings-file", settings])
    assert_includes settings_lines(settings), "frame_time = on"
  end

  public

  # The same game for another computer, built from this one: zig carries the C library of each, and
  # SDL is compiled for each from its own source. These are only built here, not run — nothing
  # here can run them — so what is checked is that each is a program for the computer it was asked
  # for, read off the first bytes of the file the way that computer reads them.
  WINDOWS_PROGRAM = "MZ".b
  LINUX_PROGRAM = "\x7FELF".b
  ELF_MACHINE = { linux: 0x3E, linux_arm: 0xB7 }.freeze # x86-64 and 64-bit ARM, at byte 18

  def test_a_program_for_windows_and_for_linux_is_built_from_here
    Dir.mktmpdir do |dir|
      windows = Native.new.build_desktop(PongGame::GAME, File.join(dir, "pong.exe"), target: :windows, err: nil)
      assert_equal WINDOWS_PROGRAM, File.binread(windows, 2)

      ELF_MACHINE.each do |target, machine|
        linux = Native.new.build_desktop(PongGame::GAME, File.join(dir, "pong-#{target}"), target: target, err: nil)
        head = File.binread(linux, 20)
        assert_equal LINUX_PROGRAM, head[0, 4], "#{target} is a Linux program"
        assert_equal machine, head.byteslice(18, 2).unpack1("v"), "#{target} is for the processor asked for"
      end
    end
  end

  # A stripped program is the same program with its debugging data left out, which is most of a
  # Linux file. SDL and the menu are libraries of their own, so the data has to go at the link.
  def test_a_stripped_program_is_a_fraction_of_the_size_and_still_a_program
    Dir.mktmpdir do |dir|
      whole = Native.new.build_desktop(PongGame::GAME, File.join(dir, "whole"), target: :linux, err: nil)
      stripped = Native.new.build_desktop(PongGame::GAME, File.join(dir, "stripped"), target: :linux, strip: true, err: nil)

      assert_operator File.size(stripped), :<, File.size(whole) / 3
      assert_equal LINUX_PROGRAM, File.binread(stripped, 4)
    end
  end

  private

  # +held+ buttons as one line of the program's input: the first player's alone, since these runs
  # press no other player's (IR::Buttons::PassButtons#headless_input_line writes the same then).
  def buttons_line(held) = VBlank::IR::Buttons.mask(held)

  # What a run of the game with its window (on SDL's stand-in display) printed at its end, with
  # keys pressed from +presses+.
  def variables_after(exe, frames, presses, *options, env: {})
    input = (1..frames).map { |frame| "#{buttons_line(presses.fetch(frame, []))}\n" }.join
    printed = Computer::ProgramRun.run(exe, args: ["--scripted-keys", frames, *options], input: input,
                                           env: NO_SCREEN_OR_SPEAKER.merge(env))
    Native::HeadlessRun.variables_in(printed.lines.map(&:chomp))
  end

  # Told a file (--save-file), it leaves the save there, with nothing beside it: the new file it
  # writes first has taken the save file's place. Started again, it reads the file before the
  # game starts, so the count carries on from where it was.
  def assert_keeps_its_save_in_the_file_it_is_told(exe, path, saved)
    assert_equal 9, variables_after(exe, KEPT_FRAMES, KEPT_RUN, "--save-file", path)[:best]

    assert_equal saved.to_sav, File.binread(path)
    refute_path_exists "#{path}.writing"
    assert_equal 11, variables_after(exe, 5, { 3 => %i[a] }, "--save-file", path)[:best]
  end

  # The file is written soon after the game saves, and not only as the window closes: A is
  # pressed on the third frame of a run with hours left in it, the file holds the count that
  # press made within a few seconds, and only then is the program stopped — the way a crash
  # stops one, with no chance to write anything. (The file is there before the press, holding
  # the 5 a new cartridge is given as the game starts, so it is the count that is waited for.)
  def assert_writes_its_save_while_it_is_still_running(exe, path)
    keys = "#{path}.keys"
    File.write(keys, "0\n0\n#{buttons_line(%i[a])}\n")
    pid = Process.spawn(NO_SCREEN_OR_SPEAKER, exe, "--scripted-keys", "1000000", "--save-file", path,
                        in: keys, out: File::NULL, err: File::NULL)
    count = -> { File.exist?(path) && SaveImage.read_sav(path).word(VBlank::IR::SaveLayout.save_var_at(0)) }
    # Only catches a save that never comes: a run that passes stops waiting the moment it does.
    give_up = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 20
    sleep 0.05 until count.call == 7 || Process.clock_gettime(Process::CLOCK_MONOTONIC) > give_up

    assert_equal 7, count.call, "the save file should hold the count while the game is still running"
    assert_nil Process.wait(pid, Process::WNOHANG), "and the game should still be running"
  ensure
    if pid
      Process.kill(:KILL, pid)
      Process.wait(pid)
    end
  end

  # The save is in a folder named for the game, under +home+, and holds what the interpreter's does.
  def assert_keeps_its_save_among_the_files_of_whoever_plays(exe, home, saved)
    FileUtils.mkdir_p(home)
    variables_after(exe, KEPT_FRAMES, KEPT_RUN, env: { "CFFIXED_USER_HOME" => home, "XDG_DATA_HOME" => home })
    found = Dir.glob(File.join(home, "**", "save.sav"))

    assert_equal 1, found.length, "one save file should be under #{home}: #{Dir.glob(File.join(home, '**', '*')).inspect}"
    assert found.first.end_with?(File.join("vblank", "KEEPER", "save.sav")), "the folder should be the game's: #{found.first}"
    assert_equal saved.to_sav, File.binread(found.first)
  end

  # A file there that is not as big as the game's save memory is another game's, or damaged: the
  # game does not start, says why, and leaves the file as it is.
  def assert_refuses_a_file_that_is_not_its_save(exe, path)
    File.binwrite(path, "x" * 100)
    _printed, said, status = Open3.capture3(NO_SCREEN_OR_SPEAKER, exe, "--scripted-keys", "2", "--save-file", path,
                                            stdin_data: "0\n0\n")

    refute_predicate status, :success?
    assert_match(/is not a save of this game, whose save is 32768 bytes/, said)
    assert_equal "x" * 100, File.binread(path)
  end

  # Started with --headless it plays a recorded run with no window, and shows the interpreter's
  # picture pixel for pixel.
  def assert_runs_headless_like_the_interpreter(exe)
    input = (1..FRAMES).map { |frame| "#{buttons_line(RUN.fetch(frame, []))}\n" }.join
    program = Native.new.checked_program(PongGame::GAME, err: nil)
    actual = parse_snapshots(Computer::ProgramRun.run(exe, args: ["--headless", FRAMES, "--every-picture"], input: input), program)
    expected = reference_snapshots(program, frames: FRAMES, buttons: RUN)

    assert_equal expected.map(&:heading), actual.map(&:heading)
    assert_same_moments(program, expected, actual, :desktop)
  end

  # Started with its window (on SDL's stand-in display) and keys pressed from a script: each
  # press is a key event through SDL, onto the gamepad the keyboard is, and round the window's own
  # frame loop — the way in that --headless goes round. A key held for several frames must still
  # count once, so the music ends up off, the difficulty screen is opened and left, and the cpu
  # paddle is at NORMAL's speed — where the interpreter ends given the same buttons.
  def assert_keys_work_the_menus_through_the_window(exe)
    input = (1..MENU_FRAMES).map { |frame| "#{buttons_line(MENU_RUN.fetch(frame, []))}\n" }.join
    printed = Computer::ProgramRun.run(exe, args: ["--scripted-keys", MENU_FRAMES], input: input, env: NO_SCREEN_OR_SPEAKER)
    program = Native.new.checked_program(PongGame::GAME, err: nil)
    expected = reference_snapshots(program, frames: MENU_FRAMES, buttons: MENU_RUN).last.variables

    assert_equal [0, 0], expected.values_at(:music_on, :state), "the run should turn the music off and come back to the title"
    assert_empty variable_differences(expected, Native::HeadlessRun.variables_in(printed.lines.map(&:chomp)))
  end

  # Asked for its frame times, it says on the error stream what paced the frames and how far
  # apart the pictures were handed over, which is the only way to see a stutter without looking
  # at a screen. The stand-in display says nothing of its rate, so it is told to pace as for a
  # monitor that refreshes sixty times a second: the monitor then paces the game, a picture every
  # sixtieth of a second, and a second's worth of frames takes about a second.
  def assert_says_how_evenly_its_pictures_were_shown(exe)
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    _printed, said, status = Open3.capture3(NO_SCREEN_OR_SPEAKER, exe, "--scripted-keys", "60", "--frame-times",
                                            "--refresh-rate", "60", stdin_data: "0\n" * 60)
    took = Process.clock_gettime(Process::CLOCK_MONOTONIC) - started

    assert_predicate status, :success?, said
    assert_match(/^pacing: the monitor, 1 refreshes a picture/, said)
    assert_match(/^uneven \(more than 2 ms from the middle\): \d+/, said)
    # Held from below alone: a busy computer can only hand pictures over later, so a bound from
    # above would fail for the machine's load, and pictures handed over faster than the monitor
    # shows them, or sixty frames in under a second, fail on any machine.
    middle = said[/^pictures: 60, [\d.]+ to [\d.]+ ms apart, ([\d.]+) in the middle$/, 1]
    assert_operator middle.to_f, :>=, (1000.0 / 60) - 1.5, "the pictures should be a sixtieth of a second apart: #{said}"
    assert_operator took, :>, 0.8, "sixty frames should take about a second"
  end

  # Started normally, with SDL's stand-in display so it needs no screen, it opens its window and
  # is still running a couple of seconds later: nothing stops it but being told to.
  def assert_keeps_running_with_its_window(exe)
    pid = Process.spawn(NO_SCREEN_OR_SPEAKER, exe, err: File::NULL)
    sleep 2
    stopped = Process.wait(pid, Process::WNOHANG)

    assert_nil stopped, "the game stopped on its own"
  ensure
    if pid && stopped.nil?
      Process.kill(:KILL, pid)
      Process.wait(pid)
    end
  end

  # The only libraries it reaches for are the operating system's own: SDL is inside it.
  def assert_needs_nothing_installed(exe)
    libraries = `otool -L #{exe}`.lines.drop(1).map { |line| line.strip.split(" ").first }

    assert_empty libraries.reject { |lib| lib.start_with?("/System/Library/", "/usr/lib/") }
  end
end
