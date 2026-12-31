# frozen_string_literal: true

module VBlank
  module IR
    # The keys and gamepad buttons a game adds for a computer (Builder::Input#computer_keys and
    # #computer_gamepad). A build that plays on a computer (the desktop window, `vblank run`, the
    # web page) starts with VBlank's own layout — the arrows, X for A, Z for B, and the rest — and
    # these are added to it (to player 1's, in a game for two or more players): more keys for a
    # button, never a key moved. So a pinball game can have
    # D press A as well as X, while the right arrow stays Right for its menus.
    #
    # No key presses two buttons. A key the layout already gives a button, or that the window keeps
    # for itself (pause, the menu, fast forward), is refused when the game is built, in plain words.
    # A key pressing two buttons would make a game's menus misread it, and a player who changes one
    # of the two in Controls could not tell which one they changed.
    #
    # A console's cartridge never reads this: its buttons are the console's own.
    #
    # Each runtime is handed the layout as one list of numbers (.runtime_numbers): how many entries, then
    # for each its button (its place in Buttons::NAMES), 0 for a key or 1 for a gamepad button, and
    # the key's USB number (which is SDL's scancode for it; the web page turns it into the browser's
    # name) or SDL's number for the gamepad button.
    module ComputerControls
      KEY = 0
      PAD = 1

      # The buttons a computer's window has keys for, every console's, in the order Buttons::NAMES
      # lists them. A window reads only its console's (Live::Settings's +buttons+).
      BUTTONS = Buttons::NAMES

      # The most keys, and gamepad buttons, one button has in a window (rg_window.h's
      # RG_WINDOW_KEYS_A_BUTTON and RG_WINDOW_PADS_A_BUTTON).
      MOST_KEYS = 2
      MOST_PADS = 2

      # The keys a game can name, by the USB number each runtime reads them by. Letters are :a to
      # :z, digits 0 to 9.
      LETTER_KEYS = ("a".."z").each_with_index.to_h { |letter, at| [letter.to_sym, 4 + at] }.freeze
      DIGIT_KEYS = { 1 => 30, 2 => 31, 3 => 32, 4 => 33, 5 => 34, 6 => 35, 7 => 36, 8 => 37, 9 => 38, 0 => 39 }.freeze
      OTHER_KEYS = { enter: 40, escape: 41, backspace: 42, tab: 43, space: 44, minus: 45, equals: 46, left_bracket: 47,
                     right_bracket: 48, backslash: 49, semicolon: 51, quote: 52, backquote: 53, comma: 54, period: 55,
                     slash: 56, right: 79, left: 80, down: 81, up: 82, left_ctrl: 224, left_shift: 225, left_alt: 226,
                     right_ctrl: 228, right_shift: 229, right_alt: 230 }.freeze
      KEYS = LETTER_KEYS.merge(DIGIT_KEYS).merge(OTHER_KEYS).freeze

      # VBlank's own layout: the keys each button starts on (the window's, rg_window.c's
      # button_kinds; the page's, rg_page.js's PAGE_KEYS), in a game for one player. X, Y, C, L2 and
      # R2 have theirs only in a window for a console that has them: L2 and R2 are E and R, on the
      # top row beside Q and W.
      LAYOUT_KEYS = Ractor.make_shareable({ a: %i[x], b: %i[z], select: %i[backspace right_shift], start: %i[enter], right: %i[right],
                      left: %i[left], up: %i[up], down: %i[down], r: %i[s], l: %i[a], x: %i[w], y: %i[q], c: %i[c],
                      l2: %i[e], r2: %i[r] })

      # --- two people at one keyboard ---
      #
      # A game whose `players:` seats two or more starts its two keyboard players on these, not on
      # LAYOUT_KEYS; players 3 and 4 are gamepads only, since four people do not fit round one
      # keyboard. A player changes either player's keys in the window's menu. Every computer build
      # reads these two tables (.keyboard_numbers), so no window has a copy of its own.
      #
      # ### Why these keys
      #
      # A keyboard is a grid of wires, and most laptops have no diode at each key: when three keys
      # at three corners of a rectangle of that grid are held, the fourth corner reads as held too
      # ("ghosting"), and a controller that sees it drops a key or presses a wrong one (D. Dribin,
      # "Keyboard Matrix Help", https://www.dribin.org/dave/keyboard/one_html/). Against the grid of
      # a ChromeOS standard laptop keyboard (Linux, include/dt-bindings/input/cros-ec-keyboard.h),
      # both players' directions, A and B together never ghost; some sets with the shoulders, X or Y
      # held too do, as they would with any choice. Player 1's X and Z against player 2's W A S D
      # ghost often, which is why player 1's A and B each have a second key by the arrows. No button
      # for A or B is Ctrl, Alt or Shift: a browser takes Ctrl with W to close its tab, and Windows
      # takes five presses of Shift as a request for its sticky keys.
      #
      # Player 1 keeps the arrows, so a game for two played by one person plays as before. X Z C,
      # and period, comma and slash, are A B C in the same order; so are player 2's H G J. X and Y
      # are above them (O I, and Y T), the shoulders further along (K L, and V B), and L2 and R2 on
      # the right of P (the brackets) and on 5 and 6. Select and Start are Backspace or right Shift
      # and Return for player 1, and 1 and 2 for player 2.
      FIRST_PLAYER_KEYS = Ractor.make_shareable({ a: %i[x period], b: %i[z comma], select: %i[backspace right_shift],
                                                  start: %i[enter], right: %i[right], left: %i[left], up: %i[up],
                                                  down: %i[down], r: %i[l], l: %i[k], x: %i[o], y: %i[i], c: %i[slash],
                                                  l2: %i[left_bracket], r2: %i[right_bracket] })
      SECOND_PLAYER_KEYS = Ractor.make_shareable({ a: %i[h], b: %i[g], select: [1], start: [2], right: %i[d],
                                                   left: %i[a], up: %i[w], down: %i[s], r: %i[b], l: %i[v], x: %i[y],
                                                   y: %i[t], c: %i[j], l2: [5], r2: [6] })

      # Whether a game whose build seats +max_players+ (0 or nil for none named) has two keyboard
      # players, and a gamepad of its own for each player.
      def self.several_players?(max_players) = max_players.to_i > 1

      # The keys each keyboard player starts on (player => button => key names) in such a game.
      def self.keys_by_player = { 1 => FIRST_PLAYER_KEYS, 2 => SECOND_PLAYER_KEYS }

      # What a computer build reads of them: how many entries, then for each a player, a button (its
      # place in BUTTONS) and a key's USB number; [0] for a game that seats one.
      def self.keyboard_numbers(max_players)
        return [0] unless several_players?(max_players)

        entries = keys_by_player.flat_map do |player, layout|
          BUTTONS.each_with_index.flat_map do |button, at|
            layout.fetch(button).map { |name| [player, at, KEYS.fetch(name)] }
          end
        end
        [entries.length, *entries.flatten]
      end

      # The keys the window keeps for itself, and what for: no button can have one. The desktop
      # window's hotkeys, the web page's (F for fullscreen), Escape, which stops choosing a key, and
      # the key above Tab, which opens the menu.
      WINDOW_KEYS = Ractor.make_shareable({ p: "Pause", n: "Step one frame", m: "Mute", f: "Fullscreen on a web page", tab: "Fast forward",
                      escape: "giving up choosing a key", backquote: "the menu" })

      # A gamepad's buttons, by SDL's number for each, and its two triggers after them. A trigger is
      # an axis to SDL and the Gamepad API, not a button, so it has a number of the windows' own
      # (rg_window.h's RG_PAD_LEFT_TRIGGER): a window reads it as down from Buttons::HELD_FROM, and
      # L2 and R2 read how far it is pulled.
      PADS = { south: 0, east: 1, west: 2, north: 3, back: 4, guide: 5, start: 6, left_stick: 7, right_stick: 8,
               left_shoulder: 9, right_shoulder: 10, dpad_up: 11, dpad_down: 12, dpad_left: 13, dpad_right: 14,
               left_trigger: 15, right_trigger: 16 }.freeze

      # The gamepad buttons none of the Advance's buttons has in VBlank's layout, on the desktop or
      # on a web page (whose face buttons are the other way round), and which open no menu.
      FREE_PADS = %i[west north left_stick right_stick].freeze

      # The gamepad buttons X, Y and C start on, in a window for a console that has them, which are
      # then not free there. See .more_layout_pads for the one console where Y starts elsewhere.
      MORE_LAYOUT_PADS = Ractor.make_shareable({ x: :north, y: :west, c: :west, l2: :left_trigger, r2: :right_trigger })

      # The name the settings file keeps the gamepad button of a Y beside a C under. It has a line
      # of its own, apart from the Y of every other console, since the two start on different
      # buttons.
      Y_BESIDE_C_SETTING = "genesis_y"

      # Whether a console of +buttons+ has both a C and a Y: the Genesis, whose C is one of its
      # three main buttons and keeps the left face button.
      def self.y_beside_c?(buttons) = buttons.include?(:c) && buttons.include?(:y)

      # MORE_LAYOUT_PADS for a console of +buttons+: a Y beside a C starts on the right shoulder.
      def self.more_layout_pads(buttons)
        y_beside_c?(buttons) ? MORE_LAYOUT_PADS.merge(y: :right_shoulder) : MORE_LAYOUT_PADS
      end

      # The gamepad buttons free in a window for a console of +buttons+.
      def self.free_pads(buttons) = FREE_PADS - more_layout_pads(buttons).slice(*buttons).values

      # How many gamepad buttons each button starts with.
      LAYOUT_PADS = 1

      # The entries for +given+ (button => key name, or a list of them), as [button, :key, name]
      # triples, or a friendly error naming what cannot be. +max_players+ is the most players the
      # build seats: a game for two or more keeps player 2's keys free. +console+ is the build's
      # (a Console::Description): only its buttons can be named, and only their keys are taken.
      def self.keys_entries!(given, console:, max_players: nil)
        entries = entries_of(given, :computer_keys, console)
        refuse_same_twice!(entries, :computer_keys)
        several = several_players?(max_players)
        layout = several ? FIRST_PLAYER_KEYS : LAYOUT_KEYS
        fix = ->(button) { key_fix_message(button, entries, layout: layout, several: several, buttons: console.buttons) }
        entries.each { |button, name| refuse_key!(button, name, layout: layout, buttons: console.buttons, fix: fix) }
        entries.each { |button, name| refuse_second_player_key!(button, name, console.buttons, fix: fix) } if several
        refuse_crowded!(entries, :computer_keys, "keys", most: MOST_KEYS) { |button| layout.fetch(button).length }
        entries.map { |button, name| [button, :key, name] }
      end

      # ...and for gamepad buttons.
      def self.pads_entries!(given, console:)
        entries = entries_of(given, :computer_gamepad, console)
        refuse_same_twice!(entries, :computer_gamepad)
        entries.each { |button, name| refuse_pad!(button, name, free_pads(console.buttons)) }
        refuse_crowded!(entries, :computer_gamepad, "gamepad buttons", most: MOST_PADS) { LAYOUT_PADS }
        entries.map { |button, name| [button, :pad, name] }
      end

      # The list of numbers each runtime reads, for a program's entries (nil for none): how many,
      # then a button, KEY or PAD, and the key's or gamepad button's number for each.
      def self.runtime_numbers(entries)
        list = Array(entries)
        [list.length, *list.flat_map do |button, kind, name|
          kind == :key ? [BUTTONS.index(button), KEY, KEYS.fetch(name)] : [BUTTONS.index(button), PAD, PADS.fetch(name)]
        end]
      end

      def self.entries_of(given, verb, console)
        given.flat_map do |button, names|
          refuse_button!(button, verb, console)
          Array(names).map { |name| [button, name] }
        end
      end

      def self.refuse_button!(button, verb, console)
        return if console.buttons.include?(button)

        raise ArgumentError, "`#{verb} #{button}:` names no button the #{console.title} has. " \
                             "To fix this, use one of these: #{console.buttons.map { |each| ":#{each}" }.join(' ')}."
      end

      def self.refuse_same_twice!(entries, verb)
        entries.group_by(&:last).each do |name, uses|
          next if uses.length == 1

          raise ArgumentError, "`#{verb}` gives #{name.inspect} to #{uses.map { |button, _| ":#{button}" }.join(' and ')}. " \
                               "One key or gamepad button presses one button. To fix this, give it to one of them."
        end
      end

      def self.refuse_key!(button, name, layout:, buttons:, fix:)
        unless KEYS.key?(name)
          raise ArgumentError, "`computer_keys #{button}: #{name.inspect}` names no key VBlank knows. A key is a letter, a " \
                               "digit, or one of these: #{OTHER_KEYS.keys.map { |key| ":#{key}" }.join(' ')}. #{fix.call(button)}"
        end
        if (reason = WINDOW_KEYS[name])
          raise ArgumentError, "`computer_keys #{button}: #{name.inspect}` names a key the window keeps for itself " \
                               "(#{reason}). #{fix.call(button)}"
        end
        owner = layout.slice(*buttons).find { |_, keys| keys.include?(name) }&.first
        return unless owner

        raise ArgumentError, "`computer_keys #{button}: #{name.inspect}` names a key that already presses :#{owner} on a " \
                             "computer. A key presses one button, and :#{owner} must keep its key. #{fix.call(button)}"
      end

      def self.refuse_second_player_key!(button, name, buttons, fix:)
        theirs = SECOND_PLAYER_KEYS.slice(*buttons).find { |_, keys| keys.include?(name) }&.first
        return unless theirs

        raise ArgumentError, "`computer_keys #{button}: #{name.inspect}` names a key that presses player 2's :#{theirs} on a " \
                             "computer. This game is for more than one player, and player 2 must keep the key. " \
                             "#{fix.call(button)}"
      end

      # How an error says to mend the key given to +button+: with a key that is free in this game,
      # or, where the button has all the keys it has room for, by giving it none.
      def self.key_fix_message(button, entries, layout:, several:, buttons:)
        if layout.fetch(button).length >= MOST_KEYS
          return ":#{button} has #{MOST_KEYS} keys already, and a button has room for #{MOST_KEYS} keys on a computer. " \
                 "To fix this, remove `#{button}:` from `computer_keys`."
        end

        taken = WINDOW_KEYS.keys + layout.slice(*buttons).values.flatten + entries.map(&:last)
        taken += SECOND_PLAYER_KEYS.slice(*buttons).values.flatten if several
        free = [:space, *:a..:z].find { |key| !taken.include?(key) }
        "To fix this, give :#{button} a key that no button has. :#{free} is free."
      end

      def self.refuse_pad!(button, name, free)
        return if free.include?(name)

        why = PADS.key?(name) ? "is a button the window already uses. A gamepad button presses one button" : "names no gamepad button"
        raise ArgumentError, "`computer_gamepad #{button}: #{name.inspect}` #{why}. " \
                             "To fix this, use one of these: #{free.map { |pad| ":#{pad}" }.join(' ')}."
      end

      # A button given more than the window has room for (+most+), counting the ones it starts with.
      def self.refuse_crowded!(entries, verb, what, most:)
        entries.group_by(&:first).each do |button, added|
          has = yield(button)
          next if has + added.length <= most

          fix = most > has ? "give :#{button} at most #{most - has}" : "give them to another button"
          raise ArgumentError, "`#{verb}` gives :#{button} #{added.length} more #{what}, and it has #{has} already. " \
                               "A button has room for #{most} #{what} on a computer. To fix this, #{fix}."
        end
      end

      private_class_method :entries_of, :refuse_button!, :refuse_same_twice!, :refuse_key!, :refuse_second_player_key!,
                           :key_fix_message, :refuse_pad!, :refuse_crowded!
    end
  end
end
