# frozen_string_literal: true

module VBlank
  module DSL
    # The lists a Background makes from what it was declared with, for the lines that write its
    # cells: the keys of its tileset, their tile numbers, its areas and its walls.
    #
    # Must stay out of background.rb, whose methods the compiler walks as game code at each place a
    # game writes them. Walked, a list is made a round of its block at a time, through the compiler,
    # at every one of those places. Here plain Ruby makes it.
    module BackgroundTileLists # :nodoc:
      private

      # The keys of the tileset that name a tile, in the order written.
      def keys_naming_tiles = @tile_index.reject { |_, index| index.nil? }.keys

      # Numbers in a row that a tile can be picked by: +first_number+ and those after it stand for
      # +keys+, nil for one that stands for none.
      KeyRun = Data.define(:first_number, :keys)

      # The numbers a tile can be picked by, as runs in order, so tests that halve the runs find the
      # one a number is in (Background#set_tile_picked_by).
      #
      # Where the game gave every tile a whole number for a key, a number is the key. The numbers
      # between two keys no more than MOST_GAP_IN_RUN (pack_cells.rb) apart each take an entry of a
      # run that stands for no tile. Keys further apart are in two runs, so a list never grows with
      # the distance between two keys. A wall is written under tests and not from a list
      # (#walls_follow_tiles?), so there a run is of keys with no gap.
      #
      # A key outside the range of the game's numbers is in no run, since no worked-out number can
      # be it, and where every key is outside it there is no run.
      #
      # With any other key, a number is a place among the keys, from 0: one run.
      def runs_of_picked_keys
        keys = keys_naming_tiles
        return [KeyRun.new(first_number: 0, keys: keys)] unless keys.all?(Integer)

        most_gap = walls_follow_tiles? ? 1 : MOST_GAP_IN_RUN
        numbers = keys.select { |key| key.between?(IR::Int32::MIN, IR::Int32::MAX) }
        runs = numbers.sort.slice_when { |before, after| after - before > most_gap }
        runs.map do |run|
          KeyRun.new(first_number: run.first, keys: (run.first..run.last).map { |number| number if @tile_index.key?(number) })
        end
      end

      # The tile number each of +keys+ names, nil for a nil key.
      def tile_numbers_of(keys) = keys.map { |key| key && @tile_index.fetch(key) }

      # The areas of a background that walks between them whose tileset has the key +tile+.
      def areas_with_key(tile) = @area_tiles.select { |area| area.tile_index.key?(tile) }

      # +areas+ grouped by the tile number each names +tile+.
      def areas_by_tile_number(areas, tile) = areas.group_by { |area| area.tile_index.fetch(tile) }

      # Every key of every area's tileset, once each.
      def keys_of_every_area = @area_tiles.flat_map { |area| area.tile_index.keys }.uniq

      # [cells, area] for each area of a background from the data pack that was told the cell +word+,
      # every area with cells for a number worked out as the game plays. Where no area was told it,
      # the first with cells, whose refusal names the cell.
      def areas_told_cell(word)
        with_cells = @area_pack_cells.each_with_index.select { |cells, _| cells }
        told = with_cells.select { |cells, _| !word.is_a?(Integer) || cells.writes?(word) }
        told.empty? ? with_cells.first(1) : told
      end

      # Every map's walls, one grid after another, a byte a cell. A map with no walls of its
      # own contributes a grid of zeros rather than being left out, so finding a map's walls
      # stays arithmetic on where the first one starts — the same bargain the maps themselves
      # make (see Builder#finalize_background_maps).
      def flat_walls
        @solid_cells.flat_map do |grid|
          (0...rows).flat_map { |r| (0...cols).map { |c| grid&.dig(r, c) ? 1 : 0 } }
        end
      end
    end
  end
end
