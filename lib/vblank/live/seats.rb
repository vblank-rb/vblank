# frozen_string_literal: true

module VBlank
  module Live
    # Which gamepad was plugged in first, second and so on, in the window a person plays in (SDL):
    # its seat. The desktop window keeps the same rule in C (rg_seats.h) and the web page in
    # JavaScript (rg_page.js).
    #
    # Only a game whose `players:` seats two or more (#several_players?) is played this way; any
    # other plays as it always did, every gamepad and key player 1's.
    #
    # A gamepad plugged in takes the lowest seat no gamepad has, from 1 up, and keeps it while it
    # stays plugged in. It plays the player of its seat's number until player 1 gives it another in
    # the menu (Settings#player_of_gamepad): the first gamepad is player 1, beside the keyboard,
    # and the second player 2. A gamepad pulled out leaves its seat free for the next one plugged
    # in, and nobody else's changes.
    #
    # The keyboard is player 1's and player 2's, each with keys of their own (Settings). Players 3
    # and 4 are gamepads only.
    class Seats
      # Whether a game whose build seats +max_players+ (0 or nil for none named) gives each
      # gamepad a player of its own and player 2 keys.
      def self.several_players?(max_players) = IR::ComputerControls.several_players?(max_players)

      def initialize = @seats = {} # Each gamepad's seat, by the window's number for the gamepad

      # Gamepad +id+ plugged in: its seat, the lowest free one, or the one it has already.
      def join(id)
        @seats[id] ||= (1..).find { |seat| !@seats.value?(seat) }
      end

      # Gamepad +id+ pulled out: its seat is free.
      def leave(id) = @seats.delete(id)

      # The seat gamepad +id+ is in, or nil.
      def seat_of(id) = @seats[id]

      # The seats that have a gamepad, the lowest first.
      def taken = @seats.values.sort

      # +buttons+, plain names, as +player+'s (:left as player 3's is :p3_left), and a part pull among
      # them (IR::Buttons.pulls) the same.
      def self.buttons_as_player(buttons, player)
        buttons.map do |button|
          next IR::Buttons.name_for(button, player) unless button.is_a?(Hash)

          button.transform_keys { |name| IR::Buttons.name_for(name, player) }
        end
      end
    end
  end
end
