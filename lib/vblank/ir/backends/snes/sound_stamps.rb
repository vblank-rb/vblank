# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class SNES
        # The moments of a played cartridge's sound traffic, as bsnes stamps them (Diagnostics::SNESProbe
        # #take_sound_writes, #take_port_reads and #take_timer_ticks): each word the 65816 wrote to the sound
        # unit and when the sound unit's program saw it, and each time the program found its timer had come
        # round, which is when a wake starts. A checked run (CheckedRun) holds the cartridge to the interpreter
        # with these instead of with a latitude it fitted by hand.
        #
        # ### One axis
        #
        # The 65816 and the sound unit run on clocks of their own, and bsnes brings one up to the other only
        # when the 65816 touches a port, so the sound unit's clock at a write is its own, up to a few samples from
        # the master clock of the same write. A stamp is therefore not carried over from one write's pair of clocks
        # to the next (that moves a stamp by whatever the last sync was off by). All stamps are the sound unit's
        # clocks, which are exact among themselves, and one scale puts them on the timeline's axis
        # (IR::SoundTimeline, master clocks): a sound unit clock times the master clocks one of them lasts, less
        # where the blanks fall. That is the earliest mark of the run: a mark sent after the asks for effects falls
        # later in its own blank, by what the asks took, so the mark that says where blank n is, is the one that
        # fell least after n frames.
        #
        # ### Words
        #
        # The console's driver sends a command as four writes, the song and stops in ports 2 and 3, the command
        # in port 1 and then a number in port 0, which the sound unit's program waits on
        # (Runtime::SoundProgram, "The blank counter"). The blank itself is one write of port 0 alone, its high nibble
        # one more: that is the mark, and what the blank carries beside it (the asks for sound effects, the song and
        # stops) goes before it in words of their own, once and not at every blank. A word is seen when the sound unit
        # reads its number from port 0.
        class SoundStamps
          # One word to the sound unit: +command+ is what port 1 held, +written+ and +seen+ the
          # sound unit's clocks at the write of its number and at the program's read of it (nil
          # until it is read). +written_master+ is the write in the 65816's master clocks, which an
          # arrival of the 65816 at an address is in too, so the order of a write and an arrival
          # is read off them with no scale between.
          Word = Data.define(:command, :number, :written, :seen, :mark, :turn, :written_master, :bits) do
            # Whether this write of port 0 moved the blank counter, and whether it sent a turn: a
            # blank with nothing to send is the first alone, a blank's first turn is both.
            def mark? = mark
            def turn? = turn

            # A word of a request sent at a screen row: an effect's bit (the command holds EFFECT_BITS and a place) or
            # a song (ROW_SONG). A blank's asks are words of the first kind too, which only their moment tells apart.
            def row_request?
              command == Runtime::SoundProgram::ROW_SONG ||
                command & ~Runtime::SoundProgram::EFFECT_BITS_PLACE == Runtime::SoundProgram::EFFECT_BITS
            end
          end

          # One write to a register of the S-DSP (#dsp_writes), with the S-DSP's clock at it.
          DSPWrite = Data.define(:register, :value, :clocks)

          # The moments the words of one blank were seen between, first and last, on the timeline's axis.
          Span = Data.define(:first, :last)

          # How many marks, from the first, place the blanks. A mark falls a few master clocks either side of its
          # blank, so the least of them keeps falling as a run goes on; the blanks stay where the first marks put them,
          # so a wake that fell one side of a blank is counted on that side for the rest of the run.
          MARKS_PLACING_BLANKS = 16

          # The sound unit's clocks in a sample.
          CLOCKS_A_SAMPLE = 32

          # +console+ is the Console::Description of the game's console, whose frame and sound unit give the axis.
          def initialize(console, counts_blanks: true, keeps_writes: false)
            @dsp_writes = ([] if keeps_writes)
            @console = console
            @counts_blanks = counts_blanks # whether mailbox 0 holds the blank counter in its high nibble
            @counter = nil # ...and that nibble, as the last word left it
            @words = []
            @mark_offset = nil # the least a mark's moment has fallen after its blank's number of frames, master clocks
            @marks = [] # the index into @words of each blank's mark, blank 1 first
            @ticks = [] # the sound unit's clock at each timer tick, wake 1 first
            @looks = {} # mailbox 0 at the look after each tick, by the tick's sound unit clock
            @held = [] # the writes of a word begun and not finished
            @unseen = [] # the words written and not yet read, oldest first
            @key_ons = [] # every value written to the S-DSP's KON that keys a voice, oldest first
            @watched_ram = {} # by address, the byte of sound RAM the program last wrote there (#keep_drop_counts)
            @dropped_after_wakes = [] # what the program had dropped as each wake ended, wake 1 first
            @key_on_clocks = [] # ...and the S-DSP's clock at each
            @voice_volumes = Array.new(DSPWrites::VOICES) { [0, 0] } # each voice's volumes as last written
            @key_on_volumes = Array.new(DSPWrites::VOICES) { [] } # ...and as each of its key-ons found them
            # The 65816's master clocks at each place logged (#start), oldest first, by its name
            @arrivals = Hash.new { |arrived, place| arrived[place] = [] }
            @places = [] # the names of the places logged, in the order of Core#log_arrivals_at
          end

          # Where an interrupt's own work begins and where it is done, as addresses (HeadlessRun
          # reads them from the build): its first instruction, and the place after its last work,
          # before the registers are put back.
          Interrupt = Data.define(:start, :done)

          # A place where the runtime holds the sound unit's mailboxes for one command at a time
          # (Runtime::SoundProgram, "One command at a time"), as addresses: where the hold is set,
          # where the owed marks are sent once it is let go (the first instruction of emit_free),
          # and the place after the section's end.
          Hold = Data.define(:set, :free, :done)

          # One `now: true` request the cartridge made. +moment+ is when the 65816 reached the send,
          # at the request's own line, on the timeline's axis, by the 65816's own clock: the sound
          # unit's stamp of a write is the time it next looks at the port, which can be many lines
          # later. +flushed+ is whether it sent the ring of turns before it returned (nil for one
          # the run stopped inside), +turn+ the first word it wrote before it returned (nil for
          # none), +numbers+ the numbers of all it wrote, +at+ the place of the first among the
          # run's words, and +delay+ the 65816's master clocks from the arrival to the first write,
          # but for the interrupts that ran between and the wait for the sound unit to read the word
          # before.
          SentCall = Data.define(:moment, :flushed, :turn, :numbers, :at, :delay, :effects)

          # Where the send of a `now: true` request starts and returns (Runtime::SoundProgram's
          # rt_spc_send_now).
          Call = Data.define(:start, :done)

          # Starts the probe's logs; what they answer now is nothing (Core#take_sound_writes).
          # +blank_interrupt+ is the blank's Interrupt, and +row_send+, where a game sends requests
          # at screen rows, the place of the row send (rt_row_send, which the pass and the timed
          # interrupt both go through) as an Interrupt too: where it starts and where its word has
          # been sent. +holds+ are the Holds the build has. Their arrivals are logged
          # (Core#log_arrivals_at). +call+, where a game asks `now: true`, is that send's Call.
          # +rest_hold+ is the one of +holds+
          # around the send of the turns a blank left for after the pass's copies
          # (Runtime::SoundProgram, "A blank's turns, the first now"): the probe logs no more places
          # than it has for it.
          def start(probe, blank_interrupt:, row_send: nil, call: nil, holds: [], rest_hold: nil)
            probe.take_sound_writes
            probe.take_port_reads
            probe.take_timer_ticks
            probe.take_timer_looks
            places = { blank_start: blank_interrupt.start, blank_done: blank_interrupt.done }
            places.merge!(row_start: row_send.start, row_done: row_send.done) if row_send
            places.merge!(call: call.start, call_done: call.done) if call
            @rest = rest_hold && holds.index(rest_hold)
            holds.each_with_index do |hold, at|
              places.merge!([:hold_set, at] => hold.set, [:hold_free, at] => hold.free, [:hold_done, at] => hold.done)
            end
            @places = places.keys
            probe.log_arrivals_at(*places.values)
            probe.take_arrivals
          end

          # Keeps the program's count of what it dropped as each wake ended, from its writes, in
          # order (Core#log_ram_writes_at), to the two bytes of the count at +dropped_at+ and to the
          # low byte of its count of wakes ended at +wakes_done_at+.
          def keep_drop_counts(probe, dropped_at:, wakes_done_at:)
            @dropped_at = dropped_at
            @wakes_done_at = wakes_done_at
            probe.log_ram_writes_at(dropped_at, dropped_at + 1, wakes_done_at)
          end

          # What the program had dropped as wake +wake+ ended, counted from 1, and 0 before the
          # first. Raises where the wake's end has not been stamped.
          def dropped_after_wake(wake) = wake.zero? ? 0 : @dropped_after_wakes.fetch(wake - 1)

          # Reads what the probe stamped since it was last asked into this record.
          def take(probe)
            dropped_writes, writes = probe.take_sound_writes
            dropped_reads, reads = probe.take_port_reads
            dropped_ticks, ticks = probe.take_timer_ticks
            dropped_looks, looks = probe.take_timer_looks
            dropped_arrivals, arrivals = probe.take_arrivals
            if (dropped_writes + dropped_reads + dropped_ticks + dropped_looks + dropped_arrivals).positive?
              raise ArgumentError, "More than a million stamps of the sound unit came in one frame, so some are not listed."
            end

            arrivals.each { |arrival| @arrivals[@places.fetch(arrival.which)] << arrival.master_clocks }
            writes.each { |write| write_stamped(write) if write.to == :port }
            writes.each { |write| dsp_write_stamped(write) if write.to == :dsp }
            writes.each { |write| ram_write_stamped(write) if write.to == :ram }
            reads.each { |read| read_stamped(read) if read.port.zero? }
            ticks.each { |tick| @ticks << tick.dsp_clocks }
            looks.each { |look| @looks[look.tick_dsp_clocks] = look.value }
            self
          end

          # The values written to KON that key a voice on (not the zero that keys none), oldest
          # first, since the log began. KON keeps the last value written and is never cleared, so a
          # voice keyed again while its bit is set changes no register: only a count of the writes
          # shows that note.
          attr_reader :key_ons

          # Every write the sound unit made to the S-DSP, oldest first, for a run made to keep
          # them, else nil.
          attr_reader :dsp_writes

          # The turns blank +number+ sent for a sound of the game's own (Runtime::SoundProgram, "The
          # game's own sounds"), in the order sent.
          def own_sound_turns(number)
            counter = @marks[number - 1] or return []
            turns_of(number, counter).select do |word|
              word.command & ~Runtime::SoundProgram::TURN_MORE == Runtime::SoundProgram::OWN_SOUND
            end
          end

          # The volumes each key-on of voice +voice+ found its registers at, oldest first: [left,
          # right] as the writes before it left them, which are the volumes its note starts at.
          def key_on_volumes(voice) = @key_on_volumes.fetch(voice)

          # How many of #key_ons were written by the sound unit's clock +clocks+, a write's clock
          # and a tick's being one count (the S-DSP's).
          def key_ons_written_by(clocks) = @key_on_clocks.bsearch_index { |at| at > clocks } || @key_on_clocks.size

          # How many timer ticks the sound unit has found, which is how many wakes it has started.
          def ticks_seen = @ticks.size

          # How many blanks have written their counter, which is how many blank numbers there are.
          def blanks_seen = @marks.size

          # Each `now: true` request the cartridge made, in the order made (SentCall), nil for one
          # made before the first blank's write, which goes with its pass's end.
          def calls
            @arrivals[:call].map { |arrived| sent_call(arrived) }
          end

          # Whether wake +wake+'s tick was found before the program could see the call's first word,
          # and the look after it found mailbox 0 as the word before left it, already read: so the
          # program woke without the request.
          def woke_without_call?(wake, call)
            tick = @ticks[wake - 1] or return false
            return false unless call.at&.positive?

            before = @words[call.at - 1]
            @looks[tick] == before.number && !before.seen.nil? && before.seen < tick
          end

          # Whether wake +wake+'s tick was found while turns were coming, and the program took the
          # call's first word with them ahead of the wake: the look after the tick found a turn
          # still unread when the tick fell, and each turn from it to the call's was read after the
          # tick (Runtime::SoundProgram, #emit_turn_taken). The word must have been read within
          # +within+ master clocks of the tick: a program that held a wake back for turns longer
          # than the console takes to send them is not this.
          def took_call_before_waking?(wake, call, within)
            tick = @ticks[wake - 1] or return false
            seen = call.turn&.seen or return false
            return false unless seen >= tick && scaled(seen) - scaled(tick) <= within

            call.at.downto(0).each do |at|
              word = @words[at]
              break unless word.seen && word.seen >= tick
              return true if word.number == @looks[tick]
            end
            false
          end

          # The moment of wake +number+ (counted from 1), when its tick was found, or nil if not yet.
          def tick_moment(number)
            at = @ticks[number - 1] or return nil

            moment_of(at)
          end

          # Where the turns blank +number+ sent were seen, as a Span: from the first of them the sound unit read to the
          # last, on the timeline's axis. The blank's interrupt writes the counter first and then each turn the pass
          # before published (the asks, then the song and level where they moved), before the next blank's counter, so
          # the turns of blank +number+ are the words between its counter and the next. The counter carries no
          # request, so it is not in the span: what a request waits for is the turn that holds it, and a wake that
          # started after the counter but before the last turn was read could not have heard it, whatever the
          # interpreter's grid says. A turn the sound unit was not ready for goes with the next blank's. Nil where the
          # blank sent no turn, or the sound unit has not read the last yet.
          def words_span(number)
            counter = @marks[number - 1] or return nil
            turns = turns_of(number, counter)
            return nil if turns.empty? || turns.last.seen.nil?

            seen = turns.filter_map(&:seen)
            Span.new(first: moment_of(seen.min), last: moment_of(seen.max))
          end

          # Where the sound unit read the counter blank +number+ wrote, on the timeline's axis, or
          # nil where it has not read it yet.
          def mark_seen(number)
            index = @marks[number - 1] or return nil
            seen = @words[index].seen or return nil

            moment_of(seen)
          end

          # Whether blank +number+'s counter went in the write of a turn, so the sound unit can not
          # see the blank without what it asks. Asked by the tests that hold the runtime to that one
          # write.
          def counter_written_with_turn?(number)
            counter = @marks[number - 1] or return false

            @words[counter].turn?
          end

          # Whether blank +number+'s requests went to the sound unit by the blank's own paths: the
          # write of the turn that carried its counter was made inside that blank's interrupt, or
          # at the owed send of a hold the interrupt came inside (#owed_send_after?). False where
          # the counter went alone or the arrivals are not logged.
          def requests_sent_in_blank?(number)
            counter = @marks[number - 1] or return false
            word = @words[counter]
            run = word.turn? && run_around(:blank, word.written_master)
            return false unless run

            word.written_master < run.last || owed_send_after?(run, word.written_master)
          end

          # Whether wake +wake+ started without blank +number+'s requests because they were not in
          # the mailboxes when its tick was found: the program looks at mailbox 0 once after each
          # tick, and that look returned the byte from before the write that carried them
          # (Core#take_timer_looks). The hardware can not hand the sound unit a request before that
          # write. The tick, the look and the program's other reads are all the sound unit's own, so
          # no clock of one processor is held to the other's.
          def looked_before_requests?(wake, number)
            counter = @marks[number - 1] or return false
            return false unless counter.positive? && requests_sent_in_blank?(number)

            tick = @ticks[wake - 1] or return false

            @looks[tick] == @words[counter - 1].number
          end

          # Whether the look after wake +wake+'s tick found blank +number+'s counter, so the program
          # took that blank in before the wake and did its work first (Runtime::SoundProgram,
          # "turn_wake").
          def looked_and_took_blank?(wake, number)
            counter = @marks[number - 1] or return false
            tick = @ticks[wake - 1] or return false
            look = @looks[tick] or return false

            (look & 0xF0) == (@words[counter].number & 0xF0)
          end

          # Whether wake +wake+ took in blank +number+'s requests because its look found them there:
          # the same look, returning the byte of the write that carried them. The wake then heard
          # them even where its tick fell before that write, between the tick and the look.
          def looked_after_requests?(wake, number)
            requests_sent_in_blank?(number) && looked_and_took_blank?(wake, number)
          end

          # The wake then comes before that blank's work, in the program's order, whatever the
          # interpreter's grid says. False where the tick or the read is not stamped yet.
          def tick_before_counter_read?(wake, blank)
            tick = tick_moment(wake)
            seen = mark_seen(blank)
            !tick.nil? && !seen.nil? && tick < seen
          end

          # Whether the program ran wake +wake+ before it did blank +blank+'s work: the wake's tick
          # came before it read the blank's counter, and the look after the tick did not find the
          # counter there. Nil where the tick or the read is not stamped.
          def ran_before_blank?(wake, blank)
            return if tick_moment(wake).nil? || mark_seen(blank).nil?

            tick_before_counter_read?(wake, blank) && !looked_and_took_blank?(wake, blank)
          end

          # Where the sound unit read the word of a request sent at a row, on the timeline's axis: the first word of such
          # a request written at or after +moment+, the row's own, which the timed interrupt sends at the line. Nil where
          # none was written then or the sound unit has not read it yet.
          def row_word_seen(moment)
            word = row_word_written(moment) or return nil
            seen = word.seen or return nil

            moment_of(seen)
          end

          # Whether blank +number+ sent its first turn alone, with more behind it (TURN_MORE), so
          # the rest went after it (#words_sent_within_blank_work?). Asked by the tests that show
          # the runtime takes this path.
          def words_split?(number)
            counter = @marks[number - 1] or return false
            first = turns_of(number, counter).first or return false

            first.command.anybits?(Runtime::SoundProgram::TURN_MORE)
          end

          # Whether the 65816 sent every turn blank +number+ sent by the runtime's own paths: the
          # write of the last turn came inside the interrupt that wrote the blank's counter, at
          # the owed send of a hold the interrupt came inside (#owed_send_after?), or, where the
          # blank's first turn said more followed (or it is blank 1, which sends none of its own),
          # in the send of the rest before the next blank (#rest_send_after?): the sound unit holds
          # its wake for those. A turn sent any other way was sent by something the interpreter's
          # stamp at the blank does not describe, so no tick can excuse the wake that missed it.
          #
          # It is the write that is held to the interrupt and not the sound unit's read: a sound
          # unit that is in a wake when the blank writes reads the word when the wake ends, after
          # the interrupt is done (fullsnes, "SNES APU Main CPU Communication Port": the 65816 only
          # writes the ports, and the sound unit reads them when its program next looks), and that
          # is the state the one wake of latitude is for. It is an order of moments in the 65816's
          # own clock, never a count of clocks. False where there is no turn or the interrupt's
          # arrivals were not logged.
          def words_sent_within_blank_work?(number)
            run, last = blank_run_and_last_turn(number)
            return false unless run

            last.written_master < run.last || owed_send_after?(run, last.written_master) ||
              rest_send_after?(number, run, last.written_master)
          end

          # Whether blank +number+ left its turns to the owed send of a hold: the last one was
          # written after the blank's interrupt was done, and at the owed send (#owed_send_after?).
          # Asked by the tests that show the runtime takes this path.
          def words_sent_by_owed_mark?(number)
            run, last = blank_run_and_last_turn(number)
            return false unless run

            last.written_master >= run.last && owed_send_after?(run, last.written_master)
          end

          # Whether the 65816 wrote the word of a request sent at a row (#row_word_seen) inside the
          # runtime's row send: after it was entered and before it had sent the word. Both the pass
          # (a row already gone) and the timed interrupt send through it, so a word written by
          # anything else, or by a send that was entered earlier and had finished, is not one.
          # False where there is no such word or the row send's arrivals were not logged.
          def row_word_sent_within_work?(moment)
            word = row_word_written(moment) or return false
            run = run_around(:row, word.written_master) or return false

            word.written_master < run.last
          end

          private

          # The words blank +number+ sent, +counter+ the index of the word that moved the counter:
          # that word where it was a turn too, and those after it up to the next blank's, but for a
          # row's (#written_in_row_send?). A row's word can come before the counter of a blank that
          # found the mailboxes held by it, so it is no blank's.
          def turns_of(number, counter)
            upto = @marks[number] ? @marks[number] - 1 : @words.size - 1
            @words[(@words[counter].turn? ? counter : counter + 1)..upto].reject do |word|
              written_in_row_send?(word) || written_by_call?(word)
            end
          end

          def sent_call(arrived)
            first = @marks.first && @words[@marks.first]
            return unless first && arrived > first.written_master

            done = first_arrival(:call_done, arrived)
            written = done ? words_of_call(arrived, done) : []
            turn = written.first
            index = turn && @words.rindex(turn)
            SentCall.new(moment: arrived - @mark_offset, flushed: done && flushed_ring?(arrived, done),
                         turn: turn, numbers: written.map(&:number), at: index,
                         delay: turn && call_delay(arrived, turn, index),
                         effects: written.select { |word| effect_word?(word) }.flat_map { |word| effects_of(word) })
          end

          # Whether the send of the turns (rt_spc_rest, the +rest_hold+ around it) ran between
          # +arrived+ and +done+.
          def flushed_ring?(arrived, done) = (first_arrival([:hold_done, @rest], arrived) || (done + 1)) <= done

          # Whether +word+ is one that asks for effects.
          def effect_word?(word) = (word.command & 0xF0 & ~Runtime::SoundProgram::TURN_MORE) == Runtime::SoundProgram::EFFECT_BITS

          # The effects an effect word asks for, by their places in rank order: sixteen to a word,
          # the word's number in the low four bits of its command (Runtime::SoundProgram::EFFECT_BITS).
          def effects_of(word)
            first = (word.command & 0x0F) * 16
            (0...16).filter_map { |bit| first + bit if word.bits[bit] == 1 }
          end

          # The turns written while the send that ran from +arrived+ to +done+ was going, but a
          # row's word. The words are in the order written.
          def words_of_call(arrived, done)
            from = @words.bsearch_index { |word| word.written_master >= arrived } or return []

            @words.drop(from).take_while { |word| word.written_master <= done }.select { |word| word.turn? && !written_in_row_send?(word) }
          end

          # The master clocks from the send's arrival to the write of +turn+, the index +index+ into
          # @words, less the blank's and the row interrupt's runs between them and less the wait for
          # the sound unit to read the word before (the mailboxes take the next only once it has:
          # fullsnes, "SNES APU Main CPU Communication Port").
          def call_delay(arrived, turn, index)
            busy = %i[blank row].sum { |kind| run_clocks_between(kind, arrived, turn.written_master) }
            read = index.positive? && @words[index - 1].seen
            waited = read ? [scaled(read) - arrived, 0].max : 0
            # bsnes answers a port read with what the sound unit has written, which can be a little
            # ahead of the 65816, so the wait is never more than the time there was to wait in.
            [turn.written_master - arrived - busy - waited, 0].max
          end

          # The first arrival at +place+ at or after master clock +from+, or nil.
          def first_arrival(place, from) = @arrivals[place].bsearch { |at| at >= from }

          # The master clocks of the runs of the interrupt +kind+ that fall between +from+ and +to+.
          def run_clocks_between(kind, from, to)
            starts = @arrivals[DerivedNames.sub_label(kind, :start)]
            # The run going on at +from+ started before it, so the sum takes one start back.
            first = [(starts.bsearch_index { |at| at >= from } || starts.size) - 1, 0].max
            starts.drop(first).take_while { |start| start < to }.sum do |start|
              done = first_arrival(DerivedNames.sub_label(kind, :done), start) || to
              [[done, to].min - [start, from].max, 0].max
            end
          end

          # Whether +word+ was sent by a request at its call and not by a blank's interrupt, which a
          # blank that lands as the call publishes does send.
          def written_by_call?(word)
            run = run_around(:blank, word.written_master)
            return false if run && word.written_master < run.last

            arrived = @arrivals[:call].reverse_each.find { |at| at <= word.written_master } or return false
            done = first_arrival(:call_done, arrived)
            !done.nil? && word.written_master <= done
          end

          # The first word of a request sent at a row written at or after +moment+
          # (see #row_word_seen).
          def row_word_written(moment)
            @words.find do |held|
              held.row_request? && !held.mark? && moment_of(held.written) >= moment
            end
          end

          # The run of the interrupt that wrote blank +number+'s counter and the last turn the
          # blank sent (not a row's word), as [run, word], or nil where there is none.
          def blank_run_and_last_turn(number)
            counter = @marks[number - 1] or return nil
            last = turns_of(number, counter).last or return nil
            run = run_around(:blank, @words[counter].written_master) or return nil

            [run, last]
          end

          # Whether +word+ was written inside the row send, so it is a row's request and not one of
          # the blank's turns (both sit between two blanks' counters, and only the moment tells
          # them apart).
          def written_in_row_send?(word)
            run = run_around(:row, word.written_master)
            !run.nil? && word.written_master < run.last
          end

          # The run that was going on at master clock +moment+, as [arrived, done], of the blank's
          # interrupt (+kind+ :blank), the row send (:row) or the send of the rest (:rest): the last
          # arrival at its start at or before the moment, and the first arrival at its done after
          # that. Nil where none.
          def run_around(kind, moment)
            ends = -> { [DerivedNames.sub_label(kind, :start), DerivedNames.sub_label(kind, :done)] }
            start, finish = kind == :rest ? [[:hold_set, @rest], [:hold_done, @rest]] : ends.call
            arrived = @arrivals[start].reverse_each.find { |at| at <= moment } or return nil
            done = @arrivals[finish].find { |at| at >= arrived } or return nil

            [arrived, done]
          end

          # Whether a write at master clock +written+, after the blank interrupt's +run+, is the
          # owed send of a hold the interrupt came inside. The runtime holds the mailboxes while a
          # command of the game's goes out (or a row's request, or the timed interrupt), a blank
          # that finds them held leaves its mark owed, and the end of the section sends it at once
          # (Runtime::SoundProgram#emit_free). So all three hold:
          #
          # * the interrupt arrived inside the hold: after its set, and before the first arrival
          #   at its free;
          # * the write comes inside that free's section, from its first arrival to the section's
          #   end, so not later, and not from some other path;
          # * no other blank arrived between the interrupt and the write.
          #
          # How long the command took is no part of it: a command too long is a question of what
          # the lowering costs, and its end sends the owed mark whenever it comes.
          def owed_send_after?(run, written)
            return false if @arrivals[:blank_start].any? { |at| at > run.first && at <= written }

            @places.grep(Array).select { |kind, _| kind == :hold_set }.any? do |_, at|
              set = @arrivals[[:hold_set, at]].reverse_each.find { |moment| moment < run.first } or next false
              free = @arrivals[[:hold_free, at]].find { |moment| moment >= set } or next false
              done = @arrivals[[:hold_done, at]].find { |moment| moment >= free } or next false

              free >= run.last && written >= free && written < done
            end
          end

          # Whether a write at master clock +written+, after blank +number+'s interrupt +run+, is in
          # the send of the turns that blank left (#words_split?): inside a run of that send, with
          # no other blank arriving between the interrupt and the write.
          def rest_send_after?(number, run, written)
            return false unless number == 1 || words_split?(number) # blank 1 leaves all its turns
            return false if @arrivals[:blank_start].any? { |at| at > run.first && at <= written }

            rest = run_around(:rest, written)
            !rest.nil? && written < rest.last
          end

          def dsp_write_stamped(write)
            @dsp_writes << DSPWrite.new(register: write.address, value: write.value, clocks: write.dsp_clocks) if @dsp_writes
            return volume_stamped(write) unless write.address == DSPWrites::KEY_ON
            return unless write.value.positive?

            @key_ons << write.value
            @key_on_clocks << write.dsp_clocks
            DSPWrites::VOICES.times { |voice| @key_on_volumes[voice] << @voice_volumes[voice].dup if write.value[voice] == 1 }
          end

          # Keeps a write to a voice's volume registers, the first two of its sixteen.
          def volume_stamped(write)
            voice, register = write.address.divmod(DSPWrites::VOICE_REGISTERS)
            side = [DSPWrites::VOLUME_LEFT, DSPWrites::VOLUME_RIGHT].index(register)
            @voice_volumes[voice][side] = write.value if side && voice < DSPWrites::VOICES
          end

          # A write of the next wake's number to the low byte of the count of wakes ended is that
          # wake's end: what the two bytes of the drop count last held is its count. Any other value
          # there is the sound unit's boot clearing its memory.
          def ram_write_stamped(write)
            return @watched_ram[write.address] = write.value unless write.address == @wakes_done_at
            return unless write.value == ((@dropped_after_wakes.size + 1) & 0xFF)

            @dropped_after_wakes << (@watched_ram.fetch(@dropped_at, 0) | (@watched_ram.fetch(@dropped_at + 1, 0) << 8))
          end

          # Gathers the four writes of a word. The number in port 0 ends it, and a word of other writes than the
          # game's driver's is not one (the sound unit's own boot program is sent bytes in two).
          def write_stamped(write)
            @held << write
            return unless write.address.zero?

            held = @held
            @held = []
            # A blank is a write of port 0 alone; a song at a row (Runtime::SoundRows) is the same as the others
            # without the write of port 3.
            addresses = held.map(&:address)
            blank = addresses == [0]
            return unless blank || addresses == [2, 3, 1, 0] || (addresses == [2, 1, 0] && held[1].value == Runtime::SoundProgram::ROW_SONG)

            command = blank ? Runtime::SoundProgram::FRAME_MARK : held[-2].value
            word = Word.new(command: command, number: write.value, written: write.dsp_clocks,
                            seen: nil, mark: blank || counter_moved?(command, write.value), turn: !blank, written_master: write.master_clocks,
                            bits: held.size == 4 ? held[0].value | (held[1].value << 8) : 0)
            @counter = write.value & 0xF0
            mark_stamped(write) if word.mark?
            @words << word
            @unseen << @words.size - 1
          end

          # Whether the number +value+ carries a counter the last word did not: a turn that carries
          # a blank. A command of nought is the sound unit's built-in program told to run the one
          # just sent (fullsnes, "SNES APU Main CPU Communication Port"): its number is where the
          # counter starts, and no blank.
          def counter_moved?(command, value) = @counts_blanks && !command.zero? && !@counter.nil? && (value & 0xF0) != @counter

          # Notes mark number +@marks.size+ was written at +write+, for where the blanks fall.
          def mark_stamped(write)
            @marks << @words.size
            late = scaled(write.dsp_clocks) - (@marks.size * @console.cycles_a_frame)
            @mark_offset = late if @mark_offset.nil? || (@marks.size <= MARKS_PLACING_BLANKS && late < @mark_offset)
          end

          # The sound unit read number +read.value+ from port 0: the oldest word waiting with that number was seen
          # now, and any older ones the sound unit never read alone were seen by the read of this one.
          def read_stamped(read)
            found = @unseen.index { |at| @words[at].number == read.value } or return

            @unseen.shift(found + 1).each { |at| @words[at] = @words[at].with(seen: read.dsp_clocks) }
          end

          # The sound unit's clock +clocks+ as master clocks.
          def scaled(clocks) = Rational(clocks) * @console.cycles_a_second / (CLOCKS_A_SAMPLE * @console.sound_unit_hz)

          # The timeline's moment of the sound unit's clock +clocks+.
          def moment_of(clocks) = scaled(clocks) - @mark_offset
        end
      end
    end
  end
end
