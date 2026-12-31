# frozen_string_literal: true

module VBlank
  module Live
    # A window to play a game in: the device Session shows a game on when a person is playing it.
    # The window, the keyboard and the clock are SDL3's, a C library every desktop has a build of,
    # reached through Fiddle, Ruby's own way of calling a C library: no C of this library's to
    # compile.
    #
    # The picture goes into the window as it is. The console keeps a color in fifteen bits, five
    # each of red, green and blue with red lowest, and SDL takes exactly that (its XBGR1555
    # format), so a picture is packed two bytes a pixel and handed over, then scaled up with each
    # pixel kept square and sharp. The window can be made any size; the picture keeps its shape,
    # with bars where the window is the wrong shape for it.
    #
    # The keys are the player's, kept in the settings file the desktop build keeps them in
    # (Settings, SettingsFile), and to begin with as mGBA and the desktop build have them: the
    # arrows are the pad, X is A, Z is B, Enter is Start, Backspace is Select, A and S are the
    # shoulder buttons L and R; on a console that has them, W and Q are X and Y and the C key is C.
    # A gamepad plugged in plays too (PAD_BUTTONS). In a game for several players each one is the
    # next player until the menu gives it another, and player 2 has keys of their own on the
    # keyboard.
    #
    # As in the desktop build, P pauses and carries on, Tab held fast forwards, F3, F11 and M
    # switch the frame rate, fullscreen and mute, and F1 opens the menu (Menu, WindowMenu), which
    # holds the game while it is open; so does the key above Tab, and on a gamepad the guide
    # button, or Back and Start together. Escape, or closing the window, stops the play.
    #
    # The menu is drawn over the picture in the window's own pixels, not the game's: the picture is
    # the console's few pixels made big and square, and the menu over it is as sharp as the screen
    # can show, a Retina screen's two pixels a point included (the window asks SDL for them). Menu
    # gives where each box and word goes; the boxes are drawn here as triangles with their edges
    # faded over a pixel, so a round corner is not jagged, and each letter is copied out of the menu
    # font's picture (Graphics::MenuFont), which is put on the screen's card when the window
    # opens. What could not be used in the settings file is said over the picture as well as on the
    # terminal, and what a shell tells the player (#tell_in_box) at the foot, until a button is pressed.
    #
    # The sound goes to the computer's speaker through an SDL audio stream, a queue the speaker
    # plays from at its own steady rate while the game puts a frame's samples in at the end of
    # each pass. The window reports how much is waiting (#sound_waiting), and the session paces the
    # play by it, so the game keeps the speaker's time and the queue holds steady at a few frames:
    # one clock, the speaker's, and nothing to drift. A game far ahead of the speaker — played
    # uncapped — has the frames past a few thrown away. A computer with no sound plays the game
    # silent, on the session's clock.
    class SDL
      # SDL3 or Fiddle could not be found, said in plain words with what to install.
      class Missing < StandardError; end

      # SDL could not do something it was asked, said with SDL's own words.
      class Failed < StandardError; end

      # Where SDL3 is looked for when neither +library:+ nor VBLANK_SDL3 names it: the names each
      # system's loader finds by itself, then the folders Homebrew installs into on a Mac.
      # On Windows, the bare name, which the loader looks for beside Ruby and on path, and then the
      # folder RubyInstaller's build tools (MSYS2) install their libraries into, where
      # `ridk exec pacman -S mingw-w64-ucrt-x86_64-sdl3` puts it.
      def self.libraries(windows: Gem.win_platform?)
        return %w[libSDL3.dylib libSDL3.0.dylib libSDL3.so.0 libSDL3.so /opt/homebrew/lib/libSDL3.dylib
                  /usr/local/lib/libSDL3.dylib] unless windows

        ["SDL3.dll", *msys2_sdl3]
      end

      # SDL3.dll in RubyInstaller's MSYS2, when this Ruby is a RubyInstaller one with it installed.
      def self.msys2_sdl3
        return [] unless defined?(RubyInstaller::Runtime)

        [File.join(RubyInstaller::Runtime.msys2_installation.msys_path, "ucrt64", "bin", "SDL3.dll")]
      rescue StandardError
        [] # no MSYS2 set up for this Ruby
      end

      # How to install SDL3 on the system asking.
      def self.install_line(windows: Gem.win_platform?)
        return "On macOS, run `brew install sdl3`. On Debian or Ubuntu, run `apt install libsdl3-dev`." unless windows

        "On Windows, run `ridk exec pacman -S mingw-w64-ucrt-x86_64-sdl3`. Or download " \
          "SDL3-<version>-win32-x64.zip from https://github.com/libsdl-org/SDL/releases and set VBLANK_SDL3 to " \
          "the path of the SDL3.dll in it."
      end

      LIBRARIES = Ractor.make_shareable(libraries)
      INSTALL_LINE = install_line.freeze

      # SDL's own numbers, from its headers.
      INIT_VIDEO = 0x20
      WINDOW_RESIZABLE = 0x20
      WINDOW_HIGH_PIXEL_DENSITY = 0x2000 # A Retina screen's own pixels, not one a point
      PIXELFORMAT_XBGR1555 = 0x15530f02
      PIXELFORMAT_ABGR8888 = 0x16762004 # Red, green, blue, opacity: a byte each, in that order
      TEXTUREACCESS_STATIC = 0
      TEXTUREACCESS_STREAMING = 1
      SCALEMODE_NEAREST = 0
      SCALEMODE_LINEAR = 1
      LOGICAL_PRESENTATION_DISABLED = 0
      LOGICAL_PRESENTATION_LETTERBOX = 2
      EVENT_QUIT = 0x100
      EVENT_WINDOW_CLOSE_REQUESTED = 0x210
      EVENT_KEY_DOWN = 0x300
      EVENT_KEY_UP = 0x301
      EVENT_MOUSE_BUTTON_DOWN = 0x401
      EVENT_MOUSE_WHEEL = 0x403
      KEY_SCANCODE_AT = 24 # Where in a key's event the key is, as a scancode (4 bytes)
      KEY_DOWN_AT = 36 # Where in a key's event it marks whether the key went down (1 byte)
      KEY_REPEAT_AT = 37 # Where it marks whether this is a held key heard again (1 byte)
      EVENT_BYTES = 128 # An SDL_Event is a union of at most this many bytes
      BLENDMODE_BLEND = 0x1 # What is drawn lets what is under it show through, as much as it is clear
      WINDOW_FLAGS_FULLSCREEN = 0x1
      INIT_AUDIO = 0x10
      AUDIO_S16 = 0x8010 # 16-bit samples, the low byte first
      SAMPLE_BYTES = 2 # Two bytes a sample
      SPEAKERS = 2 # The left's sample and the right's, a moment at a time
      MOMENT_BYTES = SAMPLE_BYTES * SPEAKERS
      AUDIO_DEVICE_DEFAULT_PLAYBACK = 0xFFFFFFFF

      # The most frames' worth of sound kept waiting before a frame is thrown away. Played live, the
      # speaker paces the play and keeps a few frames waiting (Session::SPEAKER_AHEAD_FRAMES), so
      # the queue grows past this only uncapped. Where the speaker runs out — a machine too slow for
      # the game — SDL plays silence until the next frame's sound comes, and nothing here adds any:
      # the speaker may still be playing what it took last, and silence put in then is a gap.
      SOUND_BEHIND_FRAMES = 6

      # How long a line for the player (#notice) is shown, in seconds: long enough to read twice.
      NOTICE_SECONDS = 5

      # Keys are SDL's scancodes, which name a place on the keyboard rather than a letter, so the
      # layout of the keyboard does not move them. Which key is each console button, and which is
      # each of the window's own (pause, fast forward, the menu...), is the player's settings
      # (Settings), the desktop build's starting ones until changed. These are the hotkeys' to
      # begin with, and the keys that work the menu, which cannot be changed.
      ESCAPE = Settings::ESCAPE
      PAUSE = Settings.starting_key(:pause) # P
      STEP = Settings.starting_key(:step) # N, while paused
      FAST_FORWARD = Settings.starting_key(:fast_forward) # Tab, held
      MENU = Settings.starting_key(:menu) # F1
      GRAVE = 53 # The key above Tab, which opens the menu too while no console button has it

      # The keys that save and load the quick state, by the names the menu writes them with
      # (WindowMenu::QUICK_SAVE_KEY, QUICK_LOAD_KEY), as SDL numbers them. An unknown name raises, so the
      # menu cannot name a key this window does not take.
      SCANCODES_BY_KEY_NAME = Ractor.make_shareable({ "F5" => 62, "F9" => 66 })
      QUICK_KEYS = Ractor.make_shareable({ SCANCODES_BY_KEY_NAME.fetch(WindowMenu::QUICK_SAVE_KEY) => :save,
                                           SCANCODES_BY_KEY_NAME.fetch(WindowMenu::QUICK_LOAD_KEY) => :load })
      KEY_CODES = Ractor.make_shareable({ up: 82, down: 81, left: 80, right: 79, enter: 40 })

      # A gamepad's buttons, by SDL's numbers for them (each one's place in Settings::PAD_BUTTONS),
      # and the console's button each is: the settings' (pad.a = east), and to begin with the
      # console's own layout, as the desktop build has it — A on the right (SDL's "east"), B below
      # it ("south"), the back and start buttons, the shoulders, the D-pad.
      PAD_SOUTH = 0 # SDL's numbers for a gamepad's buttons, from its headers
      PAD_EAST = 1
      PAD_BACK = 4
      PAD_START = 6
      PAD_LEFT_SHOULDER = 9
      PAD_RIGHT_SHOULDER = 10
      PAD_DPAD_UP = 11
      PAD_DPAD_DOWN = 12
      PAD_DPAD_LEFT = 13
      PAD_DPAD_RIGHT = 14
      PAD_BUTTONS = Ractor.make_shareable(Settings.pad_map { |setting| Settings::BUTTONS.find { |button| button.setting == setting }.pad })
      PAD_LEFT_X = 0 # SDL's numbers for the left stick's two ways
      PAD_LEFT_Y = 1
      # How far the stick goes each way is a number up to 32767. A stick at rest seldom reads
      # nought, so it moves the game only once pushed past this, about a third of the way.
      STICK_DEAD_ZONE = 10_000
      # The triggers: SDL's axes for them, by the windows' own numbers for them as gamepad buttons
      # (Settings::PAD_BUTTONS), and how far SDL reads one pulled all the way.
      TRIGGER_AXES = Ractor.make_shareable({ Settings::PAD_BUTTONS.index(:left_trigger) => 4,
                                             Settings::PAD_BUTTONS.index(:right_trigger) => 5 })
      TRIGGER_FULL = 32_767
      INIT_GAMEPAD = 0x2000
      EVENT_PAD_AXIS = 0x650 # A stick or a trigger moving
      PAD_AXIS_AT = 20 # Where in an axis's event the axis is (1 byte)...
      PAD_AXIS_VALUE_AT = 24 # ...and how far it is (2 bytes, with a sign)
      EVENT_PAD_BUTTON_DOWN = 0x651
      EVENT_PAD_BUTTON_UP = 0x652
      EVENT_GAMEPAD_ADDED = 0x653
      EVENT_GAMEPAD_REMOVED = 0x654
      PAD_ID_AT = 16 # Where in a pad's event its number is (4 bytes)
      PAD_BUTTON_AT = 20 # Where in a button's event the button is (1 byte)
      # The gamepad buttons the menu names (WindowMenu), by SDL's number: A and B are
      # the console's, east and south, as PAD_BUTTONS has them.
      PAD_CODES = Ractor.make_shareable({ guide: 5, back: PAD_BACK, start: PAD_START, dpad_up: PAD_DPAD_UP,
                                          dpad_down: PAD_DPAD_DOWN, dpad_left: PAD_DPAD_LEFT,
                                          dpad_right: PAD_DPAD_RIGHT, a: PAD_EAST, b: PAD_SOUTH })
      PAD_MENU_KEYS = Ractor.make_shareable(WindowMenu::MOVE_PAD.to_h do |name, key|
        [PAD_CODES.fetch(name), key]
      end)
      PAD_OPENERS = Ractor.make_shareable(WindowMenu::OPEN_PAD.map { |name| PAD_CODES.fetch(name) })
      PAD_OPENERS_TOGETHER = Ractor.make_shareable(WindowMenu::OPEN_PAD_TOGETHER.map do |name|
        PAD_CODES.fetch(name)
      end)

      # The console's buttons a gamepad holds: +down+, SDL's numbers for the buttons down on it, and
      # the left stick's two ways, up being below nought. +pads+ gives which console button each of
      # its buttons is, by SDL's number.
      def self.pad_buttons(down:, stick_x:, stick_y:, pads: PAD_BUTTONS)
        held = down.filter_map { |button| pads[button] }
        held << :right if stick_x > STICK_DEAD_ZONE
        held << :left if stick_x < -STICK_DEAD_ZONE
        held << :down if stick_y > STICK_DEAD_ZONE
        held << :up if stick_y < -STICK_DEAD_ZONE
        held.uniq
      end

      # Why a window opened at +screen+ ([width, height]; nil takes the picture's own size) refuses a
      # picture of +pixels+ given as +width+ by +height+, or nil when it shows it (#show). Headless
      # asks it too, so a picture this window refuses is not shown there.
      def self.picture_refusal_message(pixels, width, height, screen:)
        screen ||= [width, height]
        return nil if [width, height] == screen && pixels.length == width * height

        "The window shows a #{screen.join('x')} picture, and it was given a #{width}x#{height} picture of " \
          "#{pixels.length} pixels."
      end

      # The keys the menu is worked with while it is open, by scancode: the arrows, and Enter.
      MENU_KEYS = Ractor.make_shareable(WindowMenu::MOVE_KEYS.to_h do |name, key|
        [KEY_CODES.fetch(name), key]
      end)

      # Whether SDL3 can be found and loaded here, without opening anything.
      def self.available?(library: nil)
        binding_for(library)
        true
      rescue Missing
        false
      end

      # A window +scale+ times a +width+ by +height+ picture, titled +title+; nil +scale+ is the
      # settings'. +library+ names the SDL3 file to load, in place of looking for it. +menu+ false
      # is a window F1 opens no menu in, for a game that sets it to have none.
      #
      # +settings_file+ is where the player's settings are read from and written to: :usual, the
      # files the desktop build keeps too (SettingsFile); a path, that one file alone; or nil, none,
      # so the settings start as the desktop build's and nothing is written (as a test wants).
      # What a file holds that cannot be used is in #settings_problems.
      #
      # A window that cannot be opened all the way is closed again before the error comes out.
      #
      # +caption+ is what the title bar says, where that differs from the game's +title+, which the
      # settings are kept under: a watched playthrough says it is one, and keeps the game's settings.
      #
      # +state_folder_name+ names the folder (in the place the computer keeps a program's files, as for
      # a game's save) where the menu keeps save states: StateSlots.folder_name says it. Left out, the
      # window has no Save or Load in its menu and no F5 or F9, as in a match with other players.
      #
      # A window that offers save states records play too: F8 starts and stops a recording, into the
      # folder's recordings (InputRecorder).
      #
      # +game_controls+ is the keys and gamepad buttons the game adds to the layout, as the list of
      # numbers the game is built with (LiveGame#controls), nil for none: Settings says what is done
      # with them.
      #
      # +pixel_size+ is how many of the window's pixels, across and down, each of the picture's is
      # shown as at a scale of 1 (Console::Description#pixel_size): a game of big pixels hands over
      # a picture half the console's width and height, and its window is the console's size all the
      # same, the scale counted in the console's pixels as for any game.
      #
      # +buttons+ are the console's (Console::Description#buttons): the window reads and lists only
      # those, so a Genesis game's has C, and the Advance's has no X, Y or C.
      #
      # A game for two or more players is told of with #seat_players, before its first pass.
      def initialize(title:, scale: nil, width: 240, height: 160, pixel_size: 1, library: nil, menu: true, settings_file: nil,
                     config_dir: nil, caption: nil, state_folder_name: nil, game_controls: nil,
                     buttons: WindowMenu::ADVANCE_BUTTONS, keeper: nil)
        @sdl = self.class.binding_for(library)
        @keeper = keeper
        @title = title
        @config_dir = config_dir
        @settings_file_asked = settings_file
        @closed = false
        @has_menu = menu
        take_picture_size(width, height, pixel_size)
        read_player_settings(game_controls, buttons)
        scale ||= @player_settings.window.scale
        @kept_from_game = [] # keys pressed for the menu, kept from the game until they come up
        @pads = {} # the gamepads plugged in, by SDL's number for each
        @seats = Seats.new # the player each of them is
        @several_players = false # a game for two or more (#seat_players)
        @pad_down = Hash.new { |downs, id| downs[id] = [] } # the buttons down on each, as SDL reported
        @pad_kept = [] # gamepad buttons pressed for the menu, kept from the game until they come up
        @second = SecondCounts.new(now)
        @frame_rate = 0 # pictures shown in the last whole second
        @frame_work = nil # the game's work a pass over the last whole second, in milliseconds, as words
        @caption = caption || title
        @notice = nil # the line #notice shows, until @notice_ends on #now's clock
        self.picture_limit = nil
        begin
          open_window(@caption, scale)
        rescue Failed
          close
          raise
        end
        @recordings = make_recordings_window
        @states = states_in(state_folder_name) if menu && state_folder_name
        @save_file = save_file_in(state_folder_name) if state_folder_name
        @recorder = recorder_in(state_folder_name) if menu && state_folder_name
        make_menu(scale)
        @sdl.SDL_SetWindowFullscreen(@window, 1) if @settings.fullscreen
      end

      # The window fitted to the game it will play, once it is known: a window opened before its game
      # was built (vblank run opens it at once, at the console's size, while a helper process builds
      # the game) takes the game's picture size and its own keys here (#initialize's +width+,
      # +height+, +pixel_size+, +game_controls+ and +buttons+). The settings file is read again with
      # the game's keys, so what it says about them is used; the size the window is played at is
      # kept. Gives back #settings_problems_message for the file as read now.
      def fit_game(width:, height:, pixel_size: 1, game_controls: nil, buttons: WindowMenu::ADVANCE_BUTTONS)
        write_settings if @player_settings.unwritten?
        scale = @settings.scale
        if [width, height, pixel_size] != [@width, @height, @shown_width / @width]
          take_picture_size(width, height, pixel_size)
          @sdl.SDL_DestroyTexture(@texture)
          make_picture_texture
          @sdl.SDL_SetWindowSize(@window, @shown_width * scale, @shown_height * scale)
        end
        read_player_settings(game_controls, buttons)
        make_menu(scale)
        settings_problems_message
      end

      # --- save states (Session says when they are taken) ---

      # The states' places in the folder called +name+, or nil when the computer will not make it.
      private def save_file_in(name)
        folder = pref_folder(name)
        SaveFile.new(folder: folder) if folder
      end

      private def states_in(name)
        folder = pref_folder(name)
        StateSlots.new(folder: folder) if folder
      end

      private def recorder_in(name)
        folder = pref_folder(name)
        return nil unless folder

        InputRecorder.new(folder: File.join(folder, InputRecorder::FOLDER), title: @title, on_notice: ->(words) { notice(words) },
                          keeper: @keeper)
      end

      # What records this window's play (Session calls it at each frame), or nil where it records
      # none.
      def input_recorder = @recorder

      # Whether the recordings screen is up.
      def recordings_open? = !!@recordings&.open?

      # The screen of recordings, nil before it is first shown, and the number SDL gives its own
      # window, nil where it has none. test_sdl.rb asks both.
      def recordings_screen = @recordings&.screen
      def recordings_window_id = @recordings&.window_id

      # The menu's chosen line, and whether gamepad button +button+ (SDL's number) is kept from the
      # game until it comes up. test_sdl.rb asks both.
      def menu_line = @menu.chosen_line
      def pad_button_kept?(button) = @pad_kept.include?(button)

      # The file the game's save memory is kept in, in the folder the states are kept in; nil with no
      # folder (a match with other players).
      attr_reader :save_file

      # Starts offering save states, and keeping the game's save memory, in the folder called +name+
      # (StateSlots.folder_name), as a shell's window does once its game plays; false when the computer
      # will not make the folder.
      def offer_states(name)
        return false unless @has_menu

        @states = states_in(name)
        @recorder&.end_play
        @recorder = recorder_in(name)
        @player_settings.records = !@recorder.nil?
        @menu.states = @states
        offer_recordings
        @save_file = save_file_in(name)
        !@states.nil?
      end

      # Stops offering them again, as the shell's window does when its game ends.
      def withdraw_states
        @states = nil
        @recorder&.end_play
        @recorder = nil
        @player_settings.records = false
        @menu.states = nil
        @recordings&.withdraw
        offer_recordings
        @save_file = nil
      end

      # What the player asked to save or load, with the menu or F5 and F9, once, or nil.
      def take_state_request = @menu.take_state_request

      def state_saved(slot, text)
        @states.write(slot, text)
        notice("Saved #{slot_words(slot)}")
      rescue StateSlots::CannotWrite => e
        notice(e.message)
      end

      def state_to_load(slot)
        text = @states.read(slot)
        notice("There is no state in #{slot_words(slot)}") if text.nil?
        text
      end

      def state_loaded(slot) = notice("Loaded #{slot_words(slot)}")
      def state_refused(words) = notice(words)

      # What the settings file held that could not be used, a sentence to a line, each file's
      # sentences under its name; empty when all of it could.
      attr_reader :settings_problems

      # ...said to the player as the desktop build says it, or nil when there is nothing to say.
      def settings_problems_message
        return nil if @settings_problems.empty?

        "#{@title}: the window cannot use some of the settings file:\n#{@settings_problems.join("\n")}"
      end

      # What one second of the window's time has counted, begun again each second.
      class SecondCounts
        # When the second began, on the window's clock.
        attr_reader :began

        # Pictures shown, passes played, and the seconds the game's own work took in them.
        attr_reader :pictures, :passes, :work_seconds

        def initialize(began)
          @began = began
          @pictures = 0
          @passes = 0
          @work_seconds = 0.0
        end

        def add_picture = @pictures += 1

        def add_pass(seconds)
          @passes += 1
          @work_seconds += seconds
        end
      end

      # SDL's names for the keys, which the settings file names keys by.
      class KeyNames
        def initialize(sdl) = @sdl = sdl
        def name(key) = @sdl.SDL_GetScancodeName(key).to_s
        def key(name) = @sdl.SDL_GetScancodeFromName(name)
      end

      # How long the wait for the next thing to happen to a held window may be, in milliseconds:
      # until the settings are due to be written, or for ever (-1). test_sdl.rb asks it.
      def wait_milliseconds
        return HELD_PICTURE_MILLISECONDS if @recordings&.busy?

        settings = @write_settings_at ? [((@write_settings_at - now) * 1000).ceil, 0].max : -1
        return settings unless @picture_limit # a play with a limit draws a picture a frame while held

        settings.negative? ? HELD_PICTURE_MILLISECONDS : [settings, HELD_PICTURE_MILLISECONDS].min
      end

      # How often a held window with a picture limit draws, in milliseconds: a frame of a screen
      # that refreshes 60 times a second. The picture into the window, and whatever SDL has heard
      # from the window since. The picture is the size the window was opened for.
      def show(pixels, width, height)
        refusal = SDL.picture_refusal_message(pixels, width, height, screen: [@width, @height]) and raise ArgumentError, refusal

        read_events
        write_settings_when_due
        @recordings&.tick
        count_frame_rate
        @sdl.SDL_UpdateTexture(@texture, nil, pixels.pack("v*"), @width * 2)
        redraw_window
        @pictures_shown += 1
      end

      # Lines of words over black in place of a picture, while the game this window will play is
      # built in another process (BuildWatch), with whatever SDL has heard from the window since.
      def show_waiting(lines)
        read_events
        write_settings_when_due
        grow_window_for_messages
        @sdl.SDL_SetRenderDrawColor(@renderer, 0, 0, 0, 255)
        @sdl.SDL_RenderClear(@renderer)
        width, height = output_size
        paint_in_window_pixels(@menu.waiting_drawing(lines, width: width, height: height, density: pixel_density))
        draw_menu_and_status
        @sdl.SDL_RenderPresent(@renderer)
      end

      # True while what is shown is the picture before, so the frame rate leaves it out, where something
      # shows a window every screen refresh of a game slower than that (Playthroughs::WindowStepper).
      attr_writer :repeating_picture

      # How many new pictures went up in the last whole second, the number the menu can put up.
      attr_reader :frame_rate

      # How long the game's own work took in a pass that has just been played, in seconds, which
      # Session tells after each pass: the frame time, the developer's reading, is the average of a second's.
      def frame_worked(seconds)
        @second.add_pass(seconds)
      end

      # The game whose variables the window of them shows (LiveGame, answering +vars+), which Session
      # tells before the first pass.
      def read_variables_from(game)
        @variables_game = game
      end

      # The console's buttons whose keys are down now, as SDL last heard them (#show reads what
      # SDL has heard). The keyboard is read when it is asked, whichever pass it is asked for. A
      # key pressed for the menu is not the game's until it comes up: Enter on Resume is not Start.
      #
      # Every gamepad plugged in holds buttons too, and a gamepad button pressed for the menu is kept
      # from the game the same way. In a game for several players (#seat_players) the keyboard has
      # two players' keys and each gamepad plays the player it has been given (Settings); in any
      # other, all are player 1's.
      def held_buttons(_pass)
        keys = @sdl.SDL_GetKeyboardState(nil)
        down = ->(code) { keys[code] != 0 && !@kept_from_game.include?(code) }
        from_keys = @player_settings.key_players.flat_map do |player|
          held = @player_settings.buttons_held(player, &down)
          player == 2 ? Seats.buttons_as_player(held, player) : held
        end
        from_pads = @pads.flat_map do |id, pad|
          next pad_held(pad) unless gamepads_seated?

          player = player_of_pad(id)
          player ? Seats.buttons_as_player(pad_held(pad), player) : []
        end
        (from_keys + from_pads).uniq
      end

      # The game seats +max_players+ (0 for none named), told by the Session before the first pass.
      # A game for two or more reads the settings file again, its keys being two players'.
      def seat_players(max_players)
        @several_players = Seats.several_players?(max_players)
        players = @several_players ? max_players : 1
        return if players == @player_settings.players

        write_settings if @player_settings.unwritten?
        read_player_settings(@game_controls, @console_buttons, players: players)
        @player_settings.records = !@recorder.nil?
        @menu.controls = @player_settings
        @menu.problems = @settings_problems.join("\n")
      end

      # Whether the game is played in a match over a network, told by the Session before the first
      # pass. There the machine is one player, so no gamepad on it has a player of its own.
      def in_match=(in_match)
        @in_match = in_match
        show_gamepads_in_menu
      end

      # Whether each gamepad plays the player it has been given: in a game for several on this
      # machine.
      private def gamepads_seated? = @several_players && !@in_match

      private def show_gamepads_in_menu = @menu.gamepads = (@in_match ? [] : @seats.taken)

      # The player the gamepad SDL numbers +id+ plays in a game for several, or nil.
      private def player_of_pad(id)
        seat = @seats.seat_of(id)
        @player_settings.player_of_gamepad(seat) if seat
      end

      # Whether the gamepad +id+ works the menu and answers what the window says: player 1's where
      # each gamepad has a player, and every gamepad otherwise.
      private def works_the_menu?(id) = !gamepads_seated? || player_of_pad(id) == 1

      # Whether +scancode+ is a console button's key that answers what the window says: player 1's,
      # and in a match either player's, as both are the machine's one player.
      private def answering_key?(scancode)
        owner = @player_settings.key_owner(scancode)
        !owner.nil? && (@in_match || owner.player == @player_settings.key_players.first)
      end

      # A frame's sound, the left speaker's +samples+ and the +right+ one's, 16-bit numbers at +rate+
      # a second, into the speaker's queue. The speaker is opened the first time, at that rate.
      def play_sound(samples, rate, right = samples)
        speaker = open_speaker_once(rate) or return
        return if samples.empty?

        bytes = samples.length * MOMENT_BYTES
        return if @sdl.SDL_GetAudioStreamQueued(speaker) > SOUND_BEHIND_FRAMES * bytes

        @sdl.SDL_PutAudioStreamData(speaker, interleaved_bytes(samples, right), bytes)
      end

      # The two speakers' samples one after the other, left then right, as the bytes SDL takes: into
      # the same Array and String every frame, which SDL copies from, so a frame's sound takes no
      # new memory here (a frame's worth of pairs made new each frame were for Ruby to collect).
      private def interleaved_bytes(left, right)
        both = (@sound_both ||= [])
        count = left.length
        both.pop while both.length > 2 * count
        i = 0
        while i < count
          both[2 * i] = left[i]
          both[(2 * i) + 1] = right[i]
          i += 1
        end
        both.pack("@0s<*", buffer: (@sound_bytes ||= String.new(encoding: Encoding::BINARY)))
      end

      # Seconds of sound waiting for the speaker, or nil before the first frame's sound opens one,
      # or where it cannot be opened.
      def sound_waiting
        return nil unless live?(@speaker)

        @sdl.SDL_GetAudioStreamQueued(@speaker) / MOMENT_BYTES / @speaker_rate.to_f
      end

      # A line for the player (a player left the match, a state saved) goes after the window's own title, and
      # in the corner over the picture, where a player in fullscreen sees it, who has no title bar. It stays
      # NOTICE_SECONDS, and a second line takes the first's place.
      def notice(words)
        @notice = words
        @notice_ends = now + NOTICE_SECONDS
        @sdl.SDL_SetWindowTitle(@window, "#{@caption} - #{words}")
      end

      # The line #notice is showing, or nil once its time is up. The window says only its own title again
      # then.
      def notice_shown
        return nil unless @notice
        return @notice if now < @notice_ends

        @notice = nil
        @sdl.SDL_SetWindowTitle(@window, @caption)
        nil
      end

      # What the title bar says now, as SDL reports it.
      def window_title = @sdl.SDL_GetWindowTitle(@window).to_s

      # What a shell tells the player (a file that is no copy the game reads), in a box at the foot of
      # the window until a button is pressed, as the desktop build shows it.
      def tell_in_box(words) = @menu.tell(words)

      # Why the play ended (a save file that is not the game's, a game that stopped on a fault), in a
      # box titled +title+ over the last picture, as the desktop build tells it: nothing plays under
      # it, the speaker is emptied, and the window waits on its events, drawn again after each, until
      # a button answers the box as its OK does, or the window is closed or Escape pressed. Never a
      # box of the system's, which a Mac has been seen not to answer. Gives back once it is answered.
      # Public for test_sdl.rb's test of the wait: #tell_why_play_ended waits only where a person can
      # see the window, which SDL's stand-in display is not.
      def tell_until_answered(words, title:)
        @menu.tell(words, title: title)
        empty_speaker
        redraw_window
        until !@menu.messages_shown? || @closed
          read_event if @sdl.SDL_WaitEventTimeout(@event, 100) != 0
          redraw_window
        end
      end

      # What stopped a play, +error+, told in that box where a person can see the window: a save file
      # that is not the game's (SaveFile::OtherGamesSave), or a game that went wrong
      # (IR::ProgramError). Anything else is not the game's to tell, and is left to the terminal.
      def tell_why_play_ended(error)
        title = case error
                when SaveFile::OtherGamesSave then "The save file"
                when IR::ProgramError then "The game stopped"
                end
        tell_until_answered(error.message, title: title) if title && watched?
      end

      # Whether a person can see the window: false on SDL's stand-in for a display, which makes
      # windows nobody sees, where waiting for a person to answer a box would wait for ever.
      private def watched?
        driver = @sdl.SDL_GetCurrentVideoDriver
        live?(driver) && driver.to_s != "dummy"
      end

      # The window was closed, or Escape went down and was not taken for a key being chosen
      # (#read_key_down), as SDL last told it (#show reads what SDL has told, and Session shows each
      # picture before it asks). Escape's press is read, not whether it is down now: Escape giving up
      # a choice is still down as the next picture is shown, and must not stop the play then.
      def stop? = @closed || @menu.match_request_pending? || (!@picture_limit.nil? && @pictures_shown >= @picture_limit)

      # The most pictures a play shows (vblank run's --pictures), nil for no limit, told by the Session as
      # it begins, and the count started again. A picture drawn while the game is held (paused, or the
      # menu open) is a picture shown too, so a play with a limit ends however long it is held, as a play
      # with nobody at the window must.
      def picture_limit=(most)
        @picture_limit = most
        @pictures_shown = 0
      end

      # Offers a match from the menu, for a game that takes up to +most_players+ (WindowMenu::MATCH_HEADING);
      # nil takes the offer away, as inside a match.
      def offer_match(most_players)
        @menu.match_players = most_players
      end

      # Whether the play stopped because Escape was pressed, not because the window was closed; if so, the
      # window plays on (#stop? is false again). Escape while a match chosen in the menu is waited for gives
      # up the wait, and the game plays again on its own.
      def take_escape
        return false unless @escaped && @closed

        @escaped = @closed = false
        true
      end

      # The match the player chose in the menu (a WindowMenu::MatchRequest), once, or nil. While one is
      # waiting to be taken the play stops (#stop?), so the game can start again as the match.
      def take_match_request = @menu.take_match_request

      # The speed the menu sets while Tab is held, as SDL last heard it (#show reads what SDL has
      # heard), and 1 while it is not, whichever pass it is asked for.
      def fast_forward_speed(_pass) = @fast_forward ? @settings.fast_forward_speed : 1

      # P was pressed, or F1 opened the menu (#show reads what SDL has heard): the window holds, the
      # picture up and the speaker emptied and silent, until P is pressed again, the menu is closed,
      # or the play is stopped. It waits on SDL for the next thing to happen to the window, so a
      # pause takes no time from the computer, and draws the picture again after each, so a window
      # resized while paused is not left blank. A step (N) lets the game play one frame, and the
      # pause holds again at the end of it. Returns whether it held.
      def hold_while_paused
        return false unless held?

        empty_speaker
        while held? && !stop? && !consume_step
          read_event if @sdl.SDL_WaitEventTimeout(@event, wait_milliseconds) != 0
          write_settings_when_due
          @recordings&.tick
          redraw_window
          @pictures_shown += 1
        end
        resume_speaker
        true
      end

      # The menu over the picture opened, as F1 opens it: a shell's SETTINGS (Live::Shell).
      def open_menu
        @menu.toggle if @has_menu && !@menu.open?
      end

      # The folder the operating system keeps for vblank and +name+ (a game's), where the desktop
      # build keeps a game's save: made if it is not there, nil when it cannot be made.
      def folder_for(name) = pref_folder(name)

      # The path of a file the player picks in the operating system's own window for opening one,
      # or nil when they pick none. SDL answers through a routine it calls as it reads the window's
      # events, so the window is read and drawn until it does, and stays as it was meanwhile.
      def choose_file = choose_in_dialog { |caller| @sdl.SDL_ShowOpenFileDialog(caller, nil, @window, nil, 0, nil, false) }

      # The same for a folder, in the operating system's window for picking one.
      def choose_folder = choose_in_dialog { |caller| @sdl.SDL_ShowOpenFolderDialog(caller, nil, @window, nil, false) }

      # The path the dialog the block opens answers with, handed the routine SDL calls with it.
      def choose_in_dialog
        answer = nil
        answered = false
        caller = Fiddle::Closure::BlockCaller.new(Fiddle::TYPE_VOID, [Fiddle::TYPE_VOIDP, Fiddle::TYPE_VOIDP, Fiddle::TYPE_INT]) do |_, list, _|
          first = list.null? ? 0 : list[0, Fiddle::SIZEOF_VOIDP].unpack1("J")
          answer = Fiddle::Pointer.new(first).to_s unless first.zero?
          answered = true
        end
        yield caller
        until answered || @closed
          read_event if @sdl.SDL_WaitEventTimeout(@event, 50) != 0
          redraw_window
        end
        answer
      end

      # The window's size on the screen, in the computer's pixels, as SDL reports it.
      def window_size
        size = Fiddle::Pointer.malloc(8, Fiddle::RUBY_FREE)
        @sdl.SDL_GetWindowSize(@window, size, size + 4)
        size[0, 8].unpack("l2")
      end

      # How loud the speaker plays, from 0 (silent) to 1 (as loud as the game made it), as SDL
      # reports; nil before the first frame's sound opens it.
      def speaker_volume = (@sdl.SDL_GetAudioStreamGain(@speaker) if live?(@speaker))

      def now = Process.clock_gettime(Process::CLOCK_MONOTONIC)

      # The computer's own time, in its local time, which the session hands the game's clock.
      def computer_time = Time.now

      def wait_until(seconds)
        ahead = seconds - now
        sleep(ahead) if ahead.positive?
      end

      # The window goes, and SDL with it, with any change to the settings written first. Closing
      # twice does nothing more.
      def close
        @recordings&.withdraw
        @recordings = nil
        @recorder&.end_play
        write_settings if @player_settings&.unwritten?
        @pads.each_value { |pad| @sdl.SDL_CloseGamepad(pad) }
        @pads = {}
        @sdl.SDL_DestroyAudioStream(@speaker) if live?(@speaker)
        @speaker = nil
        @painter&.destroy
        @sdl.SDL_DestroyTexture(@texture) if live?(@texture)
        @sdl.SDL_DestroyRenderer(@renderer) if live?(@renderer)
        @sdl.SDL_DestroyWindow(@window) if live?(@window)
        @painter = @texture = @renderer = @window = nil
        @sdl.SDL_Quit
      end

      # The folder the operating system keeps for vblank and +name+, made if it is not there; nil
      # when it cannot be made. It opens no window.
      def self.pref_folder(name, sdl: binding_for(nil))
        found = sdl.SDL_GetPrefPath("vblank", name)
        return nil if found.null?

        path = found.to_s
        sdl.SDL_free(found)
        path
      end

      # The binding: SDL3's functions as Ruby methods, made the first time a window is asked for
      # and kept for each library file, one set for each Ractor (Fiddle's handles are its own).
      def self.binding_for(library)
        require_fiddle!
        named = library || ENV.fetch("VBLANK_SDL3", nil)
        bindings = Ractor.current[:vblank_sdl_bindings] ||= {}
        return bindings[named || :found] if bindings.key?(named || :found)

        path = named ? (named if loadable?(named)) : LIBRARIES.find { |name| loadable?(name) }
        raise Missing, missing_message(named, library) unless path

        bindings[named || :found] = bind(path)
      end

      def self.require_fiddle!
        require "fiddle"
        require "fiddle/import"
      rescue LoadError
        raise Missing, "VBlank cannot open a window, because Ruby cannot load the gem `fiddle`. Ruby includes " \
                       "`fiddle`, but Bundler loads only the gems that the Gemfile names. If you use Bundler, " \
                       "add `gem \"fiddle\"` to your Gemfile and run `bundle install`. If you do not use Bundler, " \
                       "run `gem install fiddle`."
      end

      def self.loadable?(name)
        Fiddle.dlopen(name).close
        true
      rescue Fiddle::DLError
        false
      end

      def self.missing_message(named, library)
        if named
          said = library ? "the library: given to VBlank::Live::SDL" : "VBLANK_SDL3"
          return "VBlank cannot open SDL3 at #{named}. VBlank uses SDL3 to open a window. Make sure that " \
                 "#{said} names the SDL3 library file. #{INSTALL_LINE}"
        end
        "VBlank cannot find SDL3. VBlank uses SDL3 to open a window. It looked in: #{LIBRARIES.join(', ')}. " \
          "#{INSTALL_LINE} If SDL3 is in a different folder, set VBLANK_SDL3 to the path of the library file."
      end

      # SDL3 answers yes or no as a C bool, one byte, which Fiddle reads as a char.
      def self.bind(path)
        Module.new do
          extend Fiddle::Importer
          dlload path
          extern "char SDL_Init(unsigned int)"
          extern "void SDL_Quit()"
          extern "const char* SDL_GetError()"
          extern "const char* SDL_GetCurrentVideoDriver()"
          extern "void* SDL_CreateWindow(const char*, int, int, unsigned long long)"
          extern "void SDL_DestroyWindow(void*)"
          extern "char SDL_SetWindowTitle(void*, const char*)"
          extern "char SDL_SetWindowParent(void*, void*)"
          extern "char SDL_SetWindowModal(void*, char)"
          extern "unsigned int SDL_GetWindowID(void*)"
          extern "char SDL_RaiseWindow(void*)"
          extern "char SDL_OpenURL(const char*)"
          extern "const char* SDL_GetWindowTitle(void*)"
          extern "char SDL_SetWindowSize(void*, int, int)"
          extern "char SDL_SetWindowMinimumSize(void*, int, int)"
          extern "char SDL_SyncWindow(void*)"
          extern "char SDL_GetWindowSize(void*, void*, void*)"
          extern "char SDL_SetWindowFullscreen(void*, char)"
          extern "void* SDL_CreateRenderer(void*, const char*)"
          extern "void SDL_DestroyRenderer(void*)"
          extern "char SDL_SetRenderLogicalPresentation(void*, int, int, int)"
          extern "void* SDL_CreateTexture(void*, unsigned int, int, int, int)"
          extern "void SDL_DestroyTexture(void*)"
          extern "char SDL_SetTextureScaleMode(void*, int)"
          extern "char SDL_UpdateTexture(void*, void*, void*, int)"
          extern "char SDL_RenderClear(void*)"
          extern "char SDL_RenderTexture(void*, void*, void*, void*)"
          extern "char SDL_RenderPresent(void*)"
          extern "char SDL_SetRenderDrawBlendMode(void*, unsigned int)"
          extern "char SDL_SetRenderDrawColor(void*, unsigned char, unsigned char, unsigned char, unsigned char)"
          extern "char SDL_RenderGeometry(void*, void*, void*, int, void*, int)"
          extern "char SDL_RenderFillRect(void*, void*)"
          extern "char SDL_GetRenderOutputSize(void*, void*, void*)"
          extern "float SDL_GetWindowPixelDensity(void*)"
          extern "unsigned int SDL_GetDisplayForWindow(void*)"
          extern "char SDL_GetDisplayUsableBounds(unsigned int, void*)"
          extern "char SDL_SetTextureColorMod(void*, unsigned char, unsigned char, unsigned char)"
          extern "char SDL_SetTextureAlphaMod(void*, unsigned char)"
          extern "char SDL_SetTextureBlendMode(void*, unsigned int)"
          extern "char SDL_PollEvent(void*)"
          extern "char SDL_WaitEvent(void*)"
          extern "char SDL_WaitEventTimeout(void*, int)"
          extern "const char* SDL_GetScancodeName(int)"
          extern "int SDL_GetScancodeFromName(const char*)"
          extern "void* SDL_GetPrefPath(const char*, const char*)"
          extern "bool SDL_CreateDirectory(const char*)"
          extern "void SDL_free(void*)"
          extern "char SDL_PushEvent(void*)"
          extern "void* SDL_GetKeyboardState(void*)"
          extern "void* SDL_OpenGamepad(unsigned int)"
          extern "void SDL_CloseGamepad(void*)"
          extern "char SDL_GetGamepadButton(void*, int)"
          extern "short SDL_GetGamepadAxis(void*, int)"
          extern "char SDL_InitSubSystem(unsigned int)"
          extern "void* SDL_OpenAudioDeviceStream(unsigned int, void*, void*, void*)"
          extern "char SDL_ResumeAudioStreamDevice(void*)"
          extern "char SDL_PauseAudioStreamDevice(void*)"
          extern "char SDL_ClearAudioStream(void*)"
          extern "char SDL_SetAudioStreamGain(void*, float)"
          extern "float SDL_GetAudioStreamGain(void*)"
          extern "char SDL_PutAudioStreamData(void*, void*, int)"
          extern "int SDL_GetAudioStreamQueued(void*)"
          extern "void SDL_DestroyAudioStream(void*)"
          extern "void SDL_ShowOpenFileDialog(void*, void*, void*, void*, int, const char*, bool)"
          extern "void SDL_ShowOpenFolderDialog(void*, void*, void*, const char*, bool)"
        end
      end

      private_class_method :require_fiddle!, :loadable?, :missing_message, :bind

      private

      def open_window(title, scale)
        raise_failed!("start its video") if @sdl.SDL_Init(INIT_VIDEO).zero?
        @window = @sdl.SDL_CreateWindow(title, @shown_width * scale, @shown_height * scale,
                                        WINDOW_RESIZABLE | WINDOW_HIGH_PIXEL_DENSITY)
        raise_failed!("open the window") if @window.null?
        @renderer = @sdl.SDL_CreateRenderer(@window, nil)
        raise_failed!("draw in the window") if @renderer.null?
        make_picture_texture
        @painter = SDLPainter.new(@sdl, @renderer)
        @sdl.SDL_SetRenderDrawBlendMode(@renderer, BLENDMODE_BLEND) # the menu's boxes are see-through
        @event = Fiddle::Pointer.malloc(EVENT_BYTES, Fiddle::RUBY_FREE)
        @painter.upload_letters(pixel_density)
        # Gamepads, where SDL can read them: a computer where it cannot plays with the keyboard alone.
        @sdl.SDL_InitSubSystem(INIT_GAMEPAD)
      end

      # The card the game's picture is put on, its size, and the window's logical size to match.
      def make_picture_texture
        # The picture is drawn over the whole of the logical size, so a picture of big pixels is
        # stretched to it, each pixel the same whole number of the window's.
        raise_failed!("keep the picture's shape") if @sdl.SDL_SetRenderLogicalPresentation(
          @renderer, @shown_width, @shown_height, LOGICAL_PRESENTATION_LETTERBOX
        ).zero?
        @texture = @sdl.SDL_CreateTexture(@renderer, PIXELFORMAT_XBGR1555, TEXTUREACCESS_STREAMING, @width, @height)
        raise_failed!("make the picture") if @texture.null?
        raise_failed!("keep the pixels sharp") if @sdl.SDL_SetTextureScaleMode(@texture, SCALEMODE_NEAREST).zero?
      end

      # The picture the window shows: +width+ by +height+ pixels, each +pixel_size+ of the window's
      # at a scale of 1.
      def take_picture_size(width, height, pixel_size)
        @width = width
        @height = height
        @shown_width = width * pixel_size # the picture as the window shows it at a scale of 1
        @shown_height = height * pixel_size
      end

      # The player's settings, with the game's own keys (+game_controls+) and the console's
      # +buttons+, read from the settings file where there is one (#initialize's +settings_file+).
      def read_player_settings(game_controls, buttons, players: 1)
        @game_controls = game_controls
        @player_settings = Settings.new(key_names: KeyNames.new(@sdl), game_controls: game_controls, buttons: buttons,
                                        players: players)
        @console_buttons = buttons # the ones read, of player 2's keys too
        asked = @settings_file_asked
        @settings_file = asked && SettingsFile.new(title: @title, folder_of: ->(name) { settings_folder(name) },
                                                   asked: (asked unless asked == :usual))
        @settings_problems = @settings_file ? @settings_file.load(@player_settings) : []
      end

      # The menu over the picture, the window at +scale+.
      def make_menu(scale)
        @player_settings.records = !@recorder.nil?
        @menu = Menu.new(settings: @player_settings.window.with(scale: scale), picture: [@shown_width, @shown_height],
                         controls: @player_settings,
                         scales: WindowMenu::SCALES.min..[largest_scale_that_fits, scale].max, states: @states)
        offer_recordings
        @menu.gamepads = @seats.taken
        @menu.problems = @settings_problems.join("\n") # said over the picture too, until a button is pressed
        @settings = @menu.settings # as the window last made them so
      end

      # The folder for the settings of +name+ (a game's, or the one every game shares), made if it is
      # not there; nil when it cannot be made. Settings used to be kept in the operating system's own
      # place, so a player with no file here yet has the one from there copied across, once, and it
      # stays where it was: settings_file_in in rg_sdl.c does the same.
      def settings_folder(name)
        root = SettingsFile.root(config_dir: @config_dir, xdg: ENV.fetch("XDG_CONFIG_HOME", nil),
                                 home: ENV.fetch("HOME", nil), linux: RUBY_PLATFORM.include?("linux"))
        return pref_folder(name) unless root

        folder = File.join(root, name)
        return nil unless @sdl.SDL_CreateDirectory(folder)

        file = File.join(folder, SettingsFile::NAME)
        unless @config_dir || File.exist?(file)
          old = pref_folder(name)
          File.binwrite(file, File.binread(File.join(old, SettingsFile::NAME))) if old && File.exist?(File.join(old, SettingsFile::NAME))
        end
        folder
      end

      # The folder the operating system keeps for vblank and +name+, as SDL finds it and makes it if
      # it is not there; nil when it cannot be made.
      def pref_folder(name) = SDL.pref_folder(name, sdl: @sdl)

      # How many of the screen's pixels a point of the window is: two on a Retina screen.
      def pixel_density = window_density(@window)

      # The biggest the window can be made, in times the picture's size, on the screen it is on.
      def largest_scale_that_fits
        room = Fiddle::Pointer.malloc(16, Fiddle::RUBY_FREE)
        return WindowMenu::SCALES.max if @sdl.SDL_GetDisplayUsableBounds(@sdl.SDL_GetDisplayForWindow(@window), room).zero?

        _, _, wide, high = room[0, 16].unpack("l4")
        [[wide / @shown_width, high / @shown_height].min, WindowMenu::SCALES.max].min
      end

      # A box too big for the window makes the window bigger, as the desktop build's does
      # (rg_sdl.c's grow_window_for_messages): while a box is shown that does not fit
      # (Menu#messages_fit?), the window is made the smallest whole number of times the picture that
      # holds it, no bigger than the screen has room for, and goes back to the size the settings set
      # once every box is answered. The settings keep the player's size. Fullscreen has room already.
      def grow_window_for_messages
        return if @settings.fullscreen
        return shrink_window_after_messages unless @menu.messages_shown?

        width, height = output_size
        density = pixel_density
        return if @menu.messages_fit?(width: width, height: height, density: density)

        scale = [@settings.scale, @grown_to_scale || 0].max
        chosen = scale
        while chosen < largest_scale_that_fits
          chosen += 1
          break if @menu.messages_fit?(width: (@shown_width * chosen * density).to_i,
                                       height: (@shown_height * chosen * density).to_i, density: density)
        end
        return if chosen == scale

        @grown_to_scale = chosen
        resize_to_scale(chosen)
      end

      def shrink_window_after_messages
        return unless @grown_to_scale

        @grown_to_scale = nil
        resize_to_scale(@settings.scale)
      end

      # The window made +scale+ times the picture, waiting for the system to make it so: the next
      # drawing measures the window, and measuring the old size would grow it again.
      def resize_to_scale(scale)
        @sdl.SDL_SetWindowSize(@window, @shown_width * scale, @shown_height * scale)
        @sdl.SDL_SyncWindow(@window)
      end

      def live?(pointer) = pointer && !pointer.null?

      # The speaker, opened at +rate+ the first time and the same one every time after: two
      # speakers' worth of 16-bit samples, the left's and the right's a moment at a time, which SDL
      # turns into whatever the computer's own sound wants. Nil on a computer whose sound SDL cannot
      # open, which then plays the game silent.
      def open_speaker_once(rate)
        return @speaker if @speaker_tried

        @speaker_tried = true
        return nil if @sdl.SDL_InitSubSystem(INIT_AUDIO).zero?

        spec = [AUDIO_S16, SPEAKERS, rate].pack("Lll")
        speaker = @sdl.SDL_OpenAudioDeviceStream(AUDIO_DEVICE_DEFAULT_PLAYBACK, spec, nil, nil)
        return nil if speaker.null?

        @sdl.SDL_ResumeAudioStreamDevice(speaker)
        @speaker_rate = rate
        @speaker = speaker
        set_speaker_volume
        speaker
      end

      def held? = @paused || @menu.open?

      # Whether a step was asked for while paused, and the step cleared, as the desktop build does. A save
      # or load asked for while paused counts as one: the game plays a frame, to the boundary where a state
      # is taken (the request stays until the game takes it there), and the pause holds again.
      def consume_step
        asked = (@step || @menu.state_request_pending?) && @paused && !@menu.open?
        @step = false
        asked
      end

      # The picture last put in the window, drawn into it again, with the menu and what the window
      # is doing over it (Menu#drawing).
      def redraw_window
        grow_window_for_messages
        @sdl.SDL_SetRenderDrawColor(@renderer, 0, 0, 0, 255)
        @sdl.SDL_RenderClear(@renderer)
        @sdl.SDL_RenderTexture(@renderer, @texture, nil, nil)
        draw_menu_and_status
        @sdl.SDL_RenderPresent(@renderer)
        @recordings&.redraw
      end

      # The menu, what the window is doing, or the recordings screen where it is drawn over the
      # game.
      def draw_menu_and_status
        notice = notice_shown
        recording = @recorder&.recording?
        overlay = @recordings&.open? && @recordings.overlay?
        unless overlay || held? || @fast_forward || @settings.frame_rate || @settings.frame_time || @menu.variables_open? ||
               @menu.messages_shown? || notice || recording
          return
        end

        width, height = output_size
        return paint_in_window_pixels(@recordings.drawing(width: width, height: height, density: pixel_density)) if overlay

        @menu.recording = recording
        paint_in_window_pixels(
          @menu.drawing(width: width, height: height, density: pixel_density, held: held?,
                        fast_forward: (@settings.fast_forward_speed if @fast_forward && !held?),
                        frame_rate: (@frame_rate if @settings.frame_rate),
                        frame_work: (@frame_work if @settings.frame_time), variables: game_variables, notice: notice,
                        recording: recording)
        )
      end

      # Draws +drawing+ in the window's own pixels: the picture is drawn through the game's own size
      # (the logical presentation), which is put aside meanwhile and put back after.
      def paint_in_window_pixels(drawing)
        @sdl.SDL_SetRenderLogicalPresentation(@renderer, 0, 0, LOGICAL_PRESENTATION_DISABLED)
        begin
          @painter.paint(drawing, pixel_density)
        ensure
          @sdl.SDL_SetRenderLogicalPresentation(@renderer, @shown_width, @shown_height, LOGICAL_PRESENTATION_LETTERBOX)
        end
      end

      # The window's size in the screen's own pixels.
      def output_size
        size = Fiddle::Pointer.malloc(8, Fiddle::RUBY_FREE)
        @sdl.SDL_GetRenderOutputSize(@renderer, size, size + 4)
        size[0, 8].unpack("l2")
      end

      # The game's variables as name and value pairs, read from it while the window of them is open
      # (#read_variables_from), and none while it is shut, so a game nobody is watching pays nothing.
      def game_variables
        return [] unless @menu.variables_open? && @variables_game

        @variables_game.vars.to_a
      end

      # New pictures shown in the last whole second, for the frame rate the menu can put up, and the
      # game's work a frame over the same second, for the frame time.
      def count_frame_rate
        @second.add_picture unless @repeating_picture
        return if now - @second.began < 1

        @frame_rate = @second.pictures
        @frame_work = format("%.2f", @second.work_seconds * 1000 / @second.passes) if @second.passes.positive?
        @second = SecondCounts.new(now)
      end

      # The window made as the menu now sets it, where that is not as it was, and the player's settings
      # changed with it: written to their file once nothing has changed for SETTINGS_QUIET, as the
      # desktop build waits, so moving along a slider is one write.
      def apply_menu_settings
        was = @settings
        @settings = @menu.settings
        @closed = true if @menu.quit?
        if @settings.scale != was.scale
          @sdl.SDL_SetWindowSize(@window, @shown_width * @settings.scale, @shown_height * @settings.scale)
        end
        @sdl.SDL_SetWindowFullscreen(@window, @settings.fullscreen ? 1 : 0) if @settings.fullscreen != was.fullscreen
        set_speaker_volume
        # Only what changed is the player's to keep: a size given with --scale is for this play.
        changed = @settings.to_h.reject { |name, value| was.setting(name) == value }
        @player_settings.window = @player_settings.window.with(**changed)
        write_settings_soon
      end

      SETTINGS_QUIET = 0.5 # Seconds

      def write_settings_soon
        @write_settings_at = now + SETTINGS_QUIET if @player_settings.unwritten?
      end

      def write_settings_when_due
        write_settings if @write_settings_at && now >= @write_settings_at
      end

      # The settings to their file, if there is one. One that cannot be written is said once, and
      # tried again after the same wait.
      def write_settings
        @write_settings_at = nil
        return @player_settings.mark_written unless @settings_file

        failed = @settings_file.write(@player_settings) or return
        warn failed unless @settings_failure_said
        @settings_failure_said = true
        @write_settings_at = now + SETTINGS_QUIET
      end

      # How often a held window that is still busy, or has a picture limit, draws, in milliseconds:
      # a frame of a screen that refreshes 60 times a second.
      HELD_PICTURE_MILLISECONDS = 16

      def set_speaker_volume
        return unless live?(@speaker)

        @sdl.SDL_SetAudioStreamGain(@speaker, @settings.muted ? 0.0 : @settings.volume / 100.0)
      end

      # The speaker stopped, with what it had waiting thrown away: it would otherwise play late.
      def empty_speaker
        return unless live?(@speaker)

        @sdl.SDL_PauseAudioStreamDevice(@speaker)
        @sdl.SDL_ClearAudioStream(@speaker)
      end

      def resume_speaker
        @sdl.SDL_ResumeAudioStreamDevice(@speaker) if live?(@speaker)
      end

      # Everything SDL has heard from the window.
      def read_events
        read_event while @sdl.SDL_PollEvent(@event) != 0
      end

      # One thing SDL heard, in @event: a closed window, or the last window gone, stops the play;
      # F1 (or the key above Tab) opens or closes the menu, and while it is open the arrows and
      # Enter work it; P going down pauses or carries on; and Tab fast forwards from going down to
      # coming up. A key held down is heard going down again and again: only the first time counts,
      # but for the arrows in the menu, which then move on as a held key does in any list. A
      # gamepad's buttons work the menu too (#read_pad_button).
      def read_event
        type = @event[0, 4].unpack1("L")
        return if take_recordings_event(type)

        if type == EVENT_QUIT || type == EVENT_WINDOW_CLOSE_REQUESTED
          @closed = true
          @escaped = false # a window closed is closed, Escape before it or not
        end
        return open_or_close_pad(type) if type == EVENT_GAMEPAD_ADDED || type == EVENT_GAMEPAD_REMOVED
        return read_trigger if type == EVENT_PAD_AXIS
        if type == EVENT_PAD_BUTTON_DOWN || type == EVENT_PAD_BUTTON_UP
          # Past SDL's standard fifteen, the windows' numbers are the triggers' (TRIGGER_AXES).
          return read_pad_button(type == EVENT_PAD_BUTTON_DOWN) if @event[PAD_BUTTON_AT, 1].unpack1("C") < TRIGGER_AXES.keys.min

          return
        end
        return unless type == EVENT_KEY_DOWN || type == EVENT_KEY_UP

        scancode = @event[KEY_SCANCODE_AT, 4].unpack1("L")
        if type == EVENT_KEY_UP
          @kept_from_game.delete(scancode)
          @fast_forward = false if @player_settings.hotkey_of_key(scancode) == :fast_forward
        else
          read_key_down(scancode, @event[KEY_REPEAT_AT, 1].unpack1("C").nonzero?)
        end
      end

      # A gamepad plugged in is opened and read from then on, as the lowest free player (Seats), and
      # one pulled out is let go, its player free again. SDL reports the same of every pad already
      # plugged in when the window opens.
      def open_or_close_pad(type)
        id = @event[PAD_ID_AT, 4].unpack1("L")
        if type == EVENT_GAMEPAD_ADDED
          pad = @sdl.SDL_OpenGamepad(id)
          return unless live?(pad)

          @pads[id] = pad
          @seats.join(id)
        elsif (pad = @pads.delete(id))
          @seats.leave(id)
          @sdl.SDL_CloseGamepad(pad)
        end
        show_gamepads_in_menu
      end

      # The console's buttons one gamepad holds now. A trigger is down from IR::Buttons::HELD_FROM,
      # and L2 and R2 keep how far theirs is pulled, as a part pull among the buttons
      # (IR::Buttons.pulls), which reaches the game above their bits.
      def pad_held(pad)
        pads = @player_settings.pad_map
        unkept = pads.keys - @pad_kept
        pulls = unkept.select { |button| TRIGGER_AXES.key?(button) }.to_h { |button| [button, trigger_percent(pad, button)] }
        down = (unkept - pulls.keys).select { |button| @sdl.SDL_GetGamepadButton(pad, button) != 0 }
        down += pulls.select { |_, percent| percent >= IR::Buttons::HELD_FROM }.keys
        held = self.class.pad_buttons(down: down, stick_x: @sdl.SDL_GetGamepadAxis(pad, PAD_LEFT_X),
                                      stick_y: @sdl.SDL_GetGamepadAxis(pad, PAD_LEFT_Y), pads: pads)
        part = pulls.filter_map do |button, percent|
          [pads[button], percent] if percent.positive? && IR::Buttons::PULLED_BUTTONS.include?(pads[button])
        end
        part.empty? ? held : held + [part.to_h]
      end

      # How far trigger +button+ (Settings::PAD_BUTTONS's number) of +pad+ is pulled, in percent.
      def trigger_percent(pad, button)
        value = @sdl.SDL_GetGamepadAxis(pad, TRIGGER_AXES.fetch(button))
        value.positive? ? value * 100 / TRIGGER_FULL : 0
      end

      # A trigger moved: crossing IR::Buttons::HELD_FROM it goes down or comes up as a gamepad button
      # of the windows' own number does, so the menu can give it to a button (rg_sdl.c's trigger_moved).
      def read_trigger
        button = TRIGGER_AXES.key(@event[PAD_AXIS_AT, 1].unpack1("C")) or return
        id = @event[PAD_ID_AT, 4].unpack1("L")
        value = @event[PAD_AXIS_VALUE_AT, 2].unpack1("s")
        down = (value.positive? ? value * 100 / TRIGGER_FULL : 0) >= IR::Buttons::HELD_FROM
        read_pad_button(down, id: id, button: button) unless down == @pad_down[id].include?(button)
      end

      # A gamepad's button went down, or came up. The guide button, or Back and Start together,
      # opens or closes the menu, and while it is open the D-pad, A and B work it. Back and Start
      # each come as an event of their own, and only the second of them, with the first still
      # down, opens it. A button pressed for the menu is kept from the game until it comes up.
      def read_pad_button(down, id: @event[PAD_ID_AT, 4].unpack1("L"), button: @event[PAD_BUTTON_AT, 1].unpack1("C"))
        unless down
          @recordings&.release_pad(id, button)
          @pad_down[id].delete(button)
          return @pad_kept.delete(button)
        end

        @pad_down[id] << button
        return @pad_kept << button if @recordings&.press_pad(id, button)

        if works_the_menu?(id) && @player_settings.capture_pad(Settings::PAD_BUTTONS[button])
          @pad_kept << button
          return write_settings_soon
        end
        @menu.answer_messages if works_the_menu?(id) && @player_settings.pad_map.key?(button)
        return unless @has_menu && works_the_menu?(id)

        if PAD_OPENERS.include?(button) || pad_openers_together?(id, button)
          @menu.toggle
          @pad_kept.concat(PAD_OPENERS.include?(button) ? [button] : PAD_OPENERS_TOGETHER)
        elsif @menu.open? && PAD_MENU_KEYS.key?(button)
          @pad_kept << button
          press_menu(PAD_MENU_KEYS[button])
        elsif PAD_MENU_KEYS.key?(button) && @menu.press_on_variables(PAD_MENU_KEYS[button])
          @pad_kept << button # the D-pad's up and down scroll the window of variables, and B shuts it
        end
      end

      def pad_openers_together?(id, button)
        PAD_OPENERS_TOGETHER.include?(button) && (PAD_OPENERS_TOGETHER - @pad_down[id]).empty? &&
          !(PAD_OPENERS_TOGETHER - @pad_kept).empty?
      end

      # A key meant for the menu, and the window made as the menu then sets it. Resume carries on,
      # even from a pause before the menu was opened; closing the menu (the gamepad's B) leaves
      # such a pause as it was, as F1 does.
      def press_menu(key)
        @menu.press(key)
        @paused = false unless @menu.open? || key == :close
        apply_menu_settings
        answer_recordings_request
      end

      # A key went down: what it does is the player's settings' (Settings), whose hotkeys the
      # desktop build has too — pause, fast forward held, the menu, and frame rate, fullscreen and
      # mute switched on and off, and a step of one frame while paused.
      def read_key_down(scancode, repeat)
        if !repeat && @player_settings.capture_key(scancode)
          @kept_from_game << scancode
          return write_settings_soon
        end
        return if read_typed_key(scancode, repeat)
        return read_escape if scancode == ESCAPE && !repeat
        return if read_variables_key(scancode, repeat)

        hotkey = @player_settings.hotkey_of_key(scancode)
        if menu_opener?(scancode, hotkey) && @has_menu
          @menu.toggle unless repeat
        elsif @states && QUICK_KEYS.key?(scancode)
          @menu.ask_state(QUICK_KEYS[scancode], WindowMenu::QUICK_SLOT) unless repeat
        elsif hotkey == :record
          @recorder&.toggle unless repeat
        elsif @menu.open? && MENU_KEYS.key?(scancode)
          @kept_from_game << scancode
          press_menu(MENU_KEYS[scancode]) unless repeat && MENU_KEYS[scancode] == :enter
        elsif hotkey == :fast_forward
          @fast_forward = true
        elsif hotkey == :pause && !@menu.open?
          @paused = !@paused unless repeat
        elsif hotkey == :step && !@menu.open?
          @step = @paused # held down, it steps a frame at a time
        elsif SWITCHED.key?(hotkey) && !repeat
          switch = SWITCHED[hotkey]
          @menu.settings = @menu.settings.with(switch => !@menu.settings.setting(switch))
          apply_menu_settings
        elsif !repeat && answering_key?(scancode)
          @menu.answer_messages # a console button answers what the window says, as its OK does
        end
      end

      # Escape goes back from a page of the menu, and anywhere else stops the play.
      def read_escape
        return @kept_from_game << ESCAPE if @menu.leave_page

        @escaped = @closed = true
      end

      # The window of the game's variables, open with the menu shut, has the arrows that scroll it and
      # the keys that type a name (Menu#type_key), held ones too for the arrows and Backspace; the
      # game plays on with the rest. Gives whether the key was the window's.
      def read_variables_key(scancode, repeat)
        moves = MENU_KEYS[scancode]
        taken = if %i[up down].include?(moves) then @menu.press_on_variables(moves)
                elsif !repeat || scancode == WindowMenu::BACKSPACE_KEY then @menu.type_key(scancode)
                end
        @kept_from_game << scancode if taken
        taken
      end

      # While an address or room code is typed in the menu (Menu#typing?), the keys that type it are the
      # menu's, held Backspace too, and Escape gives up the typing rather than closing the window. The
      # arrows and Enter still work the menu. Gives whether the key was taken.
      def read_typed_key(scancode, repeat)
        return false unless @menu.typing?

        taken = if scancode == ESCAPE then !repeat && @menu.cancel_typing
                elsif !repeat || scancode == WindowMenu::BACKSPACE_KEY then @menu.type_key(scancode)
                end
        @kept_from_game << scancode if taken
        taken
      end

      # --- the recordings screen (RecordingsScreen, shown by RecordingsWindow) ---

      # An event the recordings window takes. A key it takes is kept from the game until it comes
      # up.
      def take_recordings_event(type)
        return false unless @recordings&.read(type, @event)

        @kept_from_game << @event[KEY_SCANCODE_AT, 4].unpack1("L") if type == EVENT_KEY_DOWN
        true
      end

      # Where the screen of recordings is shown, or nil where the library is not here to make
      # videos: a game written out as one Ruby file.
      def make_recordings_window
        return nil unless defined?(RecordingsWindow)

        RecordingsWindow.new(@sdl, parent: @window, tie: ->(child) { make_modal(child) },
                                   density: ->(window) { window_density(window) },
                                   present: ->(renderer) { present_recordings(renderer) },
                                   open_url: ->(url) { open_url(url) }, notice: ->(words) { notice(words) },
                                   start_video: ->(path, source, pack, kept) { start_video(path, source, pack, kept) })
      end

      def videos_offered? = !@recorder.nil? && !@recordings.nil?

      def offer_recordings
        @menu.recordings_offered = videos_offered?
      end

      # A line under Recordings in the menu was chosen.
      def answer_recordings_request
        case @menu.take_recordings_request
        when :record then @recorder&.toggle
        when :show then show_recordings
        when :folder then @recordings.open_folder(@recorder)
        end
      end

      def show_recordings
        return unless videos_offered? && @variables_game

        @fast_forward = false
        key = WindowMenu::RECORD_HOTKEY_PLACE
        @recordings.show(game: @variables_game, recorder: @recorder, fullscreen: @settings.fullscreen,
                         record_key: (@player_settings.hotkey_text(key) if @player_settings.hotkey_of(:record)))
      end

      def start_video(path, source, data_pack, kept)
        VideoJob.start(path, source: source, out: RecordingList.video_path(path),
                             ffmpeg: RecordingVideo.find_ffmpeg, data_pack: data_pack, kept: kept)
      end

      # Makes +child+ a window of the game's that takes its input while it is up: false where the
      # system cannot, and the screen is then drawn over the game.
      def make_modal(child)
        @sdl.SDL_SetWindowParent(child, @window) != 0 && @sdl.SDL_SetWindowModal(child, 1) != 0
      end

      def window_density(window) = [@sdl.SDL_GetWindowPixelDensity(window), 1.0].max

      def present_recordings(renderer) = @sdl.SDL_RenderPresent(renderer)

      def open_url(url) = !watched? || @sdl.SDL_OpenURL(url) != 0 # a test's window opens nothing

      # The window settings a hotkey switches on and off.
      SWITCHED = { frame_rate: :frame_rate, fullscreen: :fullscreen, mute: :muted }.freeze

      # The menu's own hotkey, and the key above Tab while no console button has it.
      def menu_opener?(scancode, hotkey)
        hotkey == :menu || (scancode == GRAVE && !@player_settings.button_of_key(GRAVE))
      end

      def slot_words(slot) = slot == WindowMenu::QUICK_SLOT ? "the quick slot" : "slot #{slot}"

      def raise_failed!(what)
        raise Failed, "SDL cannot #{what}: #{@sdl.SDL_GetError}."
      end
    end
  end
end
