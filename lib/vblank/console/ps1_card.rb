# frozen_string_literal: true

module VBlank
  module Console
    # A PlayStation memory card as bytes (psx-spx, "Memory Card Data Format"): what the build writes
    # into a game, and what a test or a tool reads out of a card's 128K.
    #
    # A card is 16 blocks of 8K, each 64 frames of 128 bytes, read and written a frame at a time.
    # Block 0 is the card's own: frame 0 says "MC", and frames 1 to 15 are the directory, one frame
    # for each of the other fifteen blocks. A directory frame says whether its block is free, the
    # first of a file, one of its middle blocks or its last; the first block's frame also carries
    # the file's name and size, and every block's frame the number of the block after it. The last
    # byte of each frame of block 0 is its checksum, all the others XORed together.
    #
    # A file starts with a title frame ("SC", the name the console's card manager shows in Japanese
    # full-width letters, and the icon's colours) and its icon. The game's save memory is the bytes
    # after those two frames, through its blocks in order.
    module PS1Card
      SIZE = 0x2_0000
      FRAME = 128
      BLOCK = 0x2000
      FRAMES_A_BLOCK = BLOCK / FRAME
      FILE_BLOCKS = 15 # blocks a file can take: all but the card's own

      # A directory frame's state byte. A free block is A0h, or A1h to A3h where a file was deleted.
      FIRST_BLOCK = 0x51
      MIDDLE_BLOCK = 0x52
      LAST_BLOCK = 0x53
      FREE_BLOCK = 0xA0
      FREE_STATES = [0xA0, 0xA1, 0xA2, 0xA3].freeze

      SIZE_AT = 4     # a file's size in bytes, in its first block's frame
      NEXT_AT = 8     # the block after this one, numbered from nought (block 1 is 0); FFFFh for none
      NAME_AT = 10    # the file's name, up to 20 characters and a nought
      NAME_BYTES = 20
      NO_BLOCK = 0xFFFF
      CHECKSUM_AT = FRAME - 1

      # The title frame and the icon frame a file starts with, before the game's save memory.
      HEAD_BYTES = 2 * FRAME
      ICON_FLAG = 0x11 # one frame of icon
      BLOCKS_AT = 3    # in the title frame: how many blocks the file has
      TITLE_AT = 4
      TITLE_BYTES = 64
      COLOURS_AT = 96  # the icon's 16 colours, 15 bits each, red in the low bits

      # What the card manager's name for a file of VBlank's starts with. A game's files sold on disc
      # are named for the publisher's product code (BI, BA or BE first), so this is not one of
      # those.
      NAME_PREFIX = "VB-"

      # One file of a card: its name, and its blocks' numbers (1 to 15) in order.
      CardFile = Data.define(:name, :blocks)

      # The file one game saves in: its name, the game's title, how many bytes of save memory it
      # keeps, and how many of them the game's records take. The build writes it into the game, and
      # whoever runs the game reads its save memory out of a card with it: a card is the emulator's
      # save file.
      SaveFile = Data.define(:name, :title, :bytes, :filled) do
        # The save memory on +card+: FFh everywhere for a card without the file, as a game that
        # finds none starts.
        def memory_in(card) = PS1Card.save_memory(card, name, bytes) || "\xFF".b * bytes

        # A formatted card holding +memory+ (the bytes of the save memory) in this game's file, or
        # no file where nothing was saved in it.
        def file_of(memory, _clock = nil)
          card = PS1Card.formatted
          return card if memory.each_byte.all?(0xFF)

          PS1Card.with_file(card, name, title: title, save: memory, least: filled)
        end

        def clock_in(_card) = nil
      end

      module_function

      # The name the file of the game titled +title+ has: "VB-", the four characters a cartridge of
      # that title has (Cartridge::GameCode), and as much of the title as fits.
      def name_for(title)
        code = "#{NAME_PREFIX}#{Cartridge::GameCode.for(title)}"
        letters = title.to_s.upcase.gsub(/[^A-Z0-9]/, "")
        letters.empty? ? code : "#{code}-#{letters}"[0, NAME_BYTES]
      end

      # How many blocks a file holding +bytes+ of save memory takes.
      def blocks_for(bytes) = [(HEAD_BYTES + bytes + BLOCK - 1) / BLOCK, 1].max

      # The most save memory a file of +blocks+ blocks holds.
      def save_room(blocks) = (blocks * BLOCK) - HEAD_BYTES

      def checksum(frame) = frame.byteslice(0, CHECKSUM_AT).each_byte.reduce(0, :^)

      # +frame+ with its last byte its checksum.
      def with_checksum(frame)
        frame.dup.tap { |one| one.setbyte(CHECKSUM_AT, checksum(one)) }
      end

      def blank_frame = "\0".b * FRAME

      # The title frame of a file of +blocks+ blocks for the game titled +title+.
      def title_frame(title, blocks)
        frame = blank_frame
        frame[0, 2] = "SC".b
        frame.setbyte(2, ICON_FLAG)
        frame.setbyte(BLOCKS_AT, blocks)
        words = full_width(title)
        frame[TITLE_AT, words.bytesize] = words
        frame[COLOURS_AT, 32] = icon_colours.pack("v16")
        frame
      end

      # The icon, 16 by 16 pixels of 4 bits, the left pixel in the low half of its byte: a white
      # frame round a blue square.
      def icon_frame
        rows = Array.new(16) do |y|
          Array.new(16) { |x| [x, y].intersect?([0, 15]) ? 0 : ([x, y].intersect?([1, 14]) ? 1 : 2) }
        end
        rows.flat_map { |row| row.each_slice(2).map { |left, right| left | (right << 4) } }.pack("C*")
      end

      def icon_colours = [0x0000, 0x7FFF, 0x7C00].fill(0x0000, 3, 13)

      # +title+ as the console's card manager shows it: Shift-JIS, the letters their full-width
      # forms, cut to the room there is.
      def full_width(title)
        wide = title.to_s.each_char.map do |char|
          next "\u3000" if char == " "

          char.ord.between?(0x21, 0x7E) ? (char.ord + 0xFEE0).chr(Encoding::UTF_8) : char
        end
        wide.join.encode(Encoding::Windows_31J, invalid: :replace, undef: :replace, replace: "\u3000".encode(Encoding::Windows_31J))
            .b.byteslice(0, TITLE_BYTES)
      end

      # A card as the console formats it, with no files.
      def formatted
        card = "\0".b * SIZE
        header = blank_frame
        header[0, 2] = "MC".b
        card[0, FRAME] = with_checksum(header)
        (1..FILE_BLOCKS).each { |block| card[block * FRAME, FRAME] = free_entry }
        # The list of broken sectors, none of them broken.
        (16...36).each do |number|
          frame = blank_frame
          frame[0, 4] = "\xFF\xFF\xFF\xFF".b
          frame[NEXT_AT, 2] = [NO_BLOCK].pack("v")
          card[number * FRAME, FRAME] = with_checksum(frame)
        end
        card
      end

      def free_entry
        frame = blank_frame
        frame.setbyte(0, FREE_BLOCK)
        frame[NEXT_AT, 2] = [NO_BLOCK].pack("v")
        with_checksum(frame)
      end

      # The directory frame of one block of a file: +state+, the file's +size+ in its first block,
      # the block after it (1 to 15, or nil), and the file's name.
      def entry(state:, name:, size: 0, after: nil)
        frame = blank_frame
        frame.setbyte(0, state)
        frame[SIZE_AT, 4] = [size].pack("V")
        frame[NEXT_AT, 2] = [after ? after - 1 : NO_BLOCK].pack("v")
        frame[NAME_AT, name.bytesize] = name.b
        with_checksum(frame)
      end

      # The files on +card+, each with its chain of blocks.
      def files(card)
        (1..FILE_BLOCKS).filter_map do |block|
          frame = card.byteslice(block * FRAME, FRAME)
          next unless frame.getbyte(0) == FIRST_BLOCK

          CardFile.new(name: frame.byteslice(NAME_AT, NAME_BYTES).unpack1("Z*"), blocks: chain(card, block))
        end
      end

      def chain(card, first)
        blocks = [first]
        loop do
          after = card.byteslice((blocks.last * FRAME) + NEXT_AT, 2).unpack1("v")
          break if after >= FILE_BLOCKS || blocks.include?(after + 1)

          blocks << (after + 1)
        end
        blocks
      end

      def file(card, name) = files(card).find { |one| one.name == name }

      # The bytes of every block of the file +name+, in order; nil for a card without it.
      def file_bytes(card, name)
        found = file(card, name) or return nil
        found.blocks.map { |block| card.byteslice(block * BLOCK, BLOCK) }.join
      end

      # The save memory the file +name+ holds, +size+ bytes: what the file has no room for reads
      # FFh, as memory nothing was saved in does. Nil for a card without the file.
      def save_memory(card, name, size)
        bytes = file_bytes(card, name) or return nil
        bytes.byteslice(HEAD_BYTES, size).to_s.b.ljust(size, "\xFF".b)
      end

      # +card+ with a file +name+ added for the game titled +title+, holding +save+ in as few blocks
      # as keep every byte of it that is not FFh, and +least+ bytes of it at least; the free blocks
      # used are the first ones. Raises ArgumentError where the card has too few.
      def with_file(card, name, title:, save:, least: 0)
        filled = save.bytes.rindex { |byte| byte != 0xFF }
        count = blocks_for([filled ? filled + 1 : 0, least].max)
        free = (1..FILE_BLOCKS).select { |block| FREE_STATES.include?(card.getbyte(block * FRAME)) }
        raise ArgumentError, "this card has #{free.size} free blocks, and the file takes #{count}" if free.size < count

        blocks = free.first(count)
        card = card.dup
        bytes = title_frame(title, count) + icon_frame + save.b.byteslice(0, save_room(count)).to_s
        bytes = bytes.ljust(count * BLOCK, "\xFF".b)
        blocks.each_with_index do |block, i|
          card[block * BLOCK, BLOCK] = bytes.byteslice(i * BLOCK, BLOCK)
          state = if i.zero? then FIRST_BLOCK else (i == count - 1 ? LAST_BLOCK : MIDDLE_BLOCK) end
          card[block * FRAME, FRAME] = entry(state: state, name: name, size: (i.zero? ? count * BLOCK : 0), after: blocks[i + 1])
        end
        card
      end
    end
  end
end
