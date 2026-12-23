# frozen_string_literal: true

module VBlank
  module DSL
    # Tables in groups
    #
    # For a game with more data than its console can hold in memory at once, such as the maps,
    # enemies and numbers of many levels. `table_groups` keeps the tables of each level in a
    # numbered group, and the game loads the group of the level it is on. Only that group
    # needs room.
    #
    # A table is a list of numbers that the game reads and never changes, such as the map of a
    # level: `table :forest, [1, 0, 1]`.
    #
    # In this game each level's map is in a group of its own. It shows the forest, and A loads
    # the cave in its place.
    #
    # ```ruby picture=once frames=150 hold=a:75-77
    # screen :bitmap
    # forest = table :forest, [
    #   1, 0, 0, 0, 0, 1,
    #   0, 0, 1, 0, 0, 0,
    #   0, 1, 1, 1, 0, 0,
    #   1, 1, 1, 1, 1, 1
    # ]
    # cave = table :cave, [
    #   1, 1, 1, 1, 1, 1,
    #   1, 0, 0, 0, 0, 1,
    #   0, 0, 1, 1, 0, 0,
    #   1, 1, 1, 1, 1, 1
    # ]
    # levels = table_groups :levels, {
    #   0 => [:forest], 1 => [:cave]
    # }
    # level = 0
    # shown = -1
    # game_loop do
    #   level = 1 if pressed(:a)
    #   if level != shown
    #     # Load the level's group, then read it.
    #     levels.load level
    #     clear_screen :black
    #     repeat(24) do |at|
    #       x = (at % 6) * 32 + 24
    #       y = (at / 6) * 32 + 16
    #       if level == 0
    #         if forest[at] == 1
    #           fill_rect x, y, 30, 30, :green
    #         end
    #       elsif cave[at] == 1
    #         fill_rect x, y, 30, 30, :blue
    #       end
    #     end
    #     shown = level
    #   end
    # end
    # ```
    #
    # A table in a group can be read only while its group is loaded. No group is loaded until
    # the game loads one. A table in no group is there the whole time.
    #
    # A game that reads a table whose group is not loaded is wrong. The game's tests stop
    # there, with an error that names the table and the `load` to write. A built game does not
    # check: on a PlayStation it reads the numbers of another group.
    #
    # ### What it costs on each console
    #
    # * Game Boy Advance, Game Boy Color, Super Nintendo and Sega Genesis: the cartridge
    #   holds every table in reach the whole time. `load` reads nothing and costs nothing.
    # * DOS, and a build for a computer: the program holds every table in memory. `load`
    #   reads nothing and costs nothing.
    # * PlayStation: the build makes a disc with each group on it. Each set of groups has
    #   one room in memory, as big as its biggest group. `load` reads the group from the
    #   disc into that room, at about 300K a second, and the game waits until it is in. The
    #   music plays on. If the group is in the room already, `load` reads nothing.
    class TableGroups
      # The name the groups were given.
      attr_reader :name

      def initialize(builder, name)
        @builder = builder
        @name = name
      end

      # Loads group +which+ in place of the group that was loaded, and returns nil.
      #
      # +which+ is a number, a variable or an expression. A number naming no group leaves no group
      # loaded. On a console that keeps its groups on a disc, the game waits while the group is read:
      # about a third of a second for each 100K, as a level loaded on the console's own games.
      #
      # ```ruby
      # levels.load level
      # ```
      def load(which)
        refuse_fraction!(which)
        @builder.record_statement(IR::Build.load_table_group(@name, which: Value.node_for(which)))
        nil
      end

      private

      # A group's number is a whole number; a number with a fraction is kept multiplied up, and would
      # name some other group.
      def refuse_fraction!(which)
        return unless which.is_a?(Value) && which.fraction?

        raise ArgumentError, "`load` on :#{@name} was given a number with a fraction. A group's number is a whole " \
                             "number. To fix this, give it a whole number, like `#{@name}.load level.to_i`."
      end
    end
  end
end
