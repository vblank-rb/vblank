# frozen_string_literal: true

# A game's front door: it brings in a part, then the file that declares the game, which
# declares the game. The game is declared in a file
# brought in after the part: the part's `game_variables` is the compiler's all the same.
require_relative "compiled_front_door_game_part"
require_relative "compiled_front_door_game_declared"
