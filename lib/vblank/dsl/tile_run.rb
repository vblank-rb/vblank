# frozen_string_literal: true

module VBlank
  module DSL
    # Tiles the game paints itself
    #
    # Use them when the game works out the pixels itself: a ripple, a flame, a picture unpacked
    # as it runs. For shapes, stamps, letters and numbers, use Builder#canvas instead, which has
    # a word for each.
    #
    # `tiles :box, from: pixels, count: n` hands one back: a run of tiles whose pixels live in an
    # Array of bytes of the game's own.
    #
    # Writing into the Array changes nothing on screen by itself, because the screen draws its tiles
    # out of video memory, not out of the Array. #changed asks for the bytes to be copied there in
    # the gap before the next frame, so the player never sees a picture half copied. Here a wave
    # rolls through a small box: each frame the game works out every pixel, then says `changed`.
    #
    # ```ruby picture=loop frames=64
    # # Where the top of the water is at each of
    # # 32 places across the box.
    # TOPS = (0...32).map do |x|
    #   angle = x * Math::PI / 16
    #   (12 + 6 * Math.sin(angle)).round
    # end
    #
    # VBlank.game "WAVE", consoles: %i[gba] do
    #   screen :tiled, backdrop: rgb(3, 4, 7)
    #   tops = table :tops, TOPS
    #   # A box 8 tiles wide and 4 high. A tile
    #   # is 32 bytes, and a byte is two pixels
    #   # side by side.
    #   pixels = Array.new(1024, 0, width: :byte)
    #   box = tiles :box, from: pixels, count: 32,
    #       colors: %i[transparent blue white]
    #   map = (0..3).map do |row|
    #     (1..8).map { |col| row * 8 + col }
    #   end
    #   water = background :water, tiles: :box,
    #                              map: map
    #   water.scroll_to(-88, -64)
    #   step = 0
    #   func(:ripple) do
    #     repeat(32) do |x|
    #       top = tops[(x + step) % 32]
    #       col = x / 4 * 32 + x % 4
    #       repeat(32) do |y|
    #         at = y / 8 * 256 + y % 8 * 4 + col
    #         # each digit is a pixel's place in
    #         # colors: 2 white, 1 blue, 0 none
    #         pixels[at] = 0x00 if y < top
    #         pixels[at] = 0x22 if y == top
    #         pixels[at] = 0x11 if y > top
    #       end
    #     end
    #     box.changed
    #   end
    #   # paint once, so the box starts full
    #   call :ripple
    #   game_loop do
    #     step += 1
    #     call :ripple
    #   end
    # end
    # ```
    class TileRun
      # The name the tiles were declared with.
      attr_reader :name

      def initialize(builder, name)
        @builder = builder
        @name = name
      end

      # Shows the Array's pixels on the next frame.
      #
      # Saying it several times in one frame is still one copy, and saying it every frame copies
      # every frame, which is what a box typing a letter a frame wants.
      #
      # * `now:` - true copies the pixels where the line is, inside the frame's own work, so they
      #   show on this frame: a letter typed on the frame the button was read. The price is that
      #   the console may be drawing the screen while the copy is made, so for one frame the top
      #   of the picture can be old and the bottom new.
      #--
      # The Color locks its video memory while it draws, so its lowering packs the list here and
      # puts it in between frames, in time for the same picture.
      #++
      def changed(now: false)
        Condition.refuse_as_option!(:changed, :now, now)
        now ? @builder.emit_tile_copy_in_place(@name) : @builder.request_tile_copy(@name)
        nil
      end
    end
  end
end
