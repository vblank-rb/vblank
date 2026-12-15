# frozen_string_literal: true

module VBlank
  module DSL
    # What a list's colours are for the tiles of one background, worked out once for each list and
    # each place it is drawn in. Kept out of the files the compiler reads as game code: the work is
    # the build's own and runs as plain Ruby, never once for each `draw_with` the game writes.
    module BackgroundListColors # :nodoc:
      private

      # The colours of the list +name+, for the tiles drawn from the layer's list number +at+,
      # checked against them. The same answer for the same pair, so a layer drawn with a list again
      # does not check it again. Kept on the layer, which is made for one build.
      def list_colors_for(name, at)
        (@list_colors_by_pair ||= {})[[name, at]] ||=
          @builder.colors_to_draw_with([name], poses: tiles_drawn_from_list(at), subject: error_subject).first
      end

      # The tiles drawn from the layer's list number +at+, and any given its colours themselves
      # (Builder#lists_drawn_from). Found once for each list: a layer of thousands of tiles is
      # not searched again for every list it is drawn with.
      def tiles_drawn_from_list(at)
        (@tiles_by_list ||= {})[at] ||= begin
          own = drawn_lists[at]
          @tile_pictures.select do |pose|
            tile_list, tile_colors = @builder.list_drawn_from(pose)
            tile_colors == own.last && (tile_list == own.first || tile_list.nil?)
          end
        end
      end
    end
  end
end
