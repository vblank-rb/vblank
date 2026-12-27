# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class SNES
        # A second place in video memory for a layer's map, found as the cartridge is built.
        #
        # A map put up while the screen is on is too long for one blank, and copied into the map
        # the layer is showing it would be seen half copied. So a layer whose map can change has a
        # second place where there is room: the map is copied there while the old one stays up, and
        # the layer is pointed at it in the blank that sends the sprites and the scroll. The next
        # map goes back to the first place, and so on by turns.
        #
        # The room is video memory the game leaves over: the tile places past the last its
        # backgrounds or its sprites reach, and what is left of a layer's own place where its maps
        # are smaller than 64×64 cells. A layer with no room for one keeps its one place.
        module MapPlaces
          # The words of a map 32 cells each way, which is also the step a map can start on
          # (BGnSC counts in 1K words).
          SCREEN_WORDS = 0x400
          # The words of a layer's own place: a map 64 cells each way.
          LAYER_WORDS = 0x1000
          # A tile place of 32 bytes, in words.
          TILE_WORDS = 16

          # A map a layer is given: the grid (nil for a big map, brought into view as the view
          # moves), whether it is a big map, and whether the same grid can be put up again with
          # cells the game changed.
          Put = Data.define(:grid, :streamed, :again)

          # A run of free video memory: its first word and how many words.
          Free = Data.define(:word, :words)

          # What a build settles of the maps' places: +read+, the layers whose map's place the
          # game's code reads from work RAM; +seconds+, { layer => the word its second place starts
          # at }; +words+, { layer => how many words one of its maps takes }.
          Placing = Data.define(:read, :seconds, :words) do
            def read? = !read.empty?
          end

          # Stops a try that found second places for +layers+ its code does not read the place of,
          # so the next try reads it (SNES#settings_after).
          class NewSecondPlaces < StandardError
            attr_reader :layers

            def initialize(layers)
              super("the maps of layers #{layers.join(', ')} have second places the code does not read")
              @layers = layers
            end
          end

          module_function

          # { layer => the word its second place starts at } for each layer of +puts+
          # ({ layer => the Puts it is given }) whose map can change and that has room. The
          # backgrounds' tiles reach +background_places+ tile places and the sprites'
          # +sprite_places+.
          def second_places(puts, third_layer:, background_places:, sprite_places:)
            free = free_runs(puts, third_layer, background_places, sprite_places)
            changing = puts.keys.select { |layer| changes?(puts[layer]) }
            changing.sort_by { |layer| [-words_taken(puts, layer), layer] }.each_with_object({}) do |layer, places|
              words = words_taken(puts, layer)
              at = free.index { |run| run.words >= words }
              next unless at

              run = free[at]
              places[layer] = run.word
              free[at] = Free.new(word: run.word + words, words: run.words - words)
            end
          end

          # Whether a layer given +puts+ can be handed a map unlike the one it is showing.
          def changes?(puts)
            grids = puts.reject(&:streamed)
            return false if grids.empty?

            grids.map(&:grid).uniq.length + (puts.any?(&:streamed) ? 1 : 0) > 1 || grids.any?(&:again)
          end

          # The words the maps of +layer+ take in one place.
          def words_taken(puts, layer)
            return SCREEN_WORDS if layer >= Runtime::Picture::LAYER_MAPS.length

            given = puts.fetch(layer, [])
            return LAYER_WORDS if given.any?(&:streamed)

            given.map { |put| put.grid.bytes.bytesize / 2 }.push(SCREEN_WORDS).max
          end

          # The video memory nothing is kept in, lowest first.
          def free_runs(puts, third_layer, background_places, sprite_places)
            runs = Runtime::Picture::LAYER_MAPS.each_with_index.map do |at, layer|
              taken = words_taken(puts, layer)
              [at + taken, at + LAYER_WORDS]
            end
            tiles_end = third_layer ? Runtime::Picture::THIRD_LAYER_MAP : Runtime::Picture::LAYER_MAPS.first
            runs << [Runtime::Picture::BG_TILES + words_up_to_map_start(background_places), tiles_end]
            sprites_end = Runtime::Picture::SPRITE_TILES + (Art::MOST_SPRITE_TILES * TILE_WORDS)
            runs << [Runtime::Picture::SPRITE_TILES + words_up_to_map_start(sprite_places), sprites_end]
            merge_adjacent_runs(runs)
          end

          # The words of +places+ tile places, up to the next a map can start on.
          def words_up_to_map_start(places) = (places * TILE_WORDS).fdiv(SCREEN_WORDS).ceil * SCREEN_WORDS

          # +runs+ ([first word, one past the last]) as Frees, the empty ones left out and those
          # that touch made one.
          def merge_adjacent_runs(runs)
            kept = runs.select { |first, past| past > first }.sort
            joined = kept.each_with_object([]) do |(first, past), made|
              made.last && made.last[1] == first ? made.last[1] = past : made << [first, past]
            end
            joined.map { |first, past| Free.new(word: first, words: past - first) }
          end
        end
      end
    end
  end
end
