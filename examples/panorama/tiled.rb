# frozen_string_literal: true

module Panorama
  # The two scenes shown from tiles: a Super Nintendo and a Genesis. Nothing is painted as the game
  # runs; the console draws the background and the walker from the tiles it holds.
  module Tiled
    TILE = 8 # the side of a tile, in pixels

    def self.declare_screen(game) = game.screen(:tiled)

    # The picture cut into tiles: the pixels of each different 8×8 piece of it, once, and the map
    # that says which piece goes where, a row of piece numbers for each row of tiles.
    def self.cut
      pieces = {}
      map = Array.new(HEIGHT / TILE) do |row|
        Array.new(WIDTH / TILE) do |column|
          piece = Array.new(TILE * TILE) do |at|
            Panorama.color_at((column * TILE) + (at % TILE), (row * TILE) + (at / TILE))
          end
          pieces[piece] ||= pieces.size
        end
      end
      [pieces.keys, map]
    end

    # THE TITLE: the picture as a background, whole where it fits, panned where it does not.
    class Title < VBlank::Scene
      def initialize(pan)
        @pan = pan
        screen :tiled
        pieces, map = Tiled.cut
        pieces.each_with_index { |data, at| image :"piece#{at}", width: TILE, height: TILE, data: data }
        tiles :view_pieces, pieces.each_index.to_h { |at| [at, :"piece#{at}"] }
        @view = background :view_map, tiles: :view_pieces, map: map
      end

      def update
        # A background is scrolled by where the screen's corner is over it, which is above the
        # picture here, and left of it where the screen is the wider of the two.
        if screen_width >= WIDTH && screen_height >= HEIGHT
          @view.scroll_to (WIDTH - screen_width) / 2, (HEIGHT - screen_height) / 2
        else
          @view.scroll_to @pan.at, (HEIGHT - screen_height) / 2
          @pan.move(WIDTH - screen_width)
        end
      end
    end

    # THE WALK: gray ground over the whole screen, and the walker as a sprite.
    class Walk < VBlank::Scene
      def initialize
        screen :tiled
        image :ground_piece, width: TILE, height: TILE, data: Array.new(TILE * TILE, :gray)
        tiles :ground_pieces, "#" => :ground_piece
        image :walker, width: BOX, height: BOX, data: Array.new(BOX * BOX, :white)
        background :ground, tiles: :ground_pieces,
                            map: Array.new(screen_height / TILE) { "#" * (screen_width / TILE) }
        @x = WALK[0] / 2
        @y = WALK[1] / 2
        @walker = sprite :walker, at: [@x, @y]
      end

      def update
        @x += 2 if held(:right)
        @x -= 2 if held(:left)
        @y += 2 if held(:down)
        @y -= 2 if held(:up)
        @x = @x.clamp(0, screen_width - BOX)
        @y = @y.clamp(0, screen_height - BOX)
        @walker.move_to @x, @y
      end
    end
  end
end
