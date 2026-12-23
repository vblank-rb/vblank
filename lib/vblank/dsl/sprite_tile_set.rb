# frozen_string_literal: true

module VBlank
  module DSL
    # Sprite tiles the game rewrites
    #
    # A set of sprite tiles, made with `sprite_tiles`, is for a sprite with many poses and many
    # looks, where every pose of every look would not fit in the console's sprite memory. The set
    # holds the poses of one look, and loading other tiles into it changes them all at once. For a
    # few poses that fit, give the sprite `frames:` instead. For the same shape in other colours,
    # use Sprite#draw_with.
    #
    # A pose drawn from the set is a picture like any other (`image :spin0, tiles_from: :art,
    # pieces: [...]`), and loading new tiles into the set changes every pose that draws them. Here a
    # ball rolls across the screen in four poses. Half way across, one #copy_from gives it
    # stripes, and the same four poses spin on.
    #
    # ```ruby picture=loop frames=144
    # # A ball 32 pixels across, cut in slices
    # # like a cake, in four turns, one under the
    # # other. One ball has 2 slices, one has 8.
    # PLAIN, STRIPED = [1, 4].map do |cuts|
    #   (0...4096).map do |at|
    #     row, col = at.divmod(32)
    #     x = col - 15.5
    #     y = row % 32 - 15.5
    #     next 0 if x * x + y * y > 240
    #     around = Math.atan2(y, x) / Math::PI
    #     pose = row / 32
    #     turned = around * cuts - pose * 0.5
    #     turned.floor.even? ? 1 : 2
    #   end
    # end
    #
    # VBlank.game "SPIN", consoles: %i[gba] do
    #   screen :tiled, backdrop: rgb(3, 4, 7)
    #   colors :ball, %i[transparent red white]
    #   image :plain, width: 32, height: 128,
    #         colors: :ball, places: PLAIN
    #   image :striped, width: 32, height: 128,
    #         colors: :ball, places: STRIPED
    #   # Room for one ball: four poses of 16
    #   # tiles each.
    #   art = sprite_tiles :art, count: 64,
    #                            colors: :ball
    #   poses = (0..3).map do |n|
    #     pieces = (0..15).map do |at|
    #       [at % 4 * 8, at / 4 * 8, n * 16 + at]
    #     end
    #     image :"spin#{n}", tiles_from: :art,
    #                        pieces: pieces
    #   end
    #   ball = sprite :ball, at: [-32, 64],
    #                 frames: poses, rate: 6
    #   frame = -1
    #   game_loop do
    #     frame = (frame + 1) % 144
    #     ball.x = frame * 2 - 32
    #     # new tiles, and the same poses spin on
    #     if frame == 0
    #       art.copy_from :plain, at: 0,
    #                     count: 64, to: 0
    #     end
    #     if frame == 72
    #       art.copy_from :striped, at: 0,
    #                     count: 64, to: 0
    #     end
    #   end
    # end
    # ```
    class SpriteTileSet
      # The name the set was given.
      attr_reader :name

      def initialize(builder, name)
        @builder = builder
        @name = name
      end

      # Loads tiles into the set from a picture or a table, and returns the set.
      #
      # The set's tiles from `to` on take `count` tiles of `source`, from its tile `at` on. Every
      # pose drawing one of those tiles shows the new pixels in the picture of the pass that
      # loaded them. A load that would reach past the end of the set or of the source changes
      # nothing. A pass can load at most eight times, since the console copies a pass's loads in
      # the short gap after it.
      #
      # ```ruby
      # ball_tiles.copy_from :great_ball, at: kind * 4, count: 4, to: 0
      # ```
      #
      # * `source` - an image drawn from the set's colours, whose tiles are counted left to right
      #   and then top to bottom, or a `table` of bytes holding tiles as painted tiles keep them.
      # * `at:` - the first tile of the source to copy. The game can work it out as it runs.
      # * `count:` - how many tiles to copy: a number written in the game.
      # * `to:` - the first tile of the set to copy into. The game can work it out as it runs.
      def copy_from(source, at:, count:, to:)
        @builder.load_sprite_tiles(@name, source, at: at, count: count, to: to)
        self
      end
    end
  end
end
