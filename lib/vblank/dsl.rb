# frozen_string_literal: true

# The things a game holds a handle to. A verb on Builder hands one of these back — a Value, a
# Sprite, a List, a Pool — and the game then talks to it. So this is the half of the surface a
# game names directly, along with the kinds of thing those handles are made of.

require_relative "dsl/whole"               # A plain whole number, and what one can do
require_relative "dsl/fraction"            # A number with a fractional part, kept in the low bits
require_relative "dsl/name_set"            # The names a variable or pool field can hold
require_relative "dsl/scale"
require_relative "dsl/refused"            # Something a game's code cannot do, said in plain words
require_relative "dsl/part_variables"     # The game variables made for instance variables of a part
require_relative "dsl/changing_word"
require_relative "dsl/value"
require_relative "dsl/condition"
require_relative "dsl/text_with_numbers" # Words with a game number in them, for draw_text
require_relative "dsl/branch"
require_relative "dsl/game_test"          # A test the game makes as it plays, asked by library files
require_relative "dsl/plain_ruby"          # A game block in normal Ruby, read with Prism and rewritten
require_relative "dsl/plain_ruby_call_changes" # What a call of game code in that block can change
require_relative "dsl/plain_ruby_arrays"   # Which Arrays in that block are game lists, and the list each makes
require_relative "dsl/plain_ruby_names"    # What each local name in that block is
require_relative "dsl/plain_ruby_promotion" # Which names in that block become game variables, and why
require_relative "dsl/plain_ruby_checks"   # What that block is refused
require_relative "dsl/plain_ruby_steps"    # What the rewritten block calls as it runs
require_relative "dsl/plain_ruby_counts"   # Ruby's counting loops, run by the game on a number it keeps
require_relative "dsl/plain_ruby_jumps"    # `break` and `next` in a loop the game runs
require_relative "dsl/plain_ruby_writes"   # What a write in that block does
require_relative "dsl/plain_ruby_item_questions" # Ruby's questions about items, such as max, in that block
require_relative "dsl/game_variables"     # What a `game_variables` line names and marks, read by both front ends
require_relative "dsl/game_file_loaders"  # Which files brought in each game file the rewrite reads, as the compiler asks too
require_relative "dsl/plain_ruby_instance_variables" # What an instance variable in game code is
require_relative "dsl/struct_settings"       # What a Struct's block says about an Array of it
require_relative "dsl/plain_ruby_struct_methods"  # A Struct's methods, read as game code wherever written
# A handle that does its work in game words is written in normal Ruby, as a game is, so it comes in
# the way a part of a game does. Everything above this line is what that needs.
require_relative "dsl/bounds"
require_relative "dsl/pixel_bounds"
require_relative "dsl/box"
require_relative "dsl/sort_order"   # Which way a game's sort! or sort_by! puts an Array
require_relative "dsl/list"
require_relative "dsl/save_data"
require_relative "dsl/save_list"  # What to save, kept before the record exists
require_relative "dsl/random_numbers"      # The random-number stream, for a save_data record to keep
require_relative "dsl/table"
require_relative "dsl/field_ref"
require_relative "dsl/pool_counting"  # How many things of a pool are live, or true of a block
require_relative "dsl/pool"
require_relative "dsl/struct_array"  # An Array of Structs game code changes, kept as a pool
require_relative "dsl/direction"
require_relative "dsl/grid"
require_relative "dsl/sprite"
require_relative "dsl/recolors"          # The other colours a sprite or pool can be drawn with
require_relative "dsl/picture_groups"      # A scene's sprite pictures in groups, some up at a time
require_relative "dsl/table_groups"        # Tables in groups, one loaded at a time
require_relative "dsl/hardware_sprite"
require_relative "dsl/mark"                # A picture over a sprite, with no place of its own
require_relative "dsl/place"               # A place made of flat faces, seen from a viewer
require_relative "dsl/viewer"              # The spot a place is seen from, and which way it faces
require_relative "dsl/screen_spot"         # Where a point of a place lands on the screen
require_relative "dsl/timer"
require_relative "dsl/clock"               # The date and time, as the cartridge's clock keeps them
require_relative "dsl/pass_job"            # A step an effect takes once a pass, started and stopped by the game
require_relative "dsl/spotlight"           # The game's light, and the darkness outside it
require_relative "dsl/sample"
require_relative "dsl/instrument"
require_relative "dsl/score_list"
require_relative "dsl/song_list"
require_relative "dsl/sound_effect_list"
require_relative "dsl/background_cell_blocks" # A block of a background's cells changed in one line
require_relative "dsl/background_list_colors" # What a list's colours are for one background, worked out once
require_relative "dsl/background"
require_relative "dsl/pack_cells"          # The cells a background from the data pack may be written later
require_relative "dsl/status_bar"
require_relative "dsl/tile_run"            # Tiles whose pixels the game paints, in a list of its own
require_relative "dsl/tile_picture_group"  # Tiles taking turns through pictures in the cartridge
require_relative "dsl/pack_tile_picture_group" # A data pack's tiles taking turns through pictures of the pack
require_relative "dsl/sprite_tile_set"     # Sprite tiles loaded from the cartridge, for poses drawn from them
require_relative "dsl/canvas"            # A picture the game draws into with words
require_relative "dsl/list_text"          # Words held in a list, drawn on a painted screen
require_relative "dsl/word_codes"         # The words a font draws at a worked-out column, as one table
require_relative "dsl/data_pack"           # The original's data, read through the pack made from the player's copy
require_relative "dsl/shell_screen"        # A shell's first screen, as a game makes it its own
require_relative "dsl/scene"               # A scene written as a class, which a game subclasses

module VBlank
  # The class a game's scene class inherits from (`class Sea < VBlank::Scene`), named beside `VBlank.game`
  # since a game writes it where it writes that.
  Scene = DSL::Scene
end
