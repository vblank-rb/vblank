# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      # What the lowerings that keep a big map in the cartridge, and bring its cells into view as
      # the view moves, decide alike: which backgrounds are such maps, how big one may be, and
      # which of a background's maps is showing as the game runs. Each writes its own machine
      # code for it, and keeps its maps, and the cells the game changes of them, the way its
      # console's memory suits.
      #
      # A lowering mixes this in with `@set_tiles_by_name` (each background's `set_tile` steps by
      # its name) and `@shown_maps` (empty), and gives #emit_first_map_shown.
      module BigMapRules
        # The most cells a map can be, across or down: 65,536 pixels, past any level.
        MOST_CELLS_EACH_WAY = 8192

        # Whether +bg+'s maps are brought into view as the view moves: one is bigger than the
        # console's grid, or they differ in size (IR::TileMap.streams?). A status bar never
        # scrolls, so it is put up whole whatever its maps.
        def self.big_map?(bg) = bg.streams? && !bg.bar?

        def self.any?(program) = program.walk.any? { |node| node.kind == :background && big_map?(node) }

        private

        def big_map?(bg) = BigMapRules.big_map?(bg)

        # Whether the game changes cells of +bg+.
        def map_changed_by_game?(bg) = @set_tiles_by_name.key?(bg.name)

        # What to say of +bg+ where one of its maps is wider or taller than the view is followed,
        # or nil. +console+ is the console's name.
        def big_map_too_wide_message(bg, console)
          most = MOST_CELLS_EACH_WAY
          return unless bg.every_map.any? { |map| TileMap.size_of(map).any? { |cells| cells > most } }

          "Background :#{bg.name} has a map more than #{most} cells across or down. The #{console} build " \
            "holds a map of #{most} cells each way at most. To fix this, cut the map into smaller ones."
        end

        # A number of the lowering's own for each of +backgrounds+ whose maps are brought into view,
        # saying which of them is showing: 0 at power-on and each time a scene puts it up, and each
        # map `show_map` names.
        def keep_shown_map_numbers(backgrounds)
          backgrounds.select(&:streams?).each do |bg|
            @shown_maps[bg.object_id] ||= keep_local(:"map_shown_#{@shown_maps.size}")
          end
        end

        def shown_map_variable(bg) = @shown_maps.fetch(bg.object_id)

        # A scene taking over shows the first map of each of +scenery+ again.
        def emit_first_maps_shown(scenery)
          scenery.select(&:streams?).each { |bg| emit_first_map_shown(shown_map_variable(bg)) }
        end
      end
    end
  end
end
