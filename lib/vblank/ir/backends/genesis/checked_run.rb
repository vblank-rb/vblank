# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class Genesis
        # A Genesis cartridge played in the emulator (HeadlessRun), and then the same buttons, pass
        # for pass, played on the interpreter — stopping at the first pass the two disagree on,
        # about any variable, any list or pool, or any pixel (CartridgeCheck says how).
        #
        # It takes the interpreter's calls, so a test written against Reference.new can be handed
        # one of these instead and play its game on a Genesis with nothing else changed. The
        # interpreter plays the program on the screen of the console it was built for, and the two
        # pictures are compared over the Genesis's, 320×224, each colour as the three bits of each
        # channel the console keeps (Console::Description#color_bits).
        class CheckedRun < HeadlessRun
          include CartridgeCheck
          include UnendedPassCheck
          include SharedPlaces::Compared

          private

          # The sound log and the chips themselves, past the moments: every entry of the log, and
          # the first time the game was found waiting with a chip's register holding something other
          # than what the interpreter's log says it must, as far as the entries the cartridge had
          # logged then (ChipWrites.after). The log agreeing is not enough: a write dropped on the
          # way or sent to the wrong register would leave the log right and the sound wrong.
          def further_difference(program, before)
            timeline = IR::SoundTimeline.of(program)
            @shape_step = program.described_console.sound_shape_step(timeline.wakes_a_second)
            difference = self.class.sounds_difference(@interpreter_sounds, audio_played)
            difference ||= unended_pass_difference
            difference ||= chip_difference
            difference ||= wake_moments_difference
            difference ||= z80_recording_row_difference || z80_recording_end_difference || z80_glide_difference
            difference || (self.class.save_difference(before, @save) if SaveLayout.named_by?(program))
          end

          # The recording sounding, as the cartridge's moments keep it.
          def sounding_levels(run) = run.active_samples

          # The moments are compared with the Z80's recording sounding as the chip's clock has it,
          # but for the one pass the interpreter's mixer ends a recording on.
          def moments_difference(interpreted)
            honest = @moments
            @moments = moments_with_mixer_end_allowed(interpreted)
            super
          ensure
            @moments = honest
          end

          # The one allowed difference between the Z80's recording and the interpreter's: the
          # interpreter's mixer moves a recording on a pass at a time, from the start of the pass
          # the note begins in, and frees its place in the pass the recording runs out in. The Z80
          # begins it at the wake and plays it by the chip's clock, so its last byte can fall in the
          # pass after the mixer's (and in the rare run, where the mark that it is played out is
          # made just after a blank, the pass after that). At such a moment the Z80's is read as the
          # mixer has it: the mixer has freed the place, the Z80 has the recording sounding, the
          # mixer sounded it the moment before (or it began in this pass), and the Z80's recording
          # has run out by the chip's clock before the pass after ends and does end
          # (HeadlessRun#recording_runs_out_within_next_pass?). A Z80 that ends a pass sooner reads
          # as [] where the mixer sounds. One that ends a pass later fails the held end
          # (HeadlessRun#z80_recording_end_difference), and one that never ends reads as sounding
          # past the allowed moments. The direction is the one measured, over recordings of a few
          # hundred samples to a few thousand at 25 to 100 wakes a second: the mixer's end is never
          # later than the Z80's, since the mixer starts the recording at the start of its pass and
          # the Z80 at the wake.
          def moments_with_mixer_end_allowed(interpreted)
            return @moments unless z80_recording?

            want = interpreted.to_h { |moment| [moment.frame, moment] }
            sounded_before = false
            @moments.map do |moment|
              mixer = want[moment.frame]
              allowed = mixer&.sounding&.empty? && !moment.sounding.empty? && recording_runs_out_within_next_pass?(moment.frame) &&
                        (sounded_before || recording_begins_at?(moment.frame))
              sounded_before = allowed || !mixer&.sounding.to_a.empty?
              allowed ? moment.with(sounding: mixer.sounding) : moment
            end
          end

          # The interpreter hears the game's own play and stop of a recording at the wake the Z80
          # takes the request at, where the Z80 plays them
          # (Reference#recording_calls_heard_at_wake).
          def prepare_interpreter(interpreter)
            super
            interpreter.recording_calls_heard_at_wake if z80_plays_samples?
            calls = call_moments
            interpreter.move_sound_calls(calls) unless calls.empty?
            interpreter
          end

          # The moment each request with `now: true` was made at, in the order made and in
          # the interpreter's frames: the start of the line the call last read, up to which it
          # played the wakes due. Nil for one made before the wakes' clock started, which the
          # interpreter makes at the blank that starts its pass.
          def call_moments
            clock = sound_clock or return []
            first = clock.blank_cycles.first
            line = Console::GENESIS.cycles_a_line
            lines_a_frame = Console::GENESIS.cycles_a_frame / line
            calls(clock).map do |call|
              next if first.nil? || call.heard < first

              1 + Rational((call.heard / line) - (first / line), lines_a_frame)
            end
          end

          # A call the cartridge made: the clock it was entered at, the clock of the look its
          # moment is taken from, and the clock it returned at, nil for one the run stopped in.
          Call = Data.define(:entered, :heard, :returned)

          def calls(clock)
            found = []
            clock.arrivals.each do |arrival|
              case arrival.kind
              when :calling then found << Call.new(arrival.cycle, arrival.cycle, nil)
              when :call_read then found[-1] = found.last.with(heard: arrival.cycle)
              when :call_returns then found[-1] = found.last.with(returned: arrival.cycle)
              end
            end
            found
          end

          # Each entry the interpreter's wakes made, held to the wake it came from
          # (RunComparison#wake_moments_difference), with the cartridge's clock put on the
          # interpreter's by the blank its wakes' clock started at (SoundClock#counted_arrivals).
          #
          # Every wake the interpreter played is held to the order the cartridge's routines were
          # reached in (WakeOrder), whether it made an entry or not: entered by the first tick of
          # the line interrupt or the blank after its moment, or, where that one left it to the
          # wait, by the wait. Every entry of it is made before it returns, between its arrival and
          # the arrival at its return, and none before its moment. The interpreter's wake number is
          # the cartridge's n-th arrival at the wake.
          def wake_moments_difference
            clock = sound_clock
            blanks = clock&.blank_cycles
            return if blanks.nil? || blanks.size < 2 || @interpreter_frame.nil?

            # The console's clock and the interpreter's are the same count, so the blank the wakes'
            # clock started at is the interpreter's blank 1 and nothing is fitted.
            on_axis = ->(cycles) { @interpreter_frame + cycles - blanks.first }
            order = WakeOrder.new(clock.counted_arrivals, frame: @interpreter_frame, cycles_a_line: Console::GENESIS.cycles_a_line)
            numbers = @interpreter_timed_sounds.select(&:wake).to_h { |timed| [timed.moment, timed.wake.number] }
            ran_to = on_axis.(blanks.last) - @interpreter_frame
            # Every wake the interpreter played, with an entry in the log or none: a wake that
            # logged nothing is still entered and returned, in its place.
            timeline = @interpreter_timeline
            moments = (1..timeline.wakes_before(ran_to)).to_h do |number|
              [number, order.on_console_clock(wake_moment(timeline, number), interpreter_frame: @interpreter_frame)]
            end
            out_of_order = if z80_plays?
                             # The 68000 plays no wake here: the order is the Z80's alone, and the
                             # writes are its writes.
                             z80_order_difference(on_console_start: blanks.first, timeline: timeline)
                           else
                             order.wake_order_difference(moments) || order.key_write_difference(clock.sound_writes) ||
                               z80_order_difference(on_console_start: blanks.first, timeline: timeline)
                           end
            return out_of_order if out_of_order

            made = sound_entries_made.map do |entry, cycles|
              RunComparison::MadeEntry.new(entry: entry, moment: [on_axis.(cycles), 0].max)
            end
            latest = lambda do |moment|
              ends = numbers[moment] && (z80_plays? ? z80_wake_end_cycle(numbers[moment]) : order.wake_end_cycle(numbers[moment]))
              ends ? on_axis.(ends) - moment : 0
            end
            self.class.wake_moments_difference(@interpreter_timed_sounds, made, latest: latest, ran_to: ran_to,
                                                                                calls: call_spans(on_axis))
          end

          # Each call's moment on the interpreter's axis, as #call_moments puts it, to how long
          # after it the cartridge's call was entered and returned. Calls with one moment are one
          # span, and one the run stopped in has no end.
          def call_spans(on_axis)
            call_moments.zip(calls(sound_clock)).each_with_object({}) do |(moment, call), spans|
              next unless moment

              key = (moment * Console::GENESIS.cycles_a_frame).to_r
              from = on_axis.(call.entered) - key
              to = call.returned ? on_axis.(call.returned) - key : Float::INFINITY
              spans[key] = spans.key?(key) ? ([spans[key].begin, from].min..[spans[key].end, to].max) : (from..to)
            end
          end

          # The console's clock as the Z80 returned from wake +number+, or nil where it had not.
          def z80_wake_end_cycle(number)
            z80_log.arrivals.select { |arrival| arrival.kind == :wake_returns }[number - 1]&.cycle
          end

          # Where the Z80 entered each wake of a game built with the Z80 clock driver, held to the
          # interpreter's moments and to the overflows the emulator logged (Z80WakeOrder.for_log).
          # +on_console_start+ is the console's clock at the interpreter's blank 1, which puts the
          # interpreter's moments on the console's clock. A game that changes its sound driver's
          # clock is held to the moment of each wake the interpreter recorded.
          def z80_order_difference(on_console_start:, timeline:)
            log = z80_log or return

            on_clock = ->(moment) { on_console_start + moment - @interpreter_frame }
            known = @interpreter_wake_moments.empty? ? log.overflows.size : [log.overflows.size, @interpreter_wake_moments.size].min
            wakes = (1..known).map do |number|
              on_clock.(wake_moment(timeline, number))
            end
            blank_cycles = sound_clock.blank_cycles
            blanks = blank_cycles.each_with_index.map do |arrival, at|
              Z80WakeOrder::Blank.new(moment: on_clock.(timeline.blank(at + 1)), arrival: arrival)
            end
            batches = log.batches.map do |batch|
              Z80WakeOrder::Batch.new(tag: batch.tag, moment: on_clock.(timeline.blank(batch.tag)), put_in: batch.put_in)
            end
            order = Z80WakeOrder.for_log(log, wake_moments: wakes, blanks: blanks, batches: batches)
            order.difference || (z80_plays? && order.key_write_difference(sound_clock.sound_writes, starts: log.arrivals.first&.cycle.to_i)) ||
              (z80_plays? && order.key_write_lateness_difference(sound_clock.sound_writes, starts: log.arrivals.first&.cycle.to_i)) ||
              z80_start_difference(log, blank_cycles.first, wakes.first) ||
              z80_entries_difference(log, most_wakes_past_last_pass: wakes_after_last_pass(wakes, blanks))
          end

          # How many wakes the Z80 can have entered after the blank that ends the interpreter's last
          # pass: those whose moment (on the console's clock) is from that blank to the end of the
          # frame after the last blank the run counted, where the run stops. At least one: a wake
          # entered after the pass ended.
          def wakes_after_last_pass(wakes, blanks)
            return 1 if blanks.size < 3

            from = blanks.fetch(-2).moment
            to = blanks.last.moment + (blanks.last.moment - from)
            [wakes.count { |moment| moment >= from && moment < to }, 1].max
          end

          # A sentence where +wakes+ (the number of the wake each entry past the interpreter's last
          # pass was made in) name more than +most+ wakes, or nil.
          def self.entries_past_last_pass_difference(wakes, most: 1)
            return if wakes.uniq.size <= most

            "the Z80 made entries of #{wakes.uniq.size} wakes past the interpreter's last pass, where only #{most} could have begun"
          end

          # The entries the Z80 made in its sound log held to the 68000's log: each is one the
          # 68000's made too, in the same order (the Z80 logs the entries its batches ask for, which
          # the 68000 still logs as it plays them).
          def z80_entries_difference(log, most_wakes_past_last_pass: 1)
            made = audio_played
            at = 0
            # A loosening, for one state: the Z80 entered a wake after the interpreter's last pass
            # ended (the run stops where pass N + 1 begins and the interpreter played N), so that
            # wake's entries are past what the interpreter has. The run stops in the frame after the
            # last blank it counted, so more than one wake can begin in that time when wakes are
            # closer than that (#wakes_after_last_pass); entries of more wakes than the plan has
            # moments in it are a fault.
            extra = self.class.entries_past_last_pass_difference(wakes_of_last_entries(log, log.entries.size - made.size),
                                                                 most: most_wakes_past_last_pass)
            return extra if extra

            log.entries.first(made.size).each_with_index do |entry, number|
              at += 1 until at >= made.size || made[at] == entry
              if at >= made.size
                return "entry #{number + 1} of the Z80's sound log (#{entry.inspect}) is not in the 68000's log after the entry before it"
              end

              at += 1
            end
            nil
          end

          # The number of the Z80 wake each of the last +count+ entries was made in (a different
          # number for each stretch outside a wake, such as a batch's).
          def wakes_of_last_entries(log, count)
            return [] unless count.positive?

            wake = 0
            outside = 0
            owners = []
            inside = false
            log.arrivals.each do |arrival|
              case arrival.kind
              when :wake then (wake += 1) && (inside = true)
              when :wake_returns then inside = false
              when :log_entry then owners << (inside ? wake : (outside -= 1))
              end
            end
            owners.last(count)
          end

          # The start of the timer held to the 68000's go-ahead and the interpreter's first wake
          # (Z80Start).
          def z80_start_difference(log, blank_arrival, first_moment)
            line_seen = sound_clock.counted_arrivals.find { |arrival| arrival.kind == :clock_line_seen }&.cycle
            write_end = log.timer_loaded_at
            return unless line_seen && write_end && first_moment && log.start

            Z80Start.new(Z80Start::Facts.new(line_seen: line_seen, write_end: write_end, blank_arrival: blank_arrival,
                                             first_moment: first_moment, counter_byte: log.start.counter_byte,
                                             loop_ticks: log.start.loop_ticks, first_ticks: log.start.first_ticks,
                                             waited: log.start.waited, first_remainder: log.start.first_remainder)).difference
          end

          # The interpreter's moment of wake +number+: the one it recorded where the game changes
          # its sound driver's clock, else the timeline's.
          def wake_moment(timeline, number)
            @interpreter_wake_moments.empty? ? timeline.timer_wake(number) : @interpreter_wake_moments.fetch(number - 1)
          end

          # A sentence for each voice still falling (ChipWrites.falling_after) whose loudness
          # register is not what its fall says by now. The Z80 counts a fall in the song ticks it
          # has walked (+song_ticks+) since the tick that struck it, so it is held to the ticks
          # the Score wrote, which the logged fall carries (Audio::NoteFall#ticks). +psg+ are the
          # PSG's registers. Nothing is held for a game the 68000 plays, whose drops are not
          # counted in ticks.
          def falling_difference(entries, voicing, psg, song_ticks)
            return [] unless song_ticks

            struck_in = z80_song_ticks_at_entries
            ChipWrites.falling_after(entries, voicing).filter_map do |voice, falling|
              since = song_ticks - struck_in.fetch(falling.entry)
              expected = falling.fall.attenuation_at_tick(falling.start, since)
              got = psg.fetch(ChipWrites.psg_volume_register(voice))
              next if got == expected

              format("falling voice %<voice>d holds attenuation %<got>d, %<since>d ticks after its note the fall says %<expected>d",
                     voice: voice, got: got, since: since, expected: expected)
            end
          end

          # A sentence for each voice still fading or swelling (ChipWrites.fading_after) whose
          # loudness register is not what the interpreter's count says by now
          # (FadingVoice#volume_after), counted in the song ticks the
          # Z80 had walked since the tick that struck it (as #falling_difference counts a fall).
          def fading_difference(entries, voicing, psg, song_ticks, wakes)
            return [] unless song_ticks

            struck_in = z80_song_ticks_at_entries
            woken_in = z80_wakes_started_at_entries
            ChipWrites.fading_after(entries, voicing).filter_map do |voice, fading|
              next if (fading.per_wake || fading.own) && wakes.nil?

              # A swell the music volume holds is counted a wake at a time, the strike's wake
              # included (on a clock that does not wake once a frame, once for each frame due on
              # those wakes); a fade of the game's own sound a wake at a time too, from the wake
              # after the one that took its request (the entry is made before that wake's song
              # step, so the wake it counts from is the next one); the other fades a song tick.
              since = if fading.own then wakes - woken_in.fetch(fading.entry) - 1
                      elsif fading.per_wake then wakes - woken_in.fetch(fading.entry)
                      else song_ticks - struck_in.fetch(fading.entry)
                      end
              volume = if fading.per_wake && @shape_step
                         fading.volume_after(frames_due_on_wakes(woken_in.fetch(fading.entry), wakes))
                       elsif fading.per_wake then fading.volume_after_wakes(since)
                       else fading.volume_after(since)
                       end
              expected = ChipWrites::ATTENUATION.fetch(volume)
              got = psg.fetch(ChipWrites.psg_volume_register(voice))
              next if got == expected

              format("fading voice %<voice>d holds attenuation %<got>d, %<since>d %<unit>s after its note the fade says %<expected>d",
                     voice: voice, got: got, since: since, expected: expected, unit: fading.per_wake || fading.own ? "wakes" : "ticks")
            end
          end

          # A sentence for each voice whose last note slides (ChipWrites.sliding_after,
          # .sliding_fm_after) whose registers are not what the shared model says by now, counted in
          # the wakes made since the wake that struck it, by the Z80 or by the 68000's timer, or, on
          # a clock that does not wake once a frame, in the frames due on those wakes
          # (Audio::ShapeClock). The interpreter logs a slide only as the voice entry's slide, never
          # a pitch a frame, so the pitch is held to Audio::PitchSlide itself.
          def sliding_difference(entries, voicing, psg, fm, wakes, struck_in)
            return [] unless wakes

            psg_sliding_difference(entries, voicing, psg, wakes, struck_in) + fm_sliding_difference(entries, fm, wakes, struck_in)
          end

          # How far a slide counted from wake +woken+ has got by wake +wakes+: the frames after that
          # wake's own whose words have been read, and what they were counted in. Before the first
          # has (-1: a note struck between wakes, or on a wake with no frame due) the voice holds
          # what it was struck with.
          def slide_frames_since(woken, wakes)
            return [frames_due_on_wakes(woken, wakes) - 1, "frames"] if @shape_step

            [wakes - woken, "wakes"]
          end

          # A voice the slide switched off must hold silence.
          def psg_sliding_difference(entries, voicing, psg, wakes, struck_in)
            ChipWrites.sliding_after(entries, voicing).filter_map do |voice, sliding|
              since, unit = slide_frames_since(struck_in.fetch(sliding.entry), wakes)
              expected = sliding.tone_after(since)
              tone = psg.fetch(ChipWrites.psg_tone_register(voice))
              loudness = psg.fetch(ChipWrites.psg_volume_register(voice))
              if expected == :silent
                next if loudness == ChipWrites::SILENT

                next format("sliding voice %<voice>d holds attenuation %<got>d, %<since>d %<unit>s after its note the slide has switched it off", voice: voice, got: loudness, since: since, unit: unit)
              end
              next format("sliding voice %<voice>d holds tone %<got>d, %<since>d %<unit>s after its note the slide says %<expected>d", voice: voice, got: tone, since: since, unit: unit, expected: expected) if tone != expected
              next if sliding.volume.nil? || loudness == sliding.volume

              format("sliding voice %<voice>d holds attenuation %<got>d, its note was struck at %<expected>d", voice: voice, got: loudness, expected: sliding.volume)
            end
          end

          # What the FM chip's key register holds where a sliding voice ran off the top after the
          # log's last key write: the player keys the voice off itself (ChipWrites.slide_stop),
          # which the log does not hold. Nil where the log's own write is the last one. A slide
          # steps after the wake's notes, so one that ran off on the wake of a key write comes
          # after it. Where two ran off, the key-off last written is the one of the later frame,
          # then of the higher channel, the order the player steps the voices in.
          def key_after_slides(entries, voicing, wakes, struck_in)
            return unless wakes

            ran_off = ChipWrites.sliding_fm_after(entries).filter_map do |sliding|
              frames = sliding.frames_to_run_off or next
              woken = struck_in.fetch(sliding.entry)
              at = (woken..wakes).find { |wake| slide_frames_since(woken, wake).first >= frames }
              [frame_of_slide_step(woken, frames), at, sliding.channel] if at
            end
            _, at, channel = ran_off.max
            return unless at

            last = ChipWrites.last_key_write(entries, voicing)
            return if last && struck_in.fetch(last) > at

            ChipWrites.key_code(ChipWrites.fm_voice(channel))
          end

          # Which frame of the player steps the slide counted from wake +woken+ for the
          # +steps+th time, counted on from the clock's first.
          def frame_of_slide_step(woken, steps)
            return woken + steps unless @shape_step

            Audio::ShapeClock.frames_by_wake(woken - 1, @shape_step) + 1 + steps
          end

          def fm_sliding_difference(entries, fm, wakes, struck_in)
            ChipWrites.sliding_fm_after(entries).flat_map do |sliding|
              since, unit = slide_frames_since(struck_in.fetch(sliding.entry), wakes)
              sliding.writes_after(since + 1).filter_map do |_, register, value|
                got = fm.getbyte(register)
                next if got == value

                format("sliding FM channel %<channel>d holds $%<got>02X in $%<register>02X, %<since>d %<unit>s after its note the slide says $%<value>02X",
                       channel: sliding.channel, got: got, register: register, since: since, unit: unit, value: value)
              end
            end
          end

          # How many frames of the shapes came due on wake +first+ and the wakes to +last+, counted
          # from one, on a clock that does not wake once a frame (Audio::ShapeClock).
          def frames_due_on_wakes(first, last)
            Audio::ShapeClock.frames_by_wake(last, @shape_step) - Audio::ShapeClock.frames_by_wake(first - 1, @shape_step)
          end

          def chip_difference
            voicing = rom.built.sound_voicing
            # Only as far as the interpreter's log goes: past it, nothing held the cartridge's
            # entries. The Z80's own are kept to the end: a wake it entered after the interpreter's
            # last pass (#z80_entries_difference allows those) has written the chips, so a read
            # after it is held to those entries too.
            logged_entries = z80_log ? audio_as_logged : audio_as_logged.take(@interpreter_sounds.size + unheard_entries_dropped)
            stop = ChipWrites.misnamed_stop(logged_entries, voicing)
            return "entry #{stop + 1} of the sound log: the cartridge stopped #{logged_entries[stop][1].inspect}, not the tune playing" if stop

            slide_wakes = slide_wakes_at_chip_reads
            struck_in = wakes_begun_at_entries
            chip_reads.each_with_index do |(logged, (psg, fm)), i|
              # The run is cut off in the pass after the interpreter's last, whose sounds the
              # interpreter's log has none of: the last read, once they were written, is held to
              # nothing. Any read before it that holds more is a cartridge that logged too much.
              if logged > logged_entries.size
                break if i == chip_reads.size - 1

                return "the wait at the end of pass #{i + 1}: the sound log holds #{logged} entries, and Reference's whole log #{logged_entries.size}"
              end

              held = ChipWrites.after(logged_entries.take(logged), voicing)
              off = key_after_slides(logged_entries.take(logged), voicing, slide_wakes.fetch(i), struck_in)
              held[[:fm, ChipWrites::KEY]] = off if off
              wrong = held.filter_map do |(chip, register), value|
                got = chip == :psg ? psg.fetch(register) : fm.getbyte(register)
                format("%<chip>s register $%<register>02X holds $%<got>02X, the log says $%<value>02X", chip: chip, register: register, got: got, value: value) if got != value
              end
              wrong += falling_difference(logged_entries.take(logged), voicing, psg, song_ticks_at_chip_reads.fetch(i))
              wrong += fading_difference(logged_entries.take(logged), voicing, psg, song_ticks_at_chip_reads.fetch(i), wakes_at_chip_reads.fetch(i))
              wrong += sliding_difference(logged_entries.take(logged), voicing, psg, fm, slide_wakes.fetch(i), struck_in)
              return "the wait at the end of pass #{i + 1}: the sound chips: #{wrong.join(', ')}" unless wrong.empty?
            end
            end_chip_difference(voicing)
          end

          # A sentence for the registers of the game's own sounds of a program that plays on
          # (#end_chip_read) that do not hold what its whole log says once the end is shown.
          def end_chip_difference(voicing)
            read = end_chip_read or return nil
            log = audio_as_logged
            own = [log.find { |entry| entry.first == :enabled }, *read.own].compact
            held = ChipWrites.after(log, voicing)
            psg, fm = read.chips
            wrong = ChipWrites.after(own, voicing).keys.filter_map do |(chip, register)|
              got = chip == :psg ? psg.fetch(register) : fm.getbyte(register)
              value = held.fetch([chip, register], got)
              format("%<chip>s register $%<register>02X holds $%<got>02X, the log says $%<value>02X", chip: chip, register: register, got: got, value: value) if got != value
            end
            "the end of the run: the sound chips: #{wrong.join(', ')}" unless wrong.empty?
          end
        end
      end
    end
  end
end
