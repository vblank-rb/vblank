# frozen_string_literal: true

# A game's front door: it brings in a part, then the file that declares the game, which names
# `plain_ruby: :compiled`. No file that brings the part in names a front end, and the game is declared in a file
# brought in after it: the part's `game_variables` is the compiler's all the same.
require_relative "compiled_front_door_game_part"
require_relative "compiled_front_door_game_declared"
