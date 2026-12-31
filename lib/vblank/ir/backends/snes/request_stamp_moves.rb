# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class SNES
        # Where to stamp the requests the cartridge took in by the wake next to the one the
        # interpreter did (CheckedRun#play_on_interpreter), as two tables: blank frame => moment for
        # the plain requests, and row stamp => moment for the requests sent at a row (the nth sound
        # effect started on one is the nth on the other). The interpreter stamps a plain request at
        # its blank and a row's at its row, and takes either at the first wake after; the cartridge
        # takes it at the first tick the sound unit finds after the words are in the mailboxes
        # (SoundStamps). Where the two wakes differ by one, the stamps say whether the cartridge was
        # right to.
        #
        # A wake earlier needs its tick to have come after the first word was read, or its look
        # after the tick to have found the write that carried the request
        # (SoundStamps#looked_after_requests?): a tick can fall just before the blank's write, and
        # the look just after it. A plain request heard a wake later is excused by one state alone:
        # at its look after the tick, the program found mailbox 0 as it was before the write that
        # carried the request (SoundStamps#looked_before_requests?). The blank's interrupt takes a
        # while to reach that write, so a tick in between leaves the request to the next wake: to a
        # player, a song or an effect that now and then starts one wake later. A program that found
        # the words and woke without them is reported, and so is a request whose turn went by any
        # path but the blank's.
        #
        # A row's word is held to the runtime's row send (SoundStamps#row_word_sent_within_work?),
        # which the pass and the timed interrupt both send through, and to the moment the sound unit
        # read it. A request the stamps do not bear out is left, to be reported as a difference.
        #
        # ### The game's own plays and stops of recordings
        #
        # A `play` and a `stop` of a recording are turns the blank sends with the pass's asks
        # (Runtime::SoundProgram, "The game's own recordings"), and the program hears them at its
        # next wake, so a tick that falls about the blank's write leaves them a wake either side as
        # it does an effect's ask. The one state allowed is that one, shown the same way: a wake
        # earlier where the tick came after the first word was read or the look after it found the
        # blank's write, a wake later only where the look after the tick found mailbox 0 as it was
        # before that write (fullsnes, "SNES APU Main CPU Communication Port"). No play or stop is a
        # row's.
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
          # What the sound log calls a play and a stop of a recording.
          RECORDING_ENTRIES = %i[sample stop_sample].freeze

          # The moves, as the two tables.
          Moves = Data.define(:plain, :by_row)

          # +timeline+ is the IR::SoundTimeline, +stamps+ the SoundStamps of the cartridge, +rows+ the row stamps of the
          # interpreter's requests (Reference#row_request_stamps), and +heard_effects+ its effects each wake took in
          # (Reference#heard_effects), +effect_ticks+ the numbers of the wakes its effects' count came round on
          # (Reference#effect_tick_wakes). +starts_on_tick+ is whether the driver keys effects only on a tick.
          def initialize(timeline:, stamps:, rows:, heard_effects:, effect_ticks:, starts_on_tick:)
            @timeline = timeline
            @stamps = stamps
            @rows = rows
            @heard_effects = heard_effects
            @effect_ticks = effect_ticks
            @starts_on_tick = starts_on_tick
          end

          # The moves for the starts the interpreter made (+wanted+, each with the entry it logged
          # and the wake that made it) and the cartridge's (+taken+, each [wake number, entry]), the
          # same requests in the same order. +stops+ is the two logs' stops of the music in the same
          # shapes, paired among themselves, and moved only where the cartridge's is the later.
          # +recordings+ is the two logs' plays and stops of recordings, paired among themselves too
          # ("The game's own plays and stops of recordings").
          #
          # A plain request is moved by stamping its pass's blank, which moves every plain request of the pass. So a
          # plain move is left where a song's start was heard by the same wake, whose own start the stamp would move
          # with it, unevidenced. A song sent at a row is moved on its own row's word, which is the whole of its evidence.
          def moves(wanted, taken, stops: [[], []], recordings: [[], []])
            plain = {}
            by_row = {}
            songs_heard = wanted.filter_map { |placed| placed.wake.number - 1 if placed.entry.first == :note && placed.wake&.timer? }
            (wanted.zip(taken) + stops.first.zip(stops.last) + recordings.first.zip(recordings.last)).each do |placed, (took, entry)|
              next if took.nil? || !same_request?(entry, placed.entry) || !placed.wake&.timer?

              # A song's first note sounds a wake after the wake that took the request in.
              lag = placed.entry.first == :note ? 1 : 0
              wake, took, from_start = hearing_pair(placed.entry, placed.wake.number - lag, took - lag)
              next if wake.nil? || (took - wake).abs != 1

              if !RECORDING_ENTRIES.include?(placed.entry.first) && (row = @rows.find { |stamp| stamp > @timeline.timer_wake(wake - 1) && stamp <= @timeline.timer_wake(wake) })
                by_row[row] = moved_stamp(took, wake) if row_word_bears_out?(row, took, wake, from_start)
                next
              end
              # A stop, and a song's start, are moved only where the cartridge was late, on the
              # evidence of the blank's write.
              next if took < wake && (placed.entry.first == :stop_music || lag.positive? || songs_heard.include?(wake))

              frame = (@timeline.timer_wake(wake) / @timeline.blank(1)).floor
              next unless @timeline.blank(frame) > @timeline.timer_wake(wake - 1)
              next unless words_bear_out?(frame, took, wake, from_start)

              plain[frame] = moved_stamp(took, wake)
            end
            Moves.new(plain: plain, by_row: by_row)
          end

          private

          # Whether the cartridge's entry and the interpreter's are one request's. A stop is,
          # whatever each names: the cartridge's log names the tune stopped, the interpreter's does
          # not.
          def same_request?(taken, wanted)
            taken == wanted || (taken.first == :stop_music && wanted.first == :stop_music)
          end

          # The wake the interpreter heard the request at and the wake the cartridge may have, as a pair, or nil where
          # there is no pair to move. Where effects start when heard, they are the start wakes themselves. Where they
          # start on a tick, the pair is worked out from the start, and only where it can be:
          #
          # - the cartridge's start (+took+) is the tick next to the interpreter's, on the side it differs;
          # - the effect was heard once since the tick before +start+, so that hearing is the one the tick started
          #   (a hearing at or before the tick before was another's; two hearings of the name since started one effect,
          #   and moving either leaves the other to start it where it did).
          #
          # The cartridge's wake is that hearing's one wake toward the cartridge's start. The third element says the
          # pair was worked out from a start (and so the later wake is held to have started after the last word was
          # read, too, see #words_bear_out?).
          def hearing_pair(entry, start, took)
            return [start, took, false] unless @starts_on_tick && entry.first == :sound_effect && took != start

            at = @effect_ticks.index(start) or return nil
            toward = took > start ? 1 : -1
            return nil if (at + toward).negative? || @effect_ticks[at + toward] != took

            since = at.zero? ? 0 : @effect_ticks[at - 1]
            heard = @heard_effects.select { |effect| effect.name == entry[1] && effect.wake > since && effect.wake <= start }
            return nil unless heard.one?

            [heard.first.wake, heard.first.wake + toward, true]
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
          # +from_start+ is a hearing worked out from a start: the cartridge's later start gives no
          # sign that it heard the request only one wake late, so the later wake must also have
          # started after the last word was read. A request heard two wakes late fails that, and is
          # left to be reported. A wake earlier than the interpreter's needs its tick after the
          # first word was read, or its look to have found the blank's write. A wake later needs the
          # program's look after its tick to have found the mailbox as before that write
          # (SoundStamps#looked_before_requests?).
          def words_bear_out?(frame, took, wake, from_start)
            span = @stamps.words_span(frame) or return false
            return @stamps.looked_after_requests?(took, frame) || bears_out?(took, wake, span.first, span.last, from_start) if took < wake

            return false unless @stamps.looked_before_requests?(wake, frame)

            !from_start || heard_one_wake_late?(took, span.last)
          end

          # Whether wake +took+ started after +last+ was read: for a hearing worked out from a
          # start, what says the request was heard one wake late and not two.
          def heard_one_wake_late?(took, last)
            later = @stamps.tick_moment(took)
            !later.nil? && later > last
          end

          # The same for the word of the request sent at +row+, the moment of a row stamp.
          def row_word_bears_out?(row, took, wake, from_start)
            seen = @stamps.row_word_seen(row) or return false

            bears_out?(took, wake, seen, seen, from_start) do
              @stamps.row_word_sent_within_work?(row)
            end
          end

          # The block, where given, is asked only where the cartridge heard the request a wake
          # late, and says the 65816 wrote the words before it had done the interrupt that sent
          # them. Words written after that are a send that came late, and fail however the ticks
          # fall.
          def bears_out?(took, wake, first, last, from_start)
            tick = @stamps.tick_moment([took, wake].min) or return false
            return tick > first if took < wake
            return false unless tick <= last
            return false if block_given? && !yield

            !from_start || heard_one_wake_late?(took, last)
          end
        end
      end
    end
  end
end
