# frozen_string_literal: true

module VBlank
  module IR
    # The fog of a place's faces (Nodes::FillFace#fog): far things fade into one color.
    #
    # A game says three things: the distance ahead of the viewer where fog starts, the distance
    # where nothing shows but fog, and the fog's color. A distance is in wholes of the place, with
    # sixteen bits of fraction, and the color is 15 bits.
    #
    # ### What is exact, and what a console may round
    #
    # Exact on every console: where fog starts and where it is full, in the game's own distances,
    # and its color (as near as the screen holds it). So a face wholly nearer than the start shows
    # its own color, and one wholly past the end shows the fog's. Between the two the amount of
    # fog grows evenly with distance, and a console may round it: its amounts can be coarser, a
    # part of a face can share one amount, and a face can be blended between its corners' amounts.
    #
    # The reference interpreter draws the plain meaning, each pixel mixed by its own distance.
    # These are those sums.
    #--
    # Every build for a computer works the same sums in the same order (the runtimes' faces
    # files), so it draws the interpreter's pixels. A console whose drawing rounds tells the
    # interpreter how, in the check of its own build (Reference#fog_faces_with).
    #++
    module Fog
      # An amount of fog with eight bits of fraction: nothing but the fog's color.
      FULL = 256

      # The color of the picture +bitmap+ where it is one solid pixel, as a plain color face's is,
      # or nil for any other picture: a larger one, or one see-through pixel.
      def self.one_color_of(bitmap)
        return unless bitmap.width == 1 && bitmap.height == 1

        image = Assets::Image.of(bitmap)
        image.color_at(0) if image.drawn_at?(0)
      end

      # The distance one part of an amount covers: the way from start to end over FULL, at least
      # one.
      def self.distance_per_amount(from, to) = [(to - from) >> 8, 1].max

      # How much of the fog's color a point +distance+ ahead takes, 0 to FULL.
      def self.amount(distance, from, per_amount)
        return 0 if distance <= from

        ((distance - from) / per_amount).clamp(0, FULL)
      end

      # +color+ (15 bits) with +amount+ of +fog+ in it, each of red, green and blue on its own, to
      # the nearest.
      def self.mix(color, fog, amount)
        [0, 5, 10].sum do |at|
          own = (color >> at) & 31
          (own + (((((fog >> at) & 31) - own) * amount + (FULL / 2)) >> 8)) << at
        end
      end
    end
  end
end
