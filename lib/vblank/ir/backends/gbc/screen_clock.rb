# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class GBC
        # Where the screen was through a run, on the console's clock: the place of each blank and,
        # where the display was switched off and on between two, where its lines stopped and began.
        #
        # ### Why the blanks are not evenly apart
        #
        # A game's map is changed with the display off, and the display starts its frame again as it
        # is switched back on (Pan Docs, "LCD Control"). The frame that was running is longer by the
        # time the display was off, and every blank after it is that much later. The lines
        # themselves keep their length. The runtime switches the display off in the blank only, and
        # a run whose cartridge did otherwise is refused before the screen is asked anything here
        # (CheckedRun.display_off_difference), so the frame's lines go: the blank's, as far as
        # they had run, then off, then the screen's first drawn line.
        class ScreenClock
          # The lines of a blank: a frame's lines that are not drawn.
          BLANK_LINES = Console::GBCHardware::LINES - Console::GBCHardware::SCREEN_HEIGHT

          # +first_blank+ is the clock at the first blank and +line_cycles+ how many cycles a line
          # is. +requests+ is the clock of each blank the display asked for
          # (CheckedRun.blank_requests) and +switches+ each [clock, on] of the display turned on or
          # off. With neither, the blanks are a frame apart.
          def initialize(first_blank, line_cycles:, requests: [], switches: [])
            @line_cycles = line_cycles
            @frame_cycles = line_cycles * Console::GBCHardware::LINES
            behind = requests.empty? ? 0 : first_blank - requests.first
            @places = requests.empty? ? [first_blank] : requests.map { |request| request + behind }
            @offs = switches.filter_map { |cycle, on| cycle + behind unless on }
          end

          # The clock of blank +index+, the first being nought. Before the first and past the last
          # the blanks are a frame apart.
          def place(index)
            return @places.first + (index * @frame_cycles) if index.negative?
            return @places[index] if index < @places.size

            @places.last + ((index - @places.size + 1) * @frame_cycles)
          end

          # The number of the last blank begun at or before +cycle+.
          def index_by(cycle)
            return ((cycle - @places.first) / @frame_cycles).floor if cycle < @places.first
            return @places.size - 1 + ((cycle - @places.last) / @frame_cycles).floor if cycle >= @places.last

            @places.bsearch_index { |place| place > cycle } - 1
          end

          # The clock of the last blank begun at or before +cycle+.
          def last_blank_by(cycle) = place(index_by(cycle))

          # The clock of the first blank at or after +cycle+.
          def blank_after(cycle)
            index = index_by(cycle)
            place(index) == cycle ? cycle : place(index + 1)
          end

          # The first line of the screen that starts at or after +cycle+.
          def line_start(cycle)
            index = index_by(cycle)
            off = switched_off(index)
            return grid_line(place(index), cycle) unless off

            before = grid_line(place(index), cycle)
            return before if cycle < off && before < off

            [grid_line(drawn_from(index), cycle), drawn_from(index)].max
          end

          # The clock at which the screen's frames come to +frames+, the first blank being 1: the
          # line that far after its blank. The blank's lines that the display did not run before it
          # was switched off are skipped, to the first drawn line.
          def cycle_at(frames)
            index = frames.floor - 1
            into = (frames - frames.floor) * @frame_cycles
            off = switched_off(index)
            return place(index) + into unless off

            blank = BLANK_LINES * @line_cycles
            return place(index) + into if into < blank && place(index) + into < off

            place(index + 1) - (@frame_cycles - [into, blank].max)
          end

          # The screen's line at +cycle+ as the line register and the count of blanks give it, the
          # first blank being the first line of frame 1 (a frame's lines in each). The register
          # reads nought while the display is off.
          def line_at(cycle)
            index = index_by(cycle)
            off = switched_off(index)
            into = if off && cycle >= off
                     [((cycle - drawn_from(index)) / @line_cycles).floor, 0].max + BLANK_LINES
                   else
                     ((cycle - place(index)) / @line_cycles).floor
                   end
            ((index + 1) * Console::GBCHardware::LINES) + into
          end

          private

          def grid_line(from, cycle) = from + ((cycle - from).quo(@line_cycles).ceil * @line_cycles)

          # The clock the display was switched off at between blank +index+ and the one after, or
          # nil.
          def switched_off(index)
            return if index.negative?

            from = place(index)
            off = @offs.bsearch { |cycle| cycle > from }
            off if off && off < place(index + 1)
          end

          # The clock of the first drawn line of the frame that ends at blank +index+ + 1.
          def drawn_from(index) = place(index + 1) - (Console::GBCHardware::SCREEN_HEIGHT * @line_cycles)
        end
      end
    end
  end
end
