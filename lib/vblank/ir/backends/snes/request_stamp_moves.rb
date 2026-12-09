# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class SNES
        # Where to stamp the requests the cartridge took in by the wake next to the one the interpreter did
        # (CheckedRun#play_on_interpreter), as two tables: blank frame => moment for the plain requests, and row
        # stamp => moment for the requests sent at a row (the nth sound effect started on one is the nth on the other).
        # The interpreter stamps a plain request at its blank and a row's at its row, and takes either at the first
        # wake after; the cartridge takes it at the first tick the sound unit finds after it has read the words
        # (SoundStamps). Where the two wakes differ by one, the stamps say whether the cartridge was right to: a wake
        # earlier needs its tick to have come after the first word was read, a wake later needs the tick before the
        # last word was read. A request the stamps do not bear out is left, to be reported as a difference.
        #
        # ### The move is on the hearing
        #
        # What may fall a wake either side is the wake that HEARS the request, because a word read within a line of
        # a wake is on either side of it. Where the driver keys an effect only on a tick (`effects_start:
        # :on_next_tick`), the effect then starts on the next tick after the hearing, and one wake's difference in the
        # hearing is a whole tick's in the start. So the start tells which way the cartridge differs (a later start,
        # a later hearing), and the hearing is moved by one wake in that direction, not by the start's difference.
        # The interpreter then works out the start from the moved hearing, and the run reports a difference if it is
        # not where the cartridge started: a request heard two wakes late never agrees by this move.
        #
        # A row's word is the one the timed interrupt wrote at its line, so the moment the sound unit read it
        # (SoundStamps#row_word_seen) is the whole of the evidence: how late the interrupt came, and a send put off
        # for the mailboxes (Runtime::SoundRows) too, are in it.
        class RequestStampMoves
          # The moves, as the two tables.
          Moves = Data.define(:plain, :by_row)

          # +timeline+ is the IR::SoundTimeline, +stamps+ the SoundStamps of the cartridge, +rows+ the row stamps of the
          # interpreter's requests (Reference#row_request_stamps), and +heard_effects+ its effects each wake took in
          # (Reference#heard_effects). +starts_on_tick+ is whether the driver keys effects only on a tick.
          def initialize(timeline:, stamps:, rows:, heard_effects:, starts_on_tick:)
            @timeline = timeline
            @stamps = stamps
            @rows = rows
            @heard_effects = heard_effects
            @starts_on_tick = starts_on_tick
          end

          # The moves for the starts the interpreter made (+wanted+, each with the entry it logged and the wake that
          # made it) and the cartridge's (+taken+, each [wake number, entry]), the same requests in the same order.
          def moves(wanted, taken)
            plain = {}
            by_row = {}
            wanted.zip(taken).each do |placed, (took, entry)|
              next if took.nil? || entry != placed.entry || !placed.wake&.timer?

              # A song's first note sounds a wake after the wake that took the request in.
              lag = placed.entry.first == :note ? 1 : 0
              start = placed.wake.number - lag
              took -= lag
              wake, took, from_start = hearing_pair(placed.entry, start, took)
              next unless (took - wake).abs == 1

              row = @rows.find { |stamp| stamp > @timeline.timer_wake(wake - 1) && stamp <= @timeline.timer_wake(wake) }
              if row
                by_row[row] = moved_stamp(took, wake) if row_word_bears_out?(row, took, wake, from_start)
                next
              end
              next if placed.entry.first == :note # a plain song's start is not moved

              frame = (@timeline.timer_wake(wake) / @timeline.blank(1)).floor
              next unless @timeline.blank(frame) > @timeline.timer_wake(wake - 1)
              next unless words_bear_out?(frame, took, wake, from_start)

              plain[frame] = moved_stamp(took, wake)
            end
            Moves.new(plain: plain, by_row: by_row)
          end

          private

          # The wake the interpreter heard the request at and the wake the cartridge may have, as a pair. Where effects
          # start when heard, they are the start wakes themselves. Where they start on a tick, the interpreter's is
          # that of the last effect of the name heard at or before the start, and the cartridge's is one wake from it
          # toward the cartridge's start. The third element says the pair was worked out from a start (and so the later
          # wake is held to have started after the last word was read, too, see #words_bear_out?).
          def hearing_pair(entry, start, took)
            return [start, took, false] unless @starts_on_tick && entry.first == :sound_effect && took != start

            heard = @heard_effects.select { |effect| effect.name == entry[1] && effect.wake <= start }.max_by(&:wake)
            return [start, took, false] unless heard

            [heard.wake, heard.wake + (took > start ? 1 : -1), true]
          end

          # A moment to stamp a request at so the interpreter takes it in by wake +took+ (the cartridge's) and not +wake+
          # (its own), which are next to each other: just before the earlier of the two wakes, or just after it.
          def moved_stamp(took, wake)
            across = took < wake ? @timeline.timer_wake(took) : @timeline.timer_wake(wake)
            took < wake ? across - 1 : across + 1
          end

          # Whether the words of blank +frame+ were read as the cartridge's wake +took+ (not the interpreter's
          # +wake+) needs: before the tick that started it, or after the tick that started the wake before it.
          #
          # +from_start+ is a hearing worked out from a start: the cartridge's later start gives no sign that it
          # heard the request only one wake late, so the later wake must also have started after the last word was
          # read. A request heard two wakes late fails that, and is left to be reported.
          def words_bear_out?(frame, took, wake, from_start)
            span = @stamps.words_span(frame) or return false

            bears_out?(took, wake, span.first, span.last, from_start)
          end

          # The same for the word of the request sent at +row+, the moment of a row stamp.
          def row_word_bears_out?(row, took, wake, from_start)
            seen = @stamps.row_word_seen(row) or return false

            bears_out?(took, wake, seen, seen, from_start)
          end

          def bears_out?(took, wake, first, last, from_start)
            tick = @stamps.tick_moment([took, wake].min) or return false
            return tick > first if took < wake
            return false unless tick <= last

            return true unless from_start

            later = @stamps.tick_moment(took)
            !later.nil? && later > last
          end
        end
      end
    end
  end
end
