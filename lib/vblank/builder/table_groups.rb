# frozen_string_literal: true

module VBlank
  class Builder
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
    #--
    # A concern of Builder, mixed in so `table_groups` stays a flat DSL verb.
    #++
    module TableGroups
      # Groups tables by level, and returns a handle to say which group is loaded.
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
      #
      # ### Arguments
      #
      # * `name` - what the groups are called, in errors and reports.
      # * `groups` - each group's tables, as a hash from the group's number to a list of names. A
      #   table can be in more than one group of one set, and in one set only.
      def table_groups(name, groups)
        refuse_table_groups_named_twice!(name)
        refuse_table_groups_shape!(name, groups)
        refuse_table_in_two_sets!(name, groups)
        numbered = Array.new(groups.keys.max + 1) { |number| groups[number]&.uniq }
        node = Build.table_groups(name, groups: numbered)
        record(node)
        @table_groups[name] = node
        DSL::TableGroups.new(self, name)
      end

      private

      def refuse_table_groups_named_twice!(name)
        return unless @table_groups.key?(name)

        raise ArgumentError, "table_groups :#{name} is declared twice. Each set of groups needs its own name. " \
                             "To fix this, rename one of them."
      end

      def refuse_table_groups_shape!(name, groups)
        whole = ->(number) { number.is_a?(Integer) && number >= 0 }
        return if groups.is_a?(Hash) && !groups.empty? &&
                  groups.all? { |number, tables| whole.call(number) && tables.is_a?(Array) && tables.all?(Symbol) }

        raise ArgumentError, "table_groups :#{name} was given #{groups.inspect}. It needs each group's number " \
                             "with the names of its tables, like `table_groups :#{name}, { 0 => [:forest], 1 => [:cave] }`."
      end

      # A set of groups shares one room: a table in two sets would need a place in each.
      def refuse_table_in_two_sets!(name, groups)
        groups.values.flatten.uniq.each do |table|
          other = @table_groups.values.find { |node| node.tables.include?(table) } or next

          raise ArgumentError, "table_groups :#{name} names :#{table}, and table_groups :#{other.name} names it " \
                               "too. A table can be in one set of groups only. To fix this, put :#{table} in the " \
                               "groups of one set, or make a second table of the same numbers."
        end
      end

      # Once every table is declared: every table a group names is one, checked here and not where
      # the groups are written, since a game may group its tables before it declares them.
      def finalize_table_groups
        @table_groups.each_value do |node|
          node.tables.each do |table|
            next if declared_table?(table)

            raise ArgumentError, "table_groups :#{node.name} names :#{table}, which is not a table. " \
                                 "Declare it with `table :#{table}, ...`, or correct the name."
          end
        end
      end

      def declared_table?(name) = @program.walk.any? { |node| node.kind == :table && node.name == name }
    end
  end
end
