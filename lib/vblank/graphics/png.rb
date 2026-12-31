# frozen_string_literal: true

require "zlib"

module VBlank
  module Graphics
    # A picture of your own written as a PNG file. This is for the author of a game: use it in a
    # script of your own that draws art for the game to load, or a picture to look at, and do not
    # write a PNG writer.
    #
    # ```ruby
    # require "vblank"
    #
    # # A red ball, 16 across, see-through round it
    # red = VBlank::Graphics::Color.resolve(:red)
    # solid = Array.new(16 * 16) do |at|
    #   y, x = at.divmod(16)
    #   Math.hypot(x - 7.5, y - 7.5) < 8 ? 255 : 0
    # end
    # VBlank::Graphics::PNG.write("ball.png",
    #   width: 16, height: 16,
    #   pixels: [red] * solid.size, alpha: solid)
    # ```
    #
    # `pixels:` is an Array with one colour for each pixel, a row at a time from the top. A colour
    # is the console's own 15-bit number, as `Color.resolve`, `Color.rgb` (0 to 31 a channel) and
    # `Color.rgb8` (0 to 255) give it. A name such as `:red` is not a number: pass it through
    # `Color.resolve` first.
    #
    # `alpha:` makes parts of the picture see-through: one value for each pixel, from 0 for
    # see-through to 255 for solid. A see-through pixel still needs a colour in `pixels:`, and any
    # colour will do. Without `alpha:` every pixel is solid. `Image::TRANSPARENT` is not
    # see-through here: it writes a solid black pixel.
    #
    # A game loads the file with `image :ball, from: "ball.png", width: 16, height: 16,
    # transparent: true`. Loading it needs ImageMagick. Writing it needs no image tool: the
    # compression is Ruby's own.
    #
    # What a PNG is, since this writes one byte by byte. After an eight-byte signature it is a
    # run of chunks, each its length, a four-letter type, its data and a check over the two.
    # Three are enough: a header saying the size and how a pixel is stored, the pixels
    # themselves squeezed with the same compression a zip file uses, and an empty one to end.
    #
    # How a colour gets there. The console keeps a colour in 15 bits, five each for red, green
    # and blue, so a channel has 32 levels; a PNG pixel here is a whole byte for each of the
    # three, 256 levels a channel, and a fourth byte where `alpha:` is given. Each level is
    # stretched to fill the byte by repeating its top bits into the bottom, so black stays black
    # and full stays full — the same stretch a screen showing the console's picture does.
    #
    # It reads back a solid picture it wrote (#decode), which is what a test needs to hold a screen
    # to a picture a person approved. A picture with see-through parts, or one another tool wrote,
    # is Graphics::Image's to read.
    module PNG
      SIGNATURE = Ractor.make_shareable([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A].pack("C*"))

      # How a pixel is stored, as the header gives it: eight bits a channel; red, green and blue
      # with no table of colours between, or those three and how solid the pixel is. The three
      # noughts after that name the one way the format has of squeezing the rows and of
      # filtering them, and mark the rows as coming in order and not interlaced.
      SOLID_PIXELS = Ractor.make_shareable([8, 2, 0, 0, 0].pack("C5"))
      PIXELS_WITH_ALPHA = Ractor.make_shareable([8, 6, 0, 0, 0].pack("C5"))

      # A picture read back: its size, and the console's colours a row at a time from the top.
      Decoded = Data.define(:width, :height, :pixels)

      # The widest or tallest picture #decode reads, far past any screen: what a damaged header
      # asks for is then not unpacked.
      LARGEST_DECODED_SIDE = 4096

      # Bytes that are not a picture #encode wrote with every pixel solid.
      class Unreadable < StandardError
      end

      module_function

      # The picture in +bytes+, which #encode wrote with every pixel solid (a Decoded). Raises
      # Unreadable for anything else, a damaged file included.
      def decode(bytes)
        header, data = read_chunks(bytes.b)
        width, height = header.unpack("N2")
        raise Unreadable, "The picture is too large to read." if [width, height].max > LARGEST_DECODED_SIDE

        stride = 1 + (width * 3) # the byte that says how the row is stored, then the pixels
        rows = inflate_up_to(data, stride * height)
        raise Unreadable, "The picture's rows are not the size it says." unless rows.bytesize == stride * height

        pixels = []
        height.times do |y|
          raise Unreadable, "A row of the picture is packed a way this does not read." unless rows.getbyte(y * stride).zero?

          rows.byteslice((y * stride) + 1, width * 3).unpack("C*").each_slice(3) do |red, green, blue|
            pixels << ((red >> 3) | ((green >> 3) << 5) | ((blue >> 3) << 10))
          end
        end
        Decoded.new(width: width, height: height, pixels: pixels)
      rescue Zlib::Error
        raise Unreadable, "The picture's pixels cannot be unpacked."
      end

      # +data+ unpacked, stopped as soon as it passes +size+ bytes: a few thousand bytes can
      # unpack to gigabytes.
      def inflate_up_to(data, size)
        inflater = Zlib::Inflate.new
        rows = (+"").b
        collect = lambda do |part|
          rows << part
          raise Unreadable, "The picture holds more than its size says." if rows.bytesize > size
        end
        inflater.inflate(data, &collect)
        inflater.finish(&collect)
        rows
      ensure
        inflater&.reset
        inflater&.close
      end

      # The header chunk and the packed pixels of +bytes+, every chunk checked on the way.
      def read_chunks(bytes)
        raise Unreadable, "This is not a PNG picture." unless bytes.start_with?(SIGNATURE)

        header = nil
        data = (+"").b
        at = SIGNATURE.bytesize
        while (size = bytes.byteslice(at, 4)&.unpack1("N"))
          # A chunk is its length, its type, its body and its check, and a length from a damaged
          # file can be past what a String can be cut at.
          raise Unreadable, "The picture is cut off or damaged." if size > bytes.bytesize - at - 12

          body = bytes.byteslice(at + 4, size + 4)
          check = bytes.byteslice(at + size + 8, 4)
          whole = body && body.bytesize == size + 4 && check && check.bytesize == 4
          raise Unreadable, "The picture is cut off or damaged." unless whole && Zlib.crc32(body) == check.unpack1("N")

          case body.byteslice(0, 4)
          when "IHDR" then header = body.byteslice(4, size)
          when "IDAT" then data << body.byteslice(4, size)
          when "IEND"
            raise Unreadable, "The picture is stored a way this does not read." unless header&.byteslice(8, 5) == SOLID_PIXELS

            return [header, data]
          end
          at += size + 12
        end
        raise Unreadable, "The picture is cut off."
      end

      # The bytes of a PNG picture +width+ across and +height+ down. +pixels+ are the console's
      # colours, a row at a time from the top.
      #
      # +alpha+ makes it a picture with see-through parts, which is what a sprite's art is: how
      # solid each pixel is, in the same order, from 0 (see-through) to 255 (solid). Left out,
      # every pixel is solid.
      def encode(width:, height:, pixels:, alpha: nil)
        refuse_wrong_size!(width, height, pixels, alpha)
        refuse_alpha_outside_byte!(alpha) if alpha
        rows = (+"").b
        # A picture holds far fewer colours than pixels, so each is worked out the once.
        channels = Hash.new { |known, colour| known[colour] = eight_bit_channels(colour) }
        pixels.each_slice(width).with_index do |row, y|
          rows << "\0" # this row is stored as it stands
          row.each_with_index do |colour, x|
            rows << channels[colour]
            rows << [alpha[(y * width) + x]].pack("C") if alpha
          end
        end
        SIGNATURE + chunk("IHDR", [width, height].pack("N2") + (alpha ? PIXELS_WITH_ALPHA : SOLID_PIXELS)) +
          chunk("IDAT", Zlib::Deflate.deflate(rows)) + chunk("IEND", "".b)
      end

      # Write that picture to +path+, which is handed back.
      def write(path, **picture)
        File.binwrite(path, encode(**picture))
        path
      end

      # One chunk: how long its data is, its type, the data, and a check over the last two.
      def chunk(type, data)
        body = type.b + data
        [data.bytesize].pack("N") + body + [Zlib.crc32(body)].pack("N")
      end

      # A colour's red, green and blue as three bytes. Public for Diagnostics::Film, which hands a
      # side's picture to ffmpeg in the same colours a PNG of it holds.
      def eight_bit_channels(colour)
        [0, 5, 10].map { |shift| (colour >> shift) & 0x1F }.map { |level| (level << 3) | (level >> 2) }.pack("C3")
      end

      # A picture with no width or no height is a file no viewer opens. One handed over with
      # the wrong number of pixels would come out sheared: every row after the first would
      # start in the wrong place.
      def refuse_wrong_size!(width, height, pixels, alpha)
        unless width >= 1 && height >= 1
          raise ArgumentError,
                "A picture cannot be #{width} by #{height}. Its width and its height must each be at least 1."
        end
        unless pixels.length == width * height
          raise ArgumentError,
                "A picture #{width} by #{height} has #{width * height} pixels. This one was given " \
                "#{pixels.length} pixels. Give one color for each pixel, a row at a time from the top."
        end
        return if alpha.nil? || alpha.length == pixels.length

        raise ArgumentError,
              "A picture #{width} by #{height} has #{pixels.length} pixels. Its alpha: has " \
              "#{alpha.length} #{alpha.length == 1 ? 'value' : 'values'}. Give one alpha value for each pixel, from 0 to 255."
      end

      # How solid a pixel is has one byte in the file.
      def refuse_alpha_outside_byte!(alpha)
        wrong = alpha.find { |value| !(0..255).cover?(value) }
        return if wrong.nil?

        raise ArgumentError,
              "An alpha: value of #{wrong} is not possible. Each value must be from 0 to 255. " \
              "0 is see-through and 255 is solid."
      end
      private_class_method :inflate_up_to, :read_chunks, :chunk, :refuse_wrong_size!, :refuse_alpha_outside_byte!
    end
  end
end
