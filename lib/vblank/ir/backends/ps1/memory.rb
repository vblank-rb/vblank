# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class PS1
        # Where everything the game keeps lives while it runs.
        #
        # A PlayStation has 2 megabytes of main RAM, and the program itself is loaded into it (a PS-X
        # EXE). The rest is the game's: the runtime's own state, the game's variables and lists, and
        # the stack. What the game keeps comes FIRST, from the first byte a program owns, and the
        # program is loaded straight after it:
        #
        #   80010000h-...        the runtime's own state, then the game's variables and lists, upward
        #   ...-...              the program: code, tables (Linker), from the next 2K after those
        #   ...-...              free
        #   ...-801F7FFFh        the rooms filled as the game runs, counted down (#reserve_top)
        #   801F8000h-801FFFEFh  the stack, 32K, growing down from the top
        #   1F800000h-1F8003FFh  the scratchpad: the numbers read most (see below)
        #
        # Why that way round. Every place is given out while the program is still being written, and
        # the code is written with the places in it, so a place cannot wait to learn how big the
        # program came to. The program can: every address in it is a hole the Linker fills, and a PS-X
        # EXE's header says where it is loaded. So the places count up from a fixed start, and the
        # program goes where they end (#program_at). Neither has a size set aside: a small program
        # leaves the rest of the 2 megabytes to lists, and a game of few numbers leaves it to code and
        # tables. Whether the two fit together is known once both are (PS1#build).
        #
        # The game's code reaches its variables with one register. gp (the "global pointer") holds the
        # address 32K into the region, and a load or a store names a place as a signed 16-bit distance
        # from a register (`lw t0, -32760(gp)`), so the first 64K of the region is one instruction away.
        # A place past that takes one more instruction, to put the top half of its address in a
        # register first. gp is set at power-on and never changed.
        #
        # Every place is a whole number of words, and starts at an address that is a multiple of four:
        # the R3000 stops with an address error when it reads a word from anywhere else.
        #
        # The game's most-read numbers are in the scratchpad, not in main RAM. The processor has no cache
        # for data: every load from main RAM goes out over the bus and waits for it, several cycles
        # each, where a load from the scratchpad (1K inside the processor, at 1F800000h) takes one. The
        # console's own games kept the numbers their inner loops read there for that reason. So a game's
        # variables, and the numbers its routines keep of their own, are given the scratchpad first
        # (#reserve_scratchpad), as far as it goes, and main RAM after. The code reaches the scratchpad with
        # one register as it reaches the region with gp: fp holds 1F800000h from power-on (Boot), and
        # the scratchpad's 1K is a distance of 0 to 3FFh from it.
        class Memory
          FIRST = Console::PS1Hardware::EXE_AT
          STACK_TOP = Console::PS1Hardware::STACK_TOP
          STACK_BYTES = Console::PS1Hardware::STACK_BYTES
          LAST = Console::PS1Hardware::PROGRAM_END

          # Where gp points: 32K into the region, so a signed 16-bit distance reaches its first 64K.
          BASE = FIRST + 0x8000

          # The scratchpad, which fp points at.
          SCRATCHPAD_FIRST = Console::PS1Hardware::SCRATCHPAD
          SCRATCHPAD_LAST = SCRATCHPAD_FIRST + Console::PS1Hardware::SCRATCHPAD_SIZE

          # A PS-X EXE is a whole number of these blocks of 2K, so the program starts on one: then the
          # room left for it is a whole number of them too.
          PROGRAM_BLOCK = 0x800

          # Raised when the game keeps more than there is room for. It is the game's to fix, so it is a
          # refusal like the lowering's others, said to the author in the same way.
          class Full < LoweringError
            include MemoryFull
          end

          # The memories a listing names, for a game's author. The scratchpad is the quick one, as
          # the quick memory of the other consoles is.
          MAIN_AREA = "main memory"
          QUICK_AREA = "quick memory"

          # A listing's line for the room in main memory that neither is free nor holds a value. The
          # gap is what is left before the program starts, on a block of its own (#program_at).
          PROGRAM_LINE = "held back for the program's code and tables, and the gap before them, not for the game's values"

          def initialize
            @next = FIRST
            @last = LAST
            @next_scratchpad = SCRATCHPAD_FIRST
            @held_scratchpad = 0
            @places = {}
            @claims = []
            @scratchpad_claims = []
            @program_bytes = 0
          end

          # +bytes+ of RAM for +name+, and its address, counted up from the region's start. The same
          # name asked again is the same place.
          def reserve(name, bytes, kind: :framework, subject: nil)
            @places.fetch(name) do
              size = (bytes + 3) & ~3
              raise full_error(name, size, @next + size - @last) if @next + size > @last

              @claims << MemoryClaim.new(name: name, bytes: size, kind: kind, subject: subject)
              @places[name] = @next.tap { @next += size }
            end
          end

          # +bytes+ for +name+ at the top of the program's room, just under the stack, and its address,
          # counted down. What goes here is not cleared at power-on and is not in the program: a room
          # the runtime fills as the game runs (a group of tables read from the disc, TableRooms), so it
          # needs no bytes in the PS-X EXE and no time clearing it. The program's room ends below it.
          def reserve_top(name, bytes)
            @places.fetch(name) do
              size = (bytes + 3) & ~3
              raise full_error(name, size, @next - (@last - size)) if @last - size < @next

              @claims << MemoryClaim.new(name: name, bytes: size, kind: :framework, subject: nil)
              @places[name] = (@last -= size)
            end
          end

          # +bytes+ of the scratchpad kept for places asked later with +from_held+, the numbers the
          # code reads most (Lowering#face_number_places): every other place stops short of them.
          def hold_scratchpad(bytes)
            @held_scratchpad = bytes
          end

          # +bytes+ for +name+ in the scratchpad while it has room, and in the region (#reserve) once it
          # has not. The room held (#hold_scratchpad) is given only to a place asked +from_held+,
          # which takes its bytes out of what is still held.
          def reserve_scratchpad(name, bytes, from_held: false, kind: :framework, subject: nil)
            @places.fetch(name) do
              size = (bytes + 3) & ~3
              held = from_held ? 0 : @held_scratchpad
              next reserve(name, bytes, kind: kind, subject: subject) if @next_scratchpad + size > SCRATCHPAD_LAST - held

              @held_scratchpad = [@held_scratchpad - size, 0].max if from_held
              @scratchpad_claims << MemoryClaim.new(name: name, bytes: size, kind: kind, subject: subject)
              @places[name] = @next_scratchpad.tap { @next_scratchpad += size }
            end
          end

          # Records how many bytes the program takes of the main memory it shares with the game's
          # values, which the Linker learns once it is written, for a listing to tell what is free.
          def record_program_size(bytes)
            @program_bytes = bytes
          end

          # The two memories as they are (Backends::MemoryArea): main memory, with what was counted
          # up from its start and down from the stack, and the program's own bytes
          # (#record_program_size) as held back from what is free; and the scratchpad. +short+ says
          # how many bytes over each was, where it ran out.
          def areas(short: {})
            total = LAST - FIRST
            values = used + (LAST - @last)
            program = @program_bytes.zero? ? 0 : [program_at - @next + @program_bytes, total - values].min
            [MemoryArea.new(name: MAIN_AREA, total: total, used: values, claims: @claims.dup, held_back: program,
                            held_back_for: PROGRAM_LINE, held_back_needs: @program_bytes, overflow: short.fetch(MAIN_AREA, 0), every_number_whole: true),
             MemoryArea.new(name: QUICK_AREA, total: SCRATCHPAD_LAST - SCRATCHPAD_FIRST, used: scratchpad_used,
                            claims: @scratchpad_claims.dup, every_number_whole: true)]
          end

          # How many bytes of the scratchpad are in use, which the runtime clears at power-on as it clears
          # the region.
          def scratchpad_used = @next_scratchpad - SCRATCHPAD_FIRST

          # Whether +address+ is in the scratchpad.
          def self.scratchpad?(address) = address >= SCRATCHPAD_FIRST && address < SCRATCHPAD_LAST

          # The address +name+ was given.
          def [](name) = @places.fetch(name)

          def reserved?(name) = @places.key?(name)

          # Every name and where it went, for reading a running game back.
          def places = @places.dup

          # How many bytes of the region are in use, which the runtime clears at power-on.
          def used = @next - FIRST

          # Where the program is loaded: the first block past what is in use. Asked once everything has
          # its place, since a place given out afterwards would land in the program.
          def program_at = (@next + PROGRAM_BLOCK - 1) & ~(PROGRAM_BLOCK - 1)

          # How many bytes the program may take from there, up to the stack.
          def program_room = @last - program_at

          # The distance of +address+ from where fp points (the scratchpad's start), or nil when it is not
          # in the scratchpad.
          def self.distance_from_scratchpad(address) = scratchpad?(address) ? address - SCRATCHPAD_FIRST : nil

          # The distance of +address+ from where gp points, or nil when it is too far for one instruction.
          def self.distance_from_base(address)
            distance = address - BASE
            distance.between?(-0x8000, 0x7FFF) ? distance : nil
          end

          private

          def full_error(name, size, short_by)
            Full.new(full_message(name, size, @last - @next), memory: self, short: { MAIN_AREA => short_by })
          end

          def full_message(name, bytes, left)
            "This game keeps more than the PlayStation build has room for. #{name.sub(/\A./, &:upcase)} needs " \
              "#{bytes} bytes, and #{[left, 0].max} are left. A list is the usual cause. To fix this, give the " \
              "game's lists smaller capacities, or use fewer variables."
          end
        end
      end
    end
  end
end
