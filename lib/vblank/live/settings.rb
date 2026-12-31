# frozen_string_literal: true

module VBlank
  module Live
    # What the window keeps for a player, and the settings file it is kept in: the window's own
    # settings (WindowMenu::Settings, which the menu changes), which key and gamepad button is each
    # console button, and the keys the window keeps for itself (hotkeys). The rules are the desktop
    # build's, written again in Ruby from its runtime/rg_window.c — the same lines, the same
    # problems said in the same words, the same starting values — so one settings.txt serves the
    # desktop build and vblank run alike, and a change made in either is there in the other.
    #
    # The file is one `name = value` to a line, and `#` begins a note:
    #
    #   scale = 4
    #   volume = 60
    #   key.select = Backspace
    #   key.select = Right Shift
    #   pad.a = east
    #   hotkey.pause = P
    #
    # A game whose `players:` seats two or more has two keyboard players, each with keys of their
    # own (IR::ComputerControls.keys_by_player), and gives each gamepad to one of its players:
    #
    #   key.p1.up = Up
    #   key.p2.up = W
    #   gamepad.1 = 2
    #
    # Those lines are kept apart from `key.up`, a game for one player's, which the file every game
    # shares holds with its starting values: read as two players' keys, those would undo theirs.
    # They are written only where somebody chose them, so a starting key that changes still reaches
    # a player who never chose one. `gamepad.1` is the first gamepad plugged in.
    #
    # A key is named as SDL names it, "none" for no key. A line that cannot be used is said in
    # plain words, and the rest are used: a file never stops the window opening.
    #
    # Nothing here reads a file or knows SDL: the names of keys come from +key_names+, which SDL
    # gives the window (SDL::KeyNames) and a test gives a table, and SettingsFile reads and writes.
    class Settings
      # A console button: what a player calls it, its name in the file, the keys and the gamepad
      # button it starts on, in IR::Buttons::NAMES's order. The Advance's ten keys are mGBA's
      # (SDL's scancodes: X, Z, Backspace and Right Shift, Return, the arrows, S, A).
      #
      # The buttons only some consoles have start where those consoles' controllers have them. The
      # Super Nintendo's X and Y (and the PlayStation's Triangle and Square, which a game names :x
      # and :y) are W and Q, above the shoulders' S and A, and the top and left face buttons. The
      # Genesis's C is the C key, beside Z and X, and the left face button, so its Y is the right
      # shoulder (IR::ComputerControls.more_layout_pads). A window reads only the buttons its
      # console has (+buttons+ below). A PlayStation's L2 and R2 are E and R, on the top row beside
      # Q and W, and the gamepad's triggers.
      Button = Data.define(:name, :setting, :keys, :pad)
      BUTTONS = Ractor.make_shareable([
        Button.new("A", :a, [27], :east), Button.new("B", :b, [29], :south),
        Button.new("Select", :select, [42, 229], :back), Button.new("Start", :start, [40], :start),
        Button.new("Right", :right, [79], :dpad_right), Button.new("Left", :left, [80], :dpad_left),
        Button.new("Up", :up, [82], :dpad_up), Button.new("Down", :down, [81], :dpad_down),
        Button.new("R", :r, [22], :right_shoulder), Button.new("L", :l, [4], :left_shoulder),
        Button.new("X", :x, [26], :north), Button.new("Y", :y, [20], :west), Button.new("C", :c, [6], :west),
        Button.new("L2", :l2, [8], :left_trigger), Button.new("R2", :r2, [21], :right_trigger)
      ])

      # A key the window keeps for itself, and the key it starts on: P, N, F3, F11, M, F1, Tab.
      Hotkey = Data.define(:name, :setting, :key)
      HOTKEYS = Ractor.make_shareable([
        Hotkey.new("Pause", :pause, 19), Hotkey.new("Step one frame", :step, 17),
        Hotkey.new("Show frame rate", :frame_rate, 60), Hotkey.new("Fullscreen", :fullscreen, 68),
        Hotkey.new("Mute", :mute, 16), Hotkey.new("Show menu", :menu, 58), Hotkey.new("Fast forward", :fast_forward, 43), Hotkey.new("Record", :record, 65)
      ])
      # The hotkeys of a window that records nothing.
      HOTKEYS_WITHOUT_RECORD = Ractor.make_shareable(HOTKEYS.reject { |hotkey| hotkey.setting == :record })

      # A gamepad's buttons, in SDL's order: each one's place here is SDL's number for it. Its two
      # triggers come after them, at the windows' own numbers (IR::ComputerControls::PADS), since SDL
      # reads a trigger as an axis: SDL#triggers_down says which are pulled from Buttons::HELD_FROM.
      PAD_BUTTONS = %i[south east west north back guide start left_stick right_stick left_shoulder right_shoulder
                       dpad_up dpad_down dpad_left dpad_right left_trigger right_trigger].freeze

      # Which button a key is, and whose: +player+ 1 or 2 where a game has two keyboard players,
      # 0 where it has one.
      KeyOwner = Data.define(:player, :button)

      # The keyboard player of a game for one, which has the one-player layout.
      ONE_PLAYER = 0
      KEYBOARD_PLAYERS = [ONE_PLAYER, 1, 2].freeze
      # The most players a gamepad can be given to.
      MOST_PLAYERS = 16

      KEYS_A_BUTTON = 2 # The most keys one button can have
      PADS_A_BUTTON = 2 # The most gamepad buttons one button can have
      ESCAPE = 41 # Gives up choosing a key, and so can be no button's or hotkey's
      LONGEST_LINE = 255
      FAST_SPEEDS = (2..8)
      FLAGS = { "fullscreen" => :fullscreen, "mute" => :muted, "frame_rate" => :frame_rate, "frame_time" => :frame_time }.freeze

      # The desktop build's starting values: the window's (WindowMenu::STARTING).
      STARTING = Ractor.make_shareable(WindowMenu::STARTING.to_h)

      # The key +hotkey+ starts on.
      def self.starting_key(hotkey) = HOTKEYS.find { |each| each.setting == hotkey }.key

      # Which of the Advance's buttons each of a gamepad's buttons is, by SDL's number for it, as the
      # block (given a console button, its gamepad button) returns.
      def self.pad_map
        BUTTONS.select { |button| WindowMenu::ADVANCE_BUTTONS.include?(button.setting) }
               .to_h { |button| [PAD_BUTTONS.index(yield(button.setting)), button.setting] }
      end

      # +game_controls+ is the keys and gamepad buttons the game adds to the layout
      # (Builder::Input#computer_keys and #computer_gamepad), as the game is built with them: the
      # list of numbers IR::ComputerControls.runtime_numbers makes, [0] or nil for none. They are where the
      # window starts and where Reset puts things back, and they are added again after each settings
      # file is read wherever nothing else has them. The file never holds them (#text), so the file
      # every game shares never gives one game's keys to the others. This is rg_window.c's
      # add_game_controls.
      #
      # +records+ is whether the window records play (InputRecorder). One that does not has no Record
      # hotkey: nothing lists it, and its key is free for a button.
      #
      # +buttons+ are the console's (Console::Description#buttons), the Advance's when left out. Only
      # they are read, shown and checked for a key two of them share: a button the console lacks
      # keeps what it has, in the window and in the file, for a game of a console that has it. This
      # is rg_window.c's rg_window_use_console_buttons.
      #
      # +players+ is the most players the game seats (0 for none named): two or more and the
      # keyboard is two players' (#key_players). The game's own keys are player 1's there.
      def initialize(key_names:, game_controls: nil, buttons: WindowMenu::ADVANCE_BUTTONS, records: false, players: 1)
        @key_names = key_names
        @players = [players.to_i, 1].max
        @key_players = IR::ComputerControls.several_players?(@players) ? [1, 2].freeze : [ONE_PLAYER].freeze
        @records = records
        @console_buttons = BUTTONS.select { |button| buttons.include?(button.setting) }
        # Where this console's Y starts on a gamepad, the line it is kept under, and the line of the
        # other consoles' Y, written back as it was read (IR::ComputerControls).
        @y_pad = IR::ComputerControls.more_layout_pads(buttons).fetch(:y)
        @y_line, @other_y_line = ["y", IR::ComputerControls::Y_BESIDE_C_SETTING]
        @y_line, @other_y_line = @other_y_line, @y_line if IR::ComputerControls.y_beside_c?(buttons)
        @game_keys, @game_pads = game_controls_in(game_controls)
        @now = STARTING.dup
        put_starting_keys(@now)
        HOTKEYS.each { |hotkey| @now[[:hotkey, hotkey.setting]] = hotkey.key }
        add_game_keys(@now)
        fill_starting_pads(@now)
        @owned = {} # the settings the file being written to holds for itself (#mark_inherited)
        @unwritten = false
      end

      def records? = @records

      # The most players the game seats, at least 1.
      attr_reader :players

      # The keyboard players: [ONE_PLAYER] in a game for one, [1, 2] in a game for more.
      attr_reader :key_players

      # A window that starts to record, as a shell's does once its game plays. A button or another
      # hotkey that has the Record key keeps it, and Record has none.
      def records=(records)
        @records = records
        key = @now[[:hotkey, :record]]
        return unless records && key

        taken = key_owner(key) || HOTKEYS_WITHOUT_RECORD.any? { |hotkey| hotkey_of(hotkey.setting) == key }
        @now[[:hotkey, :record]] = nil if taken
      end

      # The window's own settings, as the menu shows and changes them.
      def window = WindowMenu::Settings.new(**@now.slice(*WindowMenu::Settings.members))

      # ...changed, as the menu changed them. A setting given the value it has is no change.
      def window=(settings)
        settings.to_h.each do |name, value|
          next if @now[name] == value

          @now[name] = value
          @owned[name] = true
          @unwritten = true
        end
      end

      # Which console button each of a gamepad's buttons is, by SDL's number for it.
      def pad_map
        @pad_map ||= @console_buttons.each_with_object({}) do |button, map|
          pads_of(button.setting).each { |pad| map[PAD_BUTTONS.index(pad)] = button.setting }
        end
      end

      # The console buttons whose keys are down for keyboard player +player+, as +down+ (given a
      # scancode) returns.
      def buttons_held(player = @key_players.first, &down)
        @console_buttons.filter_map { |button| button.setting if keys_of(button.setting, player).any?(&down) }
      end

      # Whether the console has +button+ (a setting's name, :x), so the window reads and shows it.
      def console_has?(button) = @console_buttons.any? { |each| each.setting == button }

      # The keys a console button has, by scancode, and the gamepad buttons it is, the first first.
      def keys_of(button, player = @key_players.first) = Array.new(KEYS_A_BUTTON) { |slot| @now[[:key, player, button, slot]] }.compact
      def pads_of(button) = Array.new(PADS_A_BUTTON) { |slot| @now[[:pad, button, slot]] }.compact
      def pad_of(button) = @now[[:pad, button, 0]]

      # The key a hotkey has, or nil.
      def hotkey_of(hotkey) = @now[[:hotkey, hotkey]]

      # Whose console button a key is (a KeyOwner), the console button alone, or the hotkey; nil
      # for none.
      def key_owner(key)
        return unless key

        @key_players.each do |player|
          button = @console_buttons.find { |each| keys_of(each.setting, player).include?(key) }
          return KeyOwner.new(player: player, button: button.setting) if button
        end
        nil
      end

      def button_of_key(key) = key_owner(key)&.button
      def hotkey_of_key(key) = key && listed_hotkeys.find { |hotkey| hotkey_of(hotkey.setting) == key }&.setting

      # --- gamepads ---

      # The player the gamepad plugged in +seat+th (Seats) plays: the one chosen for it, or else
      # the player of its own number; nil where the game has no such player. A choice of a player
      # the game does not seat is no choice here, and stays kept for the game that does.
      def player_of_gamepad(seat)
        chosen = @now[[:gamepad, seat]]
        player = chosen && chosen <= @players ? chosen : seat
        player if player <= @players
      end

      # The next player after the one gamepad +seat+ plays, round to player 1.
      def cycle_gamepad(seat) = change([:gamepad, seat], ((player_of_gamepad(seat) || 0) % @players) + 1)

      # --- choosing keys and gamepad buttons, as rg_window.c's rg_window_bind_* and rg_window_capture_* ---

      # The last thing to say about a choice that did not go through, or nil.
      attr_reader :notice

      # What the next key or gamepad button pressed is for: the line of +kind+ (:button or
      # :hotkey) at +place+, a button's for +player+.
      Waiting = Data.define(:kind, :place, :player)

      # Waits for a key or a gamepad button for the console button at +place+, keyboard player
      # +player+'s, or a key for the hotkey.
      def capture_for_button(place, player = @key_players.first)
        @notice = nil
        @waiting = Waiting.new(kind: :button, place: place, player: player)
      end

      def capture_for_hotkey(place)
        @notice = nil
        @waiting = Waiting.new(kind: :hotkey, place: place, player: nil)
      end

      def capture_cancel = @waiting = nil
      def capturing? = !@waiting.nil?

      # Whether the WindowMenu line +line+ (of kind :button or :hotkey) is the one being chosen.
      def choosing?(line)
        return false unless @waiting && @waiting.kind == line.kind && @waiting.place == line.place

        line.kind == :hotkey || @waiting.player == line.player
      end

      def capture_prompt
        return nil unless @waiting

        kind = @waiting.kind
        place = @waiting.place
        return "Press a key or a gamepad button for #{BUTTONS[place].name} (Escape to give up)..." if kind == :button

        "Press a key for \"#{HOTKEYS[place].name}\" (Escape to give up)..."
      end

      # A key pressed: true when it was taken for the choice waiting. Escape gives up; a key that is
      # refused is said in #notice, and the wait goes on for another.
      def capture_key(key)
        return false unless @waiting
        return (capture_cancel; true) if key == ESCAPE

        why = if @waiting.kind == :button
                bind_key(BUTTONS[@waiting.place].setting, 0, key, player: @waiting.player)
              else
                bind_hotkey(HOTKEYS[@waiting.place].setting, key)
              end
        capture_cancel unless why
        true
      end

      # A gamepad button pressed, by its name: true when it was taken for the choice waiting.
      def capture_pad(pad)
        return false unless @waiting&.kind == :button

        bind_pad(BUTTONS[@waiting.place].setting, pad)
        capture_cancel
        true
      end

      # Gives +button+'s place +slot+, of keyboard player +player+, the key +key+: nil when done, or
      # why not, which is also the notice. A key another has is refused, and a key the button has in
      # its other place moves.
      def bind_key(button, slot, key, player: @key_players.first)
        why = refusal(key, button: button, player: player)
        return why if why

        KEYS_A_BUTTON.times do |other|
          change([:key, player, button, other], nil) if other != slot && @now[[:key, player, button, other]] == key
        end
        change([:key, player, button, slot], key)
        @notice = nil
      end

      def bind_hotkey(hotkey, key)
        why = refusal(key, hotkey: hotkey)
        return why if why

        change([:hotkey, hotkey], key)
        @notice = nil
      end

      # The button's first gamepad button. One another console button has as its first swaps with
      # it, so A and B can be swapped by choosing one; one another has as its second is taken off it.
      def bind_pad(button, pad)
        was = pad_of(button)
        @console_buttons.each do |each|
          change([:pad, each.setting, 0], was) if each.setting != button && pad_of(each.setting) == pad
          (1...PADS_A_BUTTON).each { |slot| change([:pad, each.setting, slot], nil) if @now[[:pad, each.setting, slot]] == pad }
        end
        change([:pad, button, 0], pad)
        @notice = @pad_map = nil
      end

      # Keys and gamepad buttons as they start, the game's own among them, and each gamepad its own
      # player again. A button's own key is taken off a hotkey given it since, and that is said.
      def reset_keys
        @problems = []
        @candidate = @now.dup
        put_starting_keys(@candidate, @key_players)
        add_game_keys(@candidate)
        clear_clashing_keys
        key_slots.each { |slot, _owner| change(slot, @candidate[slot]) }
        fresh = {}
        fill_starting_pads(fresh)
        fresh.each { |slot, pad| change(slot, pad) }
        @now.keys.each { |name| change(name, nil) if name.is_a?(Array) && name.first == :gamepad } if @key_players.size > 1
        @notice = @problems.empty? ? nil : "Keys are back as they were. #{@problems.join(' ')}"
        @pad_map = nil
      end

      def reset_hotkeys
        listed_hotkeys.each { |hotkey| change([:hotkey, hotkey.setting], key_owner(hotkey.key) ? nil : hotkey.key) }
        @notice = nil
      end

      # What a console button is on, and a hotkey, as a menu line says it.
      def button_text(place, player = @key_players.first)
        button = BUTTONS[place]
        keys = keys_of(button.setting, player).map { |key| key_name(key) }
        pads = pads_of(button.setting).map { |pad| pad.to_s.tr("_", " ").sub("dpad", "d-pad") }
        "#{keys.empty? ? 'none' : keys.join(', ')} / #{pads.join(', ')}"
      end

      def hotkey_text(place) = key_name(hotkey_of(HOTKEYS[place].setting))

      # What a menu line of keys or gamepads (a WindowMenu line of kind :button, :hotkey or
      # :gamepad) says at its right: what it is on now, or that it is being chosen.
      def text_for(line)
        return capture_prompt if choosing?(line)

        case line.kind
        when :button then button_text(line.place, line.player)
        when :gamepad then (player = player_of_gamepad(line.place)) ? "Player #{player}" : "no player"
        else hotkey_text(line.place)
        end
      end

      # Something has changed since the settings were last written.
      def unwritten? = @unwritten
      def mark_written = @unwritten = false

      # Every setting so far came from the file every game shares, and is not the own of the file
      # read next, a game's: that file keeps only what it holds, and what changes while it plays.
      def mark_inherited = @owned.clear

      # The settings as text for the file: every one, for the file every game shares, or with
      # +own_only+ only those the file being written to holds for itself, for a game's own.
      def text(own_only: false)
        all = !own_only
        lines = ["# The window's settings: one `name = value` to a line, and a line starting with # is a note.",
                 "# The window writes this file when something is changed in its menu, and reads it when it opens,",
                 "# so it can be edited by hand while the window is closed."]
        if own_only
          lines << "# This is one game's own file. It holds only what this game changes: every other setting comes"
          lines << "# from the file every game shares, so a change there still reaches this game."
        end
        lines << "scale = #{@now[:scale]}" if all || @owned[:scale]
        lines << "fullscreen = #{on_off(@now[:fullscreen])}" if all || @owned[:fullscreen]
        lines << "volume = #{@now[:volume]}" if all || @owned[:volume]
        lines << "mute = #{on_off(@now[:muted])}" if all || @owned[:muted]
        lines << "frame_rate = #{on_off(@now[:frame_rate])}" if all || @owned[:frame_rate]
        lines << "frame_time = #{on_off(@now[:frame_time])}" if all || @owned[:frame_time]
        lines << "fast_forward_speed = #{@now[:fast_forward_speed]}" if all || @owned[:fast_forward_speed]
        lines << "" << "# Keys, as SDL names them (Backspace, Right Shift, Left, X). A button has a line for each of its keys."
        BUTTONS.each do |button|
          lines.concat(key_lines(button.setting, ONE_PLAYER)) if all || owns_keys?(button.setting, ONE_PLAYER)
        end
        lines.concat(player_lines)
        lines << "" << "# Gamepad buttons: south, east, west, north, back, guide, start, left_stick, right_stick,"
        lines << "# left_shoulder, right_shoulder, dpad_up, dpad_down, dpad_left, dpad_right, left_trigger, right_trigger."
        lines << "# A button has a line for each of its own."
        BUTTONS.each do |button|
          next unless all || PADS_A_BUTTON.times.any? { |slot| @owned[[:pad, button.setting, slot]] }

          first, *more = pads_of(button.setting)
          name = button.setting == :y ? @y_line : button.setting
          [first, *(more - @game_pads.fetch(button.setting, []))].each { |pad| lines << "pad.#{name} = #{pad}" }
        end
        if all || PADS_A_BUTTON.times.any? { |slot| @owned[[:pad, :other_y, slot]] }
          pads_of(:other_y).each { |pad| lines << "pad.#{@other_y_line} = #{pad}" }
        end
        lines << "" << "# Keys the window keeps for itself. A console button cannot use one of them."
        HOTKEYS.each do |hotkey|
          # Record's line is written wherever this file owns the setting and nowhere else, so a
          # file nobody set it in gets no line for a hotkey the desktop build does not have.
          every = all && hotkey.setting != :record
          next unless every || @owned[[:hotkey, hotkey.setting]]

          lines << "hotkey.#{hotkey.setting} = #{key_name(hotkey_of(hotkey.setting))}"
        end
        "#{lines.join("\n")}\n"
      end

      # Reads settings text over what is there now: each line it names a setting in replaces that
      # one and leaves the others, and that setting is now the file's own. Gives what could not be
      # used, a sentence each.
      def read(text)
        @problems = []
        @candidate = @now.dup
        # The game's own keys come off first and go back on at the end, wherever the file leaves
        # them free: a key the file gives to something else is the player's, and is no clash.
        remove_game_controls(@candidate)
        @touched = {}
        # Bytes that are no letters are kept as question marks, so such a line is said and skipped.
        text.dup.force_encoding(Encoding::UTF_8).scrub("?").split("\n", -1).each_with_index do |raw, index|
          @line = index + 1
          next add_problem("that line is too long to be a setting, so it is left out.") if raw.bytesize > LONGEST_LINE

          line = raw.strip
          next if line.empty? || line.start_with?("#")
          next add_problem("\"#{line}\" is not `name = value`, so it is left out.") unless line.include?("=")

          name, value = line.split("=", 2).map(&:strip)
          read_line(name.downcase, value)
        end
        refuse_escape
        yield_unchosen_keys
        clear_clashing_keys
        # The file holds none of the game's own keys and gamepad buttons (#text), so they are added
        # again wherever it left them free.
        add_game_keys(@candidate)
        add_game_pads(@candidate)
        @now = @candidate
        @pad_map = nil
        @problems
      end

      private

      def owns_keys?(button, player) = KEYS_A_BUTTON.times.any? { |slot| @owned[[:key, player, button, slot]] }

      # The lines of a button's keys for keyboard player +player+. The game's own keys are left out:
      # the game adds them again as it starts, and the file every game shares must not give them to
      # every game.
      def key_lines(button, player)
        name = player == ONE_PLAYER ? "key.#{button}" : "key.p#{player}.#{button}"
        keys = keys_of(button, player)
        keys -= @game_keys.fetch(button, []) if player == @key_players.first
        keys.empty? ? ["#{name} = none"] : keys.map { |key| "#{name} = #{key_name(key)}" }
      end

      # The two keyboard players' keys and the players of the gamepads, those somebody chose.
      def player_lines
        lines = [1, 2].product(BUTTONS).flat_map do |player, button|
          owns_keys?(button.setting, player) ? key_lines(button.setting, player) : []
        end
        seats = @owned.keys.filter_map { |name| name[1] if name.is_a?(Array) && name.first == :gamepad }
        lines.concat(seats.sort.map { |seat| "gamepad.#{seat} = #{@now[[:gamepad, seat]] || seat}" })
        return [] if lines.empty?

        ["", "# Two players at one keyboard (p1 and p2), and the player each gamepad plays.", *lines]
      end

      # Every button's keys as each layout starts them, for +players+, put in +into+.
      def put_starting_keys(into, players = KEYBOARD_PLAYERS)
        players.each do |player|
          BUTTONS.each do |button|
            keys = starting_keys(button, player)
            KEYS_A_BUTTON.times { |slot| into[[:key, player, button.setting, slot]] = keys[slot] }
          end
        end
      end

      def starting_keys(button, player)
        return button.keys if player == ONE_PLAYER

        IR::ComputerControls.keys_by_player.fetch(player).fetch(button.setting).map { |name| IR::ComputerControls::KEYS.fetch(name) }
      end

      # A button as a problem names it: whose, in a game with two keyboard players.
      def button_label(name, player) = player == ONE_PLAYER ? name : "player #{player}'s #{name}"

      # Why +key+ cannot be given to the +button+ or +hotkey+ asking, said in #notice, or nil.
      def refusal(key, button: nil, hotkey: nil, player: nil)
        return @notice = "Escape gives up choosing a key, so it cannot be one." if key == ESCAPE

        owner = key_owner(key)
        if owner && (owner.button != button || owner.player != player)
          return @notice = button_refusal_message(key, owner, player)
        end
        taken = hotkey_of_key(key)
        return unless taken && taken != hotkey

        name = HOTKEYS.find { |each| each.setting == taken }.name
        @notice = "#{key_name(key)} is the hotkey for \"#{name}\". Change that hotkey first, then this key can be used here."
      end

      # Why +key+ is refused to +player+'s button, another having it (+owner+).
      def button_refusal_message(key, owner, player)
        name = BUTTONS.find { |each| each.setting == owner.button }.name
        if owner.player == ONE_PLAYER || owner.player == player
          return "#{key_name(key)} is already the #{name} button. Clear it there first, then it can be used here."
        end

        "#{key_name(key)} is already player #{owner.player}'s #{name} button. Change it there first, then it can be used here."
      end

      # A setting given a new value, to be written. The value it has is no change.
      def change(name, value)
        return if @now[name] == value

        @now[name] = value
        @owned[name] = true
        @unwritten = true
      end

      def on_off(flag) = flag ? "on" : "off"

      def key_name(key)
        return "none" unless key

        given = @key_names.name(key)
        given.nil? || given.empty? ? "key #{key}" : given
      end

      # The key a name is, or nil for one that is not a key's. "key 4" is always understood.
      def key_named(name)
        return Regexp.last_match(1).to_i if name =~ /\Akey (\d+)\z/ && Regexp.last_match(1).to_i.positive?

        key = @key_names.key(name)
        key&.positive? ? key : nil
      end

      def add_problem(sentence) = @problems << "Line #{@line}: #{sentence}"

      def set_as_own(name, value)
        @candidate[name] = value
        @owned[name] = true
      end

      def read_line(name, value)
        case name
        when "scale" then read_number(:scale, value, WindowMenu::SCALES)
        when "volume" then read_number(:volume, value, 0..100)
        when "fast_forward_speed" then read_number(:fast_forward_speed, value, FAST_SPEEDS)
        when *FLAGS.keys then read_flag(name, value)
        when /\Akey\.p([12])\.(.*)\z/ then read_key(Regexp.last_match(2), value, Regexp.last_match(1).to_i)
        when /\Akey\.(.*)\z/ then read_key(Regexp.last_match(1), value, ONE_PLAYER)
        when /\Agamepad\.([1-9]\d*)\z/ then read_gamepad(Regexp.last_match(1).to_i, value)
        when /\Apad\.(.*)\z/ then read_pad(Regexp.last_match(1), value)
        when /\Ahotkey\.(.*)\z/ then read_hotkey(Regexp.last_match(1), value)
        else add_problem("there is no setting called \"#{name}\", so the line is left out.")
        end
      end

      def read_number(setting, value, range)
        number = value.to_i if value.match?(/\A[+-]?\d+\z/)
        return set_as_own(setting, number) if number && range.cover?(number)

        add_problem("#{setting} is a whole number from #{range.min} to #{range.max}, not \"#{value}\".")
      end

      def read_flag(name, value)
        flag = on_or_off(value)
        return add_problem("#{name} is on or off, not \"#{value}\".") if flag.nil?

        set_as_own(FLAGS.fetch(name), flag)
      end

      # on/off in the ways a person writes them; nil for neither.
      def on_or_off(value)
        return true if %w[on yes true 1].include?(value.downcase)

        false if %w[off no false 0].include?(value.downcase)
      end

      def read_gamepad(seat, value)
        player = value.to_i if value.match?(/\A\d+\z/)
        return set_as_own([:gamepad, seat], player) if player && player.between?(1, MOST_PLAYERS)

        add_problem("gamepad.#{seat} is a player from 1 to #{MOST_PLAYERS}, not \"#{value}\".")
      end

      def button_named(name) = BUTTONS.find { |button| button.setting.to_s.casecmp?(name) }

      def no_such_button(name)
        add_problem("there is no button called \"#{name}\" (they are #{BUTTONS.map(&:setting).join(', ')}).")
      end

      # The first line for a button replaces the keys it had; each after that adds one.
      def read_key(name, value, player)
        button = button_named(name) or return no_such_button(name)
        label = button_label(button.name, player)
        none = value.casecmp?("none")
        key = none ? nil : key_named(value)
        return add_problem("\"#{value}\" is not a key's name, so #{label} keeps the key it had.") if key.nil? && !none

        unless @touched[[player, button.setting]]
          KEYS_A_BUTTON.times { |slot| set_as_own([:key, player, button.setting, slot], nil) }
          @touched[[player, button.setting]] = true
        end
        return if key.nil?

        slot = KEYS_A_BUTTON.times.find { |at| @candidate[[:key, player, button.setting, at]].nil? }
        return add_problem("#{label} has room for #{KEYS_A_BUTTON} keys, so \"#{value}\" is left out.") unless slot

        set_as_own([:key, player, button.setting, slot], key)
      end

      # The button whose gamepad buttons the line "pad.+name+" holds, as its setting and the name a
      # player reads, or nil. :other_y is the Y line this console does not read.
      def pad_line(name)
        return [:other_y, "Y"] if name.casecmp?(@other_y_line)
        return [:y, "Y"] if name.casecmp?(@y_line)

        button = button_named(name)
        button && [button.setting, button.name]
      end

      def read_pad(name, value)
        setting, button_name = pad_line(name)
        return no_such_button(name) unless setting
        pad = PAD_BUTTONS.find { |each| each.to_s.casecmp?(value) }
        return add_problem("\"#{value}\" is not a gamepad button the window knows, so #{button_name} keeps the one it had.") unless pad

        # The first line for a button replaces its gamepad buttons; one after that adds one.
        touched = [:pad, setting]
        unless @touched[touched]
          (1...PADS_A_BUTTON).each { |slot| set_as_own([:pad, setting, slot], nil) }
          @touched[touched] = true
          return set_as_own([:pad, setting, 0], pad)
        end
        slot = (1...PADS_A_BUTTON).find { |at| @candidate[[:pad, setting, at]].nil? }
        return add_problem("#{button_name} has room for #{PADS_A_BUTTON} gamepad buttons, so \"#{value}\" is left out.") unless slot

        set_as_own([:pad, setting, slot], pad)
      end

      # +numbers+ (IR::ComputerControls.runtime_numbers) as the keys and the gamepad buttons the game adds,
      # each by the button it adds them to.
      def game_controls_in(numbers)
        count, *rest = numbers || [0]
        keys = Hash.new { |hash, button| hash[button] = [] }
        pads = Hash.new { |hash, button| hash[button] = [] }
        rest.first(3 * count).each_slice(3) do |button, kind, code|
          setting = BUTTONS.fetch(button).setting
          kind.zero? ? keys[setting] << code : pads[setting] << PAD_BUTTONS.fetch(code)
        end
        [keys.to_h { |button, list| [button, list.freeze] }.freeze, pads.to_h { |button, list| [button, list.freeze] }.freeze]
      end

      # The game's keys put in +into+ (a settings hash), each in its button's first free place,
      # wherever nothing else has it: a player who gave the key to something else keeps that. In a
      # game with two keyboard players they are player 1's.
      def add_game_keys(into)
        player = @key_players.first
        @game_keys.each do |button, keys|
          next unless console_has?(button)

          keys.each do |key|
            next if into.any? { |name, value| value == key && in_console?(name, %i[key hotkey]) }

            slot = KEYS_A_BUTTON.times.find { |at| into[[:key, player, button, at]].nil? } or next
            into[[:key, player, button, slot]] = key
          end
        end
      end

      def add_game_pads(into)
        @game_pads.each do |button, pads|
          next unless console_has?(button)

          pads.each do |pad|
            next if into.any? { |name, value| value == pad && in_console?(name, %i[pad]) }

            slot = PADS_A_BUTTON.times.find { |at| into[[:pad, button, at]].nil? } or next
            into[[:pad, button, slot]] = pad
          end
        end
      end

      # Whether +name+ (a settings hash's key) is a key, gamepad button or hotkey of one of +kinds+
      # that this window reads: a hotkey, or a button of the console.
      def in_console?(name, kinds)
        return false unless name.is_a?(Array) && kinds.include?(name.first)

        case name.first
        when :hotkey then @records || name[1] != :record
        when :key then @key_players.include?(name[1]) && console_has?(name[2])
        else console_has?(name[1])
        end
      end

      # The hotkeys this window has.
      def listed_hotkeys = @records ? HOTKEYS : HOTKEYS_WITHOUT_RECORD

      # The game's keys and gamepad buttons taken out of +from+, wherever they are on the button the
      # game gave them to (a second gamepad button only: the first is the player's choice).
      def remove_game_controls(from)
        player = @key_players.first
        @game_keys.each do |button, keys|
          KEYS_A_BUTTON.times { |slot| from[[:key, player, button, slot]] = nil if keys.include?(from[[:key, player, button, slot]]) }
        end
        @game_pads.each do |button, pads|
          (1...PADS_A_BUTTON).each { |slot| from[[:pad, button, slot]] = nil if pads.include?(from[[:pad, button, slot]]) }
        end
      end

      # Every button's gamepad buttons as VBlank's layout and the game's have them, put in +into+.
      def fill_starting_pads(into)
        BUTTONS.each do |button|
          start = button.setting == :y ? @y_pad : button.pad
          PADS_A_BUTTON.times { |slot| into[[:pad, button.setting, slot]] = slot.zero? ? start : nil }
        end
        add_game_pads(into)
      end

      def read_hotkey(name, value)
        hotkey = HOTKEYS.find { |each| each.setting.to_s.casecmp?(name) }
        return add_problem("there is no hotkey called \"#{name}\".") unless hotkey

        none = value.casecmp?("none")
        key = none ? nil : key_named(value)
        return add_problem("\"#{value}\" is not a key's name, so \"#{hotkey.name}\" keeps the key it had.") if key.nil? && !none

        set_as_own([:hotkey, hotkey.setting], key)
      end

      # Every key a button of the console or a hotkey has, in the order a clash is settled in, with
      # whose it is.
      def key_slots
        buttons = @key_players.product(@console_buttons).flat_map do |player, button|
          Array.new(KEYS_A_BUTTON) { |slot| [[:key, player, button.setting, slot], button_label(button.name, player)] }
        end
        buttons + listed_hotkeys.map { |hotkey| [[:hotkey, hotkey.setting], hotkey.name] }
      end

      # Where two players have keys of their own, a starting key nobody chose gives way to the same
      # key chosen for anything else: a hotkey given W while a game had one player takes it from
      # player 2's Up, and nothing is said.
      def yield_unchosen_keys
        return if @key_players == [ONE_PLAYER]

        slots = key_slots
        chosen = slots.filter_map { |slot, _| @candidate[slot] unless unchosen?(slot) }
        slots.each { |slot, _| @candidate[slot] = nil if unchosen?(slot) && chosen.include?(@candidate[slot]) }
      end

      # Whether +slot+ is a two players' key still as it starts, that no file or player set.
      def unchosen?(slot)
        kind, player, name, at = slot
        return false unless kind == :key && !@owned[slot]

        button = BUTTONS.find { |each| each.setting == name }
        @candidate[slot] == starting_keys(button, player)[at]
      end

      def refuse_escape
        key_slots.each do |slot, owner|
          next unless @candidate[slot] == ESCAPE

          @problems << "Escape gives up choosing a key, so #{owner} cannot use it and has no key."
          set_as_own(slot, nil)
        end
      end

      # No key is two things: where two have one, the later loses it and it is said. Two keys of
      # the same button are the same thing set twice, and are not a clash.
      def clear_clashing_keys
        slots = key_slots
        slots.each_with_index do |(later, later_owner), at|
          key = @candidate[later] or next
          earlier, earlier_owner = slots.first(at).find { |slot, _| @candidate[slot] == key }
          next unless earlier

          unless later_owner == earlier_owner && later.first == :key
            @problems << "#{key_name(key)} is used for both #{earlier_owner} and #{later_owner}. It stays with " \
                         "#{earlier_owner} and is taken off #{later_owner}."
          end
          set_as_own(later, nil)
        end
      end
    end
  end
end
