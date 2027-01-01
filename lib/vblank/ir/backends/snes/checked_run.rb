# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class SNES
        # A Super Nintendo cartridge played in the emulator (HeadlessRun), and then the same buttons,
        # pass for pass, played on the interpreter — stopping at the first pass the two disagree on,
        # about any variable, any list or pool, or any pixel. Every checked run makes the same
        # comparison and says it in the same words (RunComparison).
        #
        # It takes the interpreter's calls, so a test written against Reference.new can be handed one
        # of these instead and play its game on a Super Nintendo with nothing else changed:
        #
        #   run = VBlank::IR::Backends::SNES::CheckedRun.new
        #   run.input_each_frame { |frame| frame < 30 ? [:right] : [] }.run(game.program, frames: 60)
        #   run[:x]
        #
        # The interpreter plays the program on the screen of the console it was built for, and the
        # two pictures are compared over the Super Nintendo's screen, the top-left 256×224 of it.
        class CheckedRun < HeadlessRun
          include CartridgeCheck
          include SharedPlaces::Compared

          private

          # The interpreter plays the game with its first wake where the cartridge's timer first ticked
          # (HeadlessRun#measured_first_wake).
          #
          # A request whose words the sound unit read about when a wake started may have been taken in by the wake
          # before or the wake after on the cartridge, so the interpreter plays the game twice: once as the timeline
          # says, to find the requests the cartridge took in by the other wake, and then with those requests stamped
          # to be taken in by it too (#request_stamp_moves).
          def play_on_interpreter(program, frames, width, height, save)
            played = HeadlessRun.program_with_first_wake(program, measured_first_wake)
            @request_stamp_moves = {}
            @row_stamp_moves = {}
            @program_in_play = played
            return super(played, frames, width, height, save) unless timeline.timer?

            super(played, frames, width, height, save.dup)
            @request_stamp_moves, @row_stamp_moves = request_stamp_moves
            super(played, frames, width, height, save)
          end

          # What the interpreter draws in place of a pose the cartridge kept waiting (PoseWaits).
          # Nil for a game with no rooms. A test of the check gives it other notes or another bound.
          def pose_waits(rooms = @places.pose_rooms, waits = waits_noted)
            PoseWaits.new(rooms: rooms, waits: waits) if rooms
          end

          def prepare_pose_waits(interpreter)
            @poses_waited = pose_waits or return

            interpreter.show_poses_instead { |name, **drawn| @poses_waited.pose_shown(name, **drawn) }
          end

          def prepare_interpreter(interpreter)
            super
            prepare_pose_waits(interpreter)
            @interpreter_in_play = interpreter
            @interpreter_places_by_frame = {} # the interpreter plays twice (#play_on_interpreter): only the last play's places count
            @interpreter_places_before_mix = {}
            @interpreter_key_on_volumes = Hash.new { |volumes, place| volumes[place] = [] }
            interpreter.on_voice_start { |place, voice| @interpreter_key_on_volumes[place] << key_on_volumes_of(voice) }
            interpreter.before_each_mix { @places_before_last_mix = interpreter.recording_places }
            interpreter.move_request_stamps(@request_stamp_moves, rows: @row_stamp_moves)
            interpreter.move_wakes(moved_wakes)
            calls = call_moments
            interpreter.move_sound_calls(calls) unless calls.empty?
            interpreter.recording_calls_heard_at_wake if recordings_on_sound_program?
          end

          # Whether the cartridge's sound program plays the game's own recordings, at the wake that
          # hears them.
          private def recordings_on_sound_program? = sound_program? && compact_songs_played.plays?

          # The moment the cartridge reached each `now: true` request on the timer, in the order
          # made and in the interpreter's frames (SoundStamps::SentCall), nil for one the cartridge
          # sent with its pass's end. The interpreter hears it at the first wake after. The send
          # takes a few instructions to reach the port, so the sound unit can find a tick in
          # between: then the moment is put the other side of that wake (#heard_moment).
          def call_moments
            return [] unless stamps

            stamps.calls.map { |call| call && (heard_moment(call) / timeline.blank(1)) }
          end

          # The moment to play +call+ at. That is its own moment, but for one hardware state: a
          # timer tick fell between the 65816 reaching the send and the sound unit reading what it
          # wrote. The order of the two moments then does not say which wake hears the request; what
          # the program did does (SoundStamps). A wake the program started without the word leaves
          # the request to the next, so the moment goes just after it. A wake it started only once
          # it had taken the word, its tick before the arrival, puts the moment just before.
          def heard_moment(call)
            return call.moment unless call.turn

            wake = (1..stamps.ticks_seen).bsearch { |number| timeline.timer_wake(number) > call.moment }
            return timeline.timer_wake(wake) + 1 if wake && stamps.woke_without_call?(wake, call)

            before = (wake || (stamps.ticks_seen + 1)) - 1
            return timeline.timer_wake(before) - 1 if before.positive? && stamps.took_call_before_waking?(before, call, call_send_limit(call))

            call.moment
          end

          # Where to stamp the requests the cartridge took in by the wake next to the one the interpreter did
          # (RequestStampMoves), as the two tables the interpreter is told (Reference#move_request_stamps).
          def request_stamp_moves
            program = @program_in_play
            moves = RequestStampMoves.new(timeline: timeline, stamps: stamps, rows: @interpreter_in_play.row_request_stamps,
                                          heard_effects: @interpreter_in_play.heard_effects,
                                          effect_ticks: @interpreter_in_play.effect_tick_wakes,
                                          starts_on_tick: IR::Tunes.effects_start_on_tick?(program))
            wanted = starts_of(@interpreter_in_play.timed_audio) { |placed| placed.entry }
            taken = starts_of(spc_entry_wakes) { |_, entry| entry }
            found = moves.moves(wanted, taken, stops: stops_of_both_logs, recordings: recording_calls_of_both_logs)
            [found.plain, found.by_row]
          end

          # The interpreter's stops of the music and the cartridge's, in the shapes of the starts.
          # They are paired apart from starts: a stop heard a wake late lets a song start that the
          # interpreter's stop cancelled, so the two logs' starts do not line up until it is moved.
          def stops_of_both_logs
            [@interpreter_in_play.timed_audio.select { |placed| placed.entry.first == :stop_music },
             spc_entry_wakes.select { |_, entry| entry.first == :stop_music }]
          end

          # The interpreter's plays and stops of recordings and the cartridge's, paired among
          # themselves as the stops of the music are.
          def recording_calls_of_both_logs
            [@interpreter_in_play.timed_audio.select { |placed| RequestStampMoves::RECORDING_ENTRIES.include?(placed.entry.first) },
             recording_entry_wakes]
          end

          # The first difference the moments show (RunComparison), in words, with the cause put
          # first where the sound log differs. One cause is a `now: true` request not sent where the
          # game asked for it (#call_send_difference), which can put a log's entries apart before
          # the run comes to look at the sends. The other is a blank's requests sent late: the 65816
          # wrote the last of them after the interrupt that sends them was done
          # (SoundStamps#words_sent_within_blank_work?), which no tick of the sound unit excuses,
          # and the sound unit then heard them in a later wake than the interpreter's.
          def moments_difference(interpreted) = with_late_send_cause(super)

          def with_late_send_cause(sounds)
            return sounds if sounds.nil? || stamps.nil? || !sounds.include?("sound log")

            unsent = call_send_difference
            return "#{unsent} (#{sounds})" if unsent

            late = (1..stamps.blanks_seen).find do |blank|
              stamps.words_span(blank) && !stamps.words_sent_within_blank_work?(blank)
            end
            return sounds unless late

            "the console wrote the sound requests of blank #{late} too late, after its interrupt was done, " \
              "so the sound unit heard them in a later wake (#{sounds})"
          end

          # What in +logged+ (a log's entries, each read by the block as the entry) starts something a request asks for: a
          # sound effect, and the first note of a song, which is a note not following a note of the same name. Each
          # with what came with it, in order.
          #
          # A note of a sound effect starts nothing: the effect's own start (its :sound_effect entry) is the request, and
          # its notes are what the effect plays. They can come before that entry in the log, too: where a wake plays the
          # end of an effect asked for earlier while the ask for the same effect again has not been read yet, the
          # earlier effect's last note (pitch 0) is logged first. Counted as a song's start, that note makes the
          # cartridge's requests one more than the interpreter's, and every request after it is paired with the wrong one.
          def starts_of(logged)
            before = nil
            effects = []
            logged.select do |item|
              entry = yield(item)
              effects << entry[1] if entry.first == :sound_effect
              name = entry[1] if entry.first == :note
              started = entry.first == :sound_effect || (entry.first == :note && name != before && !effects.include?(name))
              before = name if entry.first == :note
              started
            end
          end

          # ### How long a send may take
          #
          # From the 65816 reaching the send of a `now: true` request to its first write, but for
          # interrupts and the wait for the sound unit, the send publishes what the pass has asked
          # and writes the port. That takes a fixed time, more for each word of sixteen effects it
          # goes through, and more for each group of effects asked in, whose last ask it clears.
          # Every word of the game's effects is counted, since a word whose asks were all replaced
          # is gone through and not sent. These are master clocks, each a little over the most
          # measured, the fixed part with nothing listed.
          CALL_SEND_CLOCKS = 4_500
          CALL_SEND_CLOCKS_A_WORD = 400
          CALL_SEND_CLOCKS_A_GROUP = 320

          def call_send_limit(call)
            groups = call.effects.filter_map { |effect| effect_groups[effect] }.reject(&:zero?).uniq.size
            words = effect_groups.size.fdiv(16).ceil
            CALL_SEND_CLOCKS + (CALL_SEND_CLOCKS_A_WORD * words) + (CALL_SEND_CLOCKS_A_GROUP * groups)
          end

          # Each effect's group, by its place in rank order, nought for none (EffectPlan::Effect).
          def effect_groups
            @effect_groups ||= begin
              lists = @program_in_play.walk.select { |node| node.kind == :sound_effect_list }.uniq(&:name)
              EffectPlan.new(IR::Tunes.declared_songs(@program_in_play), lists).effects.map(&:group)
            end
          end

          # The first `now: true` request the cartridge did not send where the game asked for it, in
          # words, or nil: a call that returned without sending the ring of turns, or wrote the port
          # long after it was reached. The interpreter hears a request where the game asks, so this
          # is held apart from the sound log, which can agree by chance where no wake fell between.
          def call_send_difference
            return unless stamps

            stamps.calls.each.with_index(1) do |call, number|
              next unless call
              return "the console did not send `now: true` request #{number} before its call returned" if call.flushed == false
              next unless call.delay && call.delay > (limit = call_send_limit(call))

              return "the console wrote `now: true` request #{number} #{call.delay.to_i} clocks after the game asked for it, " \
                     "more than the #{limit} this send takes"
            end
            nil
          end

          def further_difference(program, before)
            difference = @poses_waited&.difference
            difference ||= call_send_difference
            difference ||= self.class.sounds_difference(@interpreter_sounds, audio_played)
            difference ||= unfinished_wakes_difference
            difference ||= late_marks_difference
            difference ||= off_clock_ticks_difference(program)
            difference ||= dropped_writes_difference
            @own_sound_writes = own_sound_writes(program)
            difference ||= @own_sound_writes&.difference
            difference ||= recorded_voices_difference(program)
            difference ||= self.class.drops_difference(@interpreter_in_play.sound_drops, sound_drops)
            @shape_step = program.described_console.sound_shape_step(IR::SoundTimeline.of(program).wakes_a_second)
            difference ||= dsp_difference(strikes: !IR::Tunes.effect_clock_step(program, program.described_console).nil?)
            difference || (self.class.save_difference(before, @save) if SaveLayout.named_by?(program))
          end

          # How far, in the sound unit's samples, a timer tick may fall from the timeline's wake of its number: one
          # count of the timer, 128 of the sound unit's cycles (fullsnes, "SNES APU Timers"). A tick is found when
          # the program next reads the timer, so one found while it handled a word comes late, and the first tick
          # the interpreter's grid starts from can itself be late; a tick a whole count off is another tick, which
          # is a timer running at another rate, or a wake that kept the program from reading it.
          #
          # A game with recorded parts on a timer also does the blank's work on its places (Runtime::SoundProgram,
          # "blank_mixed") where the program is idle, and a tick that falls while it runs is found when it ends. The
          # work starts no earlier than its blank, and the build's bound for it is EffectWakeCost#blank_work_samples, so
          # the tick is found at most that much after the blank, less the time between the blank and the tick
          # (#blank_work_lateness). A wake that overruns into the next tick in any other game, or a tick nowhere near a
          # blank, still fails at once.
          TICK_FOUND_LATE_SAMPLES = 4

          # The first tick that fell farther from its wake on the timeline than TICK_FOUND_LATE_SAMPLES and the blank's work
          # in progress at it, in words, or nil. The interpreter's wakes are the driver's exact grid from the cartridge's
          # first tick, so a timer that runs at another rate, or a wake that took the sound unit away from its timer,
          # shows here.
          def off_clock_ticks_difference(program)
            return unless stamps

            work = EffectWakeCost.from_program(program).blank_work_samples
            (1..stamps.ticks_seen).each do |number|
              off = timeline.sample(stamps.tick_moment(number) - timeline.grid_wake(number))
              # The blank's work only ever finds a tick late, so only a late tick gets its slack.
              lateness = off.negative? ? 0 : blank_work_lateness(number, work)
              next if off.abs <= TICK_FOUND_LATE_SAMPLES + lateness

              return "the sound unit's wake #{number} started #{off.abs.to_f.round(1)} samples #{off.negative? ? 'before' : 'after'} the driver's clock puts it"
            end
            nil
          end

          # How many samples after the timeline's wake +number+ the blank's work (+work+ samples at most, nought where the
          # build does none) can keep the program from finding its tick: what is left of +work+ after the time from the
          # blank before the tick to the tick.
          def blank_work_lateness(number, work)
            return 0 unless work.positive?

            wake = timeline.grid_wake(number)
            blank = timeline.blank((wake / timeline.blank(1)).floor)
            [work - timeline.sample(wake - blank), 0].max
          end

          # The recordings sounding, each with how far through its shape the first place sounding it
          # is, as the cartridge's moments keep them (HeadlessRun#record_moment), so a shape that climbs or
          # falls a step apart from the interpreter's is found on the pass it happens.
          def sounding_levels(run) = run.active_samples.map { |name| [name, run.level_of(name)] }

          # The sound unit itself, held to the sound log: the first time the game was found waiting with
          # a register of the S-DSP holding something other than what the interpreter's log says it
          # must, as far as the entries the cartridge had logged then (each register those entries
          # write, DSPWrites.after), the pass and the registers that differ. The log agreeing is not
          # enough: a write dropped on the way, sent to the wrong register or never answered would
          # leave the log right and the sound wrong. The logs themselves are held to each other
          # first, so the cartridge's entries as far as that count are the interpreter's — read as
          # the cartridge logged them, where a stop names the tune it stopped (HeadlessRun#audio_as_logged),
          # which the interpreter's [:stop_music] does not.
          #
          # A recording the game plays takes a voice of the four past the Advance's, chosen by where the
          # interpreter's mix puts it (Runtime::Recordings), which the log does not say: those voices'
          # registers are not held to it, nor their bits of the key-on and key-off registers, which
          # they share. Which recordings sound is held instead, at every moment (HeadlessRun#active_samples).
          #
          # In a game whose sound effects are struck inside the frame (+strikes+, Runtime::Strikes), KON is not
          # held to the log's last key-on either: it holds whichever voice was keyed on last, and a note struck at
          # its tick's own time is keyed after a tune's note the log puts later in the frame. Each key-on is still
          # in the log, so KON is held, read by read, to the key-ons the log makes between one read and the next
          # and the recordings that start then, or to what the read before held (#key_on_difference). The same holds
          # where recordings play and nothing strikes.
          def dsp_difference(strikes: false)
            if late_command
              return "the sound unit had not taken command #{late_command} a whole frame after it was " \
                     "first found on its way"
            end

            voicing = rom.built.sound_voicing
            recordings = !rom.built.recording_names.empty?
            console_bits = rom.built.console_voice_bits
            recording_voices = recordings ? Music.recording_voices(rom.built.source_program) : []
            # Only as far as the interpreter's log goes: past it, nothing held the cartridge's entries.
            logged_entries = audio_as_logged.take(@interpreter_sounds.size)
            stop = DSPWrites.misnamed_stop(logged_entries, voicing)
            return "entry #{stop + 1} of the sound log: the cartridge stopped #{logged_entries[stop][1].inspect}, not the tune playing" if stop

            dsp_reads.each_with_index do |(logged, held), i|
              made = places_made(logged_entries, i)
              expected = DSPWrites.after(logged_entries.values_at(*made), voicing)
              expected = DSPWrites.console_voices_only(expected, console_bits) if recordings
              expected = expected.except(DSPWrites::KEY_ON) if strikes
              on_its_way = write_on_its_way(i, logged_entries.take(logged), voicing)
              wrong = expected.filter_map do |register, value|
                got = held.getbyte(register)
                got &= console_bits if recordings && register == DSPWrites::KEY_OFF
                next if got == value || on_its_way == [register, got]

                format("$%<register>02X holds $%<got>02X, the log says $%<value>02X",
                       register: register, got: got, value: value)
              end
              # A game on the sound program has its notes keyed by that program, at its wakes.
              # Where it plays no recording, every key-on is a console voice's and in the log.
              if (strikes || recordings) && !(sound_program? && recordings)
                before = i.zero? ? [] : places_made(logged_entries, i - 1)
                keyed = key_on_difference(i, logged_entries, voicing, before: before, made: made, recording_voices: recording_voices)
                wrong << keyed if keyed
              end
              wrong.concat(sliding_difference(logged_entries.take(logged), voicing, held, dsp_read_wakes.fetch(i)))
              next if wrong.empty?

              return "the wait at the end of pass #{i + 1}: the sound unit's DSP registers: #{wrong.join(', ')}"
            end
            nil
          end

          # The writes the sound unit made for the game's own sounds, held to what each pass asked
          # (OwnSoundWrites), or nil for a game that has none on the sound program.
          def own_sound_writes(program)
            return unless stamps&.dsp_writes

            last = @pass_reads[@last_pass_read]
            OwnSoundWrites.new(asked: own_sounds_asked, writes: sound_unit_writes, turns: ->(blank) { own_sound_turns(blank) },
                               write_sets: rom.built.own_sound_write_sets, voicing: rom.built.sound_voicing,
                               last_blank: last&.marks || 0, logged_writes: writes_logged_but_own_sounds,
                               console_bits: voices_without_recordings, blank_work: blank_work_clocks(program))
          end

          # The S-DSP's clocks a pass's blank can spend on the places the recordings hold, given the
          # pass's number, nil for the pass the run ended in (OwnSoundWrites, "While recordings hold
          # places").
          def blank_work_clocks(program)
            work = EffectWakeCost.from_program(program).blank_work_samples * SoundStamps::CLOCKS_A_SAMPLE
            lambda do |pass|
              held = pass ? @interpreter_places_before_mix[pass] : @places_before_last_mix
              held&.any?(&:voice) ? work : 0
            end
          end

          # The writes the whole of the cartridge's sound log means, but for the entries the console
          # logged for the game's own sounds: OwnSoundWrites counts their key-ons pass by pass.
          def writes_logged_but_own_sounds
            entry_writes = DSPWrites.each_entry_writes(audio_as_logged, rom.built.sound_voicing)
            entry_writes.with_index.flat_map do |(entry, writes), at|
              logged_wakes[at].nil? && DSPWrites.own_sound_write_set(entry) ? [] : writes
            end
          end

          # The console voices no recording plays on, a bit each: all of them in a game that plays
          # none, the ones it never sounds among them.
          def voices_without_recordings
            return Music.voice_bits(DSPWrites::CONSOLE_VOICES) if rom.built.recording_names.empty?

            rom.built.console_voice_bits
          end

          # The places in +logged_entries+ of the entries whose writes the registers at read +at+
          # must hold: all the read's log counts, but for the game's own sounds the sound unit had
          # yet to make then (HeadlessRun#own_sounds_unmade). A turn not made leaves every sound of
          # its way asked that pass unmade, the ones it stands for with it. The console logs those
          # as their pass ends, ahead of the wakes that come before the blank they are made at, so
          # where one is unmade the entries are the wakes done and the console's own counted, rather
          # than the first of the log. Only a sound of the pass just ended can be unmade, since its
          # blank is yet to come; what the sound unit writes for each is held by its moment
          # (#own_sound_writes).
          def places_made(logged_entries, at)
            logged = dsp_reads.fetch(at).first
            unmade = own_sounds_unmade_each_read[at].to_a
            return (0...[logged, logged_entries.size].min).to_a if unmade.empty?

            woken, console = (0...logged_entries.size).partition { |place| logged_wakes[place] }
            woken = woken.select { |place| logged_wakes[place] <= dsp_read_wakes.fetch(at) }
            console = console.first(console_entries_read(at))
            since = console.drop(console_logged_before_each_read.fetch(at))
            own = since.select { |place| unmade.include?(DSPWrites.own_sound_write_set(logged_entries[place])) }
            (woken + console - own).sort
          end

          # How many of the console's own entries read +at+ counts: all it counts, less the wakes'
          # entries by then.
          def console_entries_read(at)
            done = dsp_read_wakes.fetch(at)
            dsp_reads.fetch(at).first - logged_wakes.count { |wake| wake && wake <= done }
          end

          # [register, what it held before] for the write the sound unit had not taken at read +at+,
          # or nil. The console's queue is empty at a read and every command before the last has
          # been taken, so only the last one sent can be on its way. It is allowed for only where it
          # is the last write of the log's +entries+, to the same register, and one the log has made
          # since the read before: an older one has had a whole pass to arrive.
          def write_on_its_way(at, entries, voicing)
            on_way = register_on_way_each_read[at] or return

            before_logged, before = at.zero? ? [0, nil] : dsp_reads.fetch(at - 1)
            return if DSPWrites.writes(entries, voicing).size == DSPWrites.writes(entries.take(before_logged), voicing).size

            register, earlier = DSPWrites.last_write(entries, voicing)
            [register, earlier || before&.getbyte(register) || 0] if register == on_way
          end

          # A sentence for each register of the sliding voice that is not what the slide says by
          # wake +wakes+, the last the sound program had finished: a frame of it stepped for each
          # wake from its note's own, or, on a clock that does not wake once a frame, for each
          # frame due on those wakes (Audio::ShapeClock). Where the console plays the songs, +wakes+
          # is the frames its player had run. A note logged between two of those steps holds its
          # struck pitch till the next. The interpreter logs a slide only as the
          # voice entry's slide, never a pitch a frame, so the voice is held to Audio::PitchSlide
          # itself.
          def sliding_difference(entries, voicing, held, wakes)
            return [] unless wakes

            sliding = DSPWrites.sliding_after(entries, voicing) or return []
            woken = logged_wakes.fetch(sliding.entry) or return []
            frames = if @shape_step
                       Audio::ShapeClock.frames_by_wake(wakes, @shape_step) - Audio::ShapeClock.frames_by_wake(woken - 1, @shape_step)
                     else
                       wakes - woken + 1
                     end
            frames = [frames, 0].max
            sliding.registers_after(frames).filter_map do |register, value|
              got = held.getbyte(register)
              next if got == value

              format("$%<register>02X holds $%<got>02X, %<frames>d frames into its slide the voice holds $%<value>02X",
                     register: register, got: got, frames: frames, value: value)
            end
          end

          def start_run(program)
            super
            @interpreter_places_by_frame = {}
            @interpreter_places_before_mix = {}
          end

          # Every voice of the interpreter's mix at a moment, by the moment's frame, for a game whose
          # recordings the sound program plays (#recorded_voices_difference).
          def moment_of(interpreter, frame, width, height)
            @interpreter_places_by_frame[frame] ||= interpreter.recording_places
            @interpreter_places_before_mix[frame] ||= @places_before_last_mix
            super
          end

          # A game on the sound program plays each recorded note on the voice of its place
          # (Runtime::SoundProgram, "Recorded parts"), which the sound log does not name. So each such
          # voice's registers as the program left them are held to the interpreter's voice in that place,
          # after every pass (HeadlessRun#dsp_registers_after_pass): a note told the wrong volume, pitch,
          # recording, envelope bytes or fade, or never keyed off, agrees in the log and in what sounds.
          #
          # No wake may go unread (#unread_wake_difference, and a pass whose wake has no registers):
          # a wake with none is a check that was not made, and fails the run.
          def recorded_voices_difference(program)
            return unless sound_program? && compact_songs_played.places.positive?

            @recordings_laid = Hash.new { |laid, (name, back)| laid[[name, back]] = recording_as_laid(program, name, back) }
            @key_on_read = nil
            @key_on_writes = nil
            voices = compact_songs_played.recording_voices
            @interpreter_places_by_frame.slice(*@wakes_by_pass.keys).each do |frame, places|
              next if @wakes_by_pass[frame].zero? # no wake yet

              registers = dsp_registers_after_pass(frame)
              return "the wake ending pass #{frame} was not read, so its recorded voices' registers were held to nothing" if registers.nil?

              difference = places_difference_at_blank_work(frame, places, registers, voices) ||
                           settled_read_difference(frame, places, voices)
              return difference if difference
            end
            unread_wake_difference
          end

          # How the registers read after a frame differ from the interpreter's places at pass
          # +frame+, in words, or nil: the same wake's as the tick's read, seen before a later blank
          # wrote shaped notes' volumes anew.
          def settled_read_difference(frame, places, voices)
            registers = settled_registers_after_pass(frame) or return

            place_registers_difference(frame, places, registers, voices, done: settled_blank_work_done_at_pass(frame))
          end

          # On a timer every wake is read (HeadlessRun#read_timer_wakes), the last as the run ends,
          # whether a pass ends on it or not. A wake with no registers says the reading has gone
          # wrong.
          #
          # Only the wake that ends each pass has its registers compared: the interpreter's places
          # are looked at once a pass, so there is nothing to hold another wake's to. What such a
          # wake wrote is held where it is still there at the next pass's read, and the notes it
          # started are held by their key-ons (#key_on_writes_difference,
          # #key_on_volumes_difference).
          def unread_wake_difference
            return unless @timeline.timer?

            missed = (1..wakes_finished).find { |wake| dsp_registers_after_wake(wake).nil? }
            "wake #{missed} of the timer was not read, so its recorded voices' registers were held to nothing" if missed
          end

          # The first way +registers+ differ from the interpreter's voices at pass +frame+, in words, or nil. +after_mix+ is the
          # places as the blank's mix leaves them. On the timer the registers stand in one of two states, read from the run
          # (HeadlessRun#blank_work_done_at_pass), and only that state is accepted where it is known:
          #
          # * Done: the program has done the blank's work, so every shaped note sounding on both sides of the mix is at the
          #   volume the mix gives it.
          # * Not done: older notes are still at the volume before the mix. A shaped note keyed this pass is the exception: the
          #   program writes it at its first level while the place's own level is still nought, so it stands at the volume after,
          #   and its place before is a note at level nought and climbing.
          #
          # A mixture, one older note before and another after, is a note stepped a blank late, and fails. A note that begins or ends at the mix
          # is held to the place after, and every register but the volumes of a shaped note to the place before.
          def places_difference_at_blank_work(frame, after_mix, registers, voices)
            program_key_on_difference(frame, after_mix, registers, voices) ||
              place_registers_difference(frame, after_mix, registers, voices, done: blank_work_done_at_pass(frame))
          end

          # KON at the last read, and how many notes had started on each place by then.
          KeyOnRead = Data.define(:held, :starts)

          # What the writes to KON and the log stood at the last read: how many writes that key a
          # voice, and how many entries of the merged sound log.
          KeyOnWrites = Data.define(:count, :logged)

          # How KON in +registers+ differs from what the interpreter's places at pass +frame+
          # allow, in words, or nil. The writes to KON since the read before are held to the
          # interpreter's key-ons (#key_on_writes_difference), and then KON itself to the places.
          #
          # KON holds the voices keyed last. So where notes have started on places since the read
          # before, it must hold some of those places' voices and no other, and where none has, what
          # that read held. A KON holding only voices outside the places (the tune's and the
          # effects' own) is let through here: those key-ons belong to no place, and the writes
          # hold them.
          def program_key_on_difference(frame, places, registers, voices)
            before = @key_on_read || KeyOnRead.new(held: 0, starts: [])
            held = registers.getbyte(DSPWrites::KEY_ON)
            read = @key_on_read = KeyOnRead.new(held: held, starts: places.map(&:starts))
            started = read.starts.zip(voices).each_with_index.map do |(starts, voice), at|
              voice ? [voice, starts - (before.starts[at] || 0)] : [nil, 0]
            end
            keyed = started.sum { |voice, count| count.positive? ? 1 << voice : 0 }
            key_on_writes_difference(frame, keyed, started.sum { |_, count| [count, 0].max }, held) ||
              key_on_volumes_difference(frame, before.starts, read.starts, voices) ||
              held_key_on_difference(frame, keyed, before, read, voices)
          end

          # How the volumes the sound program had written to a voice as it keyed it differ from
          # those the interpreter's note or sound started at, in words, or nil: for each one started
          # on a place since the read before, when the places had started +before+, to pass +frame+,
          # when they had started +now+.
          #
          # A wake's registers are read at the next tick, by which a blank's work can have written a
          # shaped note's volumes anew. So what its start wrote is held from the log of writes
          # (SoundStamps#key_on_volumes), whichever wake started it.
          def key_on_volumes_difference(frame, before, now, voices)
            voices.each_with_index do |voice, place|
              next unless voice

              ((before[place] || 0)...now.fetch(place, 0)).each do |start|
                written = key_on_volumes(voice)[start]
                expected = @interpreter_key_on_volumes[place][start]
                next if written == expected

                got = written ? written.map { |volume| format("$%02X", volume) }.join(" and ") : "not at all"
                return "the wake ending pass #{frame}: a note on voice #{voice} was keyed with its volumes " \
                       "#{got}, not #{expected.map { |volume| format('$%02X', volume) }.join(' and ')}"
              end
            end
            nil
          end

          # The volumes, [left, right], a note or sound of the interpreter's +voice+ is keyed with:
          # one with a shape at its first level, which its shape gives it before it is first mixed.
          def key_on_volumes_of(voice)
            first = voice.envelope ? voice.envelope.step(0, VBlank::Audio::Envelope::CLIMBING).first : VBlank::Audio::Envelope::FULL
            registers = recorded_voice_registers(voice.dup.tap { |at_start| at_start.level = first })
            registers.values_at(DSPWrites::VOLUME_LEFT, DSPWrites::VOLUME_RIGHT)
          end

          # How the writes the sound program made to KON since the read before differ from the
          # key-ons the interpreter made in that time, in words, or nil. The interpreter's are the
          # notes started on the places (+keyed+ their voices, +starts+ how many notes) and the
          # log's own key-ons (DSPWrites.key_on_values_between), the tune's and the effects'.
          #
          # KON keeps the last value written and nothing clears it, so a voice keyed a second time
          # while its bit is set changes no register. The writes are counted instead
          # (HeadlessRun#key_ons_after_pass). There must be as many writes as key-ons, the writes
          # together must key the voices the key-ons did, and KON must be the last value written.
          # Nil where the writes were not read (a game on the blank clock).
          def key_on_writes_difference(frame, keyed, starts, held)
            written = key_ons_after_pass(frame)
            logged = logged_after_pass(frame)
            return unless written && logged

            before = @key_on_writes || KeyOnWrites.new(count: 0, logged: 0)
            @key_on_writes = KeyOnWrites.new(count: written.size, logged: logged)
            # The game's own sounds are keyed by a write each blank, held by its moment
            # (#own_sound_writes), so neither their writes nor their entries are counted here.
            own = @own_sound_writes&.key_on_clocks.to_a.map { |clocks| stamps.key_ons_written_by(clocks) - 1 }
            since = written.each_with_index.drop(before.count).reject { |_, at| own.include?(at) }.map(&:first)
            entries = audio_as_logged.take(@interpreter_sounds.size)
            from_log = key_on_values_of_wakes(entries, before.logged, logged)
            made = starts + from_log.size
            expected = from_log.reduce(keyed) { |bits, value| bits | value }
            got = since.reduce(0) { |bits, value| bits | value }
            last = written.last || 0
            problem = if since.size != made
                        "was written #{since.size} times since the read before, " \
                          "and the interpreter made #{made} key-ons"
                      elsif got != expected
                        format("was keyed on the voices $%02X since the read before, and the " \
                               "interpreter keyed $%02X", got, expected)
                      elsif held != last
                        format("holds $%02X, and the last key-on written was $%02X", held, last)
                      end
            return unless problem

            format("the wake ending pass %<frame>d: $%<register>02X %<problem>s",
                   frame: frame, register: DSPWrites::KEY_ON, problem: problem)
          end

          # The values the wakes' entries, and the console's that are not a sound of the game's own,
          # write to KON between the first +from+ entries of the log and the first +to+.
          def key_on_values_of_wakes(entries, from, to)
            kept = (from...[to, entries.size].min).reject do |place|
              logged_wakes[place].nil? && DSPWrites.own_sound_write_set(entries[place])
            end
            before = entries.take(from)
            DSPWrites.key_on_values_between(before + entries.values_at(*kept), before.size, before.size + kept.size, rom.built.sound_voicing)
          end

          def held_key_on_difference(frame, keyed, before, read, voices)
            place_voices = voices.compact.sum { |voice| 1 << voice }
            return if read.held.positive? && read.held.nobits?(place_voices)
            return if keyed.zero? ? read.held == before.held : !read.held.zero? && (read.held & ~keyed).zero?

            expected = if keyed.zero?
                         format("no note has started since the read before, which held $%02X", before.held)
                       else
                         format("the notes started since the read before are on the voices $%02X", keyed)
                       end
            format("the wake ending pass %<frame>d: $%<register>02X holds $%<got>02X, and %<expected>s",
                   frame: frame, register: DSPWrites::KEY_ON, got: read.held, expected: expected)
          end

          def place_registers_difference(frame, after_mix, registers, voices, done:)
            before = @interpreter_places_before_mix[frame]
            return places_difference(frame, after_mix, registers, voices) unless @timeline.timer? && before

            pairs = before.zip(after_mix)
            shaped = ->(place, after) { [place, after].any? { |held_place| held_place.voice&.envelope } }
            both = ->(place, after) { shaped.call(place, after) && place.voice && after.voice }
            # A shaped note freed in this pass's own blank is keyed off by that blank's work
            # (step_places): a read taken before that work still holds it, key-off not yet due.
            not_yet_freed = ->(place, after) { done == false && place.voice && after.voice.nil? }
            held = pairs.map do |place, after|
              takes_after = shaped.call(place, after) && !(place.voice && after.voice)
              takes_after && !not_yet_freed.call(place, after) ? after : place
            end
            stepped = pairs.map { |place, after| after if both.call(place, after) }
            just_keyed = pairs.map do |place, after|
              after if both.call(place, after) && place.voice.level.zero? && place.voice.phase == VBlank::Audio::Envelope::CLIMBING
            end
            places_difference(frame, held, registers, voices, volumes_from: done ? stepped : just_keyed)
          end

          # The first way +registers+ differ from +places+ (the interpreter's voices at pass +frame+), in words, or nil.
          # +volumes_from+ gives, for a place, another place whose note's volume registers are held instead of its own.
          def places_difference(frame, places, registers, voices, volumes_from: [])
            places.zip(voices).each_with_index do |(place, voice), at|
              next unless voice

              note = place.voice
              if note.nil?
                next unless place.ended == Reference::Mixer::STOPPED && registers.getbyte(DSPWrites::KEY_OFF)[voice].zero?

                return "the wake ending pass #{frame}: the last note on voice #{voice} was not keyed off"
              end
              other = volumes_from[at] && recorded_voice_registers(volumes_from[at].voice)
              wrong = recorded_voice_registers(note).filter_map do |register, expected|
                got = registers.getbyte((voice << 4) | register)
                volume = [DSPWrites::VOLUME_LEFT, DSPWrites::VOLUME_RIGHT].include?(register)
                held = other && volume ? other[register] : expected
                next if got == held

                format("$%<register>02X holds $%<got>02X, not $%<expected>02X", register: (voice << 4) | register, got: got, expected: held)
              end
              wrong = [*wrong, source_difference(registers, note, voice), key_off_difference(registers, note, voice)].compact
              next if wrong.empty?

              return "the wake ending pass #{frame}: #{note.name.inspect} on voice #{voice}: #{wrong.join(', ')}"
            end
            nil
          end

          # What the voice playing +note+ (a Reference::Mixer::Voice) must hold, by its register's place in
          # the voice: its loudness at its shape's level, where the chip does not shape it, as each side
          # hears it (Audio::Pan), to the nearest step;
          # its pitch; and the chip's own envelope bytes where it was given them, as written, or its
          # fade's once it has ended, or full out for a note with none. ADSR2 is heard only with ADSR on.
          def recorded_voice_registers(note)
            dsp = DSPWrites
            loudness = (note.loudness * dsp::VOICE_VOLUME_LOUDEST / IR::Tunes::MIX_FULL.to_f).round
            chip = note.chip_envelope
            full = VBlank::Audio::Envelope::FULL
            volume = chip || note.level == full ? loudness : (loudness * note.level) >> 8
            pitch = [note.step / Lowering::Sound::RECORDING_STEP_TO_PITCH, 1].max
            envelope = if chip.nil? then { dsp::ADSR1 => dsp::ADSR_OFF, dsp::GAIN => dsp::FIXED_TOP }
                       elsif note_ended?(note) && note.fade_out
                         { dsp::ADSR1 => dsp::ADSR_OFF, dsp::ADSR2 => chip.adsr2, dsp::GAIN => Runtime::Recordings.fade_gain(note.fade_out) }
                       else { dsp::ADSR1 => chip.adsr1, dsp::ADSR2 => chip.adsr2, dsp::GAIN => chip.gain }
                       end
            left, right = [note.pan&.left, note.pan&.right].map { |share| side_volume(volume, share || VBlank::Audio::Pan::SHARE_FULL) }
            { dsp::VOLUME_LEFT => left, dsp::VOLUME_RIGHT => right, dsp::PITCH_LOW => pitch & 0xFF, dsp::PITCH_HIGH => pitch >> 8, **envelope }
          end

          # +volume+ as a side of the speakers that hears +share+ of it does (Audio::Pan).
          def side_volume(volume, share)
            ((volume * share) + VBlank::Audio::Pan::SHARE_ROUNDING) >> VBlank::Audio::Pan::SHARE_SHIFT
          end

          # The voice playing +note+ reads its recording: the row of the directory its source register names
          # (fullsnes, "SNES APU DSP BRR Samples": DIR's page, four bytes a source, where it starts and
          # where it goes round) is where that recording's bytes are in the sound unit's memory, whatever
          # number the build gave it. Nil where it is so, or what differs.
          def source_difference(registers, note, voice)
            source = registers.getbyte((voice << 4) | DSPWrites::SOURCE)
            row = (registers.getbyte(DSPWrites::SAMPLE_TABLE) << 8) + (source * Samples::ROW)
            start, round = [row, row + 2].map { |at| spc_word(at, apu_ram) }
            bytes, loop_at = @recordings_laid[[note.name, note.back]]
            return if apu_ram.byteslice(start, bytes.size) == bytes && round - start == loop_at

            format("$%<register>02X holds $%<source>02X, which is not its recording", register: (voice << 4) | DSPWrites::SOURCE, source: source)
          end

          # Recording +name+ of +program+, read +back+ at its end, as the sound unit keeps it (Samples.recording,
          # Samples.brr_as_given): its bytes, and how far into them it goes round.
          def recording_as_laid(program, name, back)
            declared = program.walk.find { |node| node.kind == :sample && node.name == name }
            bytes, loop_at = declared.chip_recording ? Samples.brr_as_given(declared.chip_recording, back) : Samples.recording(declared.bytes, back)
            [bytes.pack("C*"), loop_at]
          end

          # The voice playing +note+ is keyed off only once the note has ended, where the chip's own
          # release takes it down: nil where its bit of KOFF is so, or what differs.
          def key_off_difference(registers, note, voice)
            off = registers.getbyte(DSPWrites::KEY_OFF)[voice] == 1
            expected = !note.chip_envelope.nil? && note_ended?(note) && note.fade_out.nil?
            "its key-off bit is #{off ? 'set' : 'clear'}" if off != expected
          end

          # Whether +note+ has ended and is falling away.
          def note_ended?(note) = !note.envelope.nil? && [Reference::Mixer::FALLING, Reference::Mixer::DONE].include?(note.phase)

          # A run built to sleep at the end of every pass finds the sound program done with every wake
          # marked, so its DSP registers are held to the log at each pass. A pass that found it part way
          # through one would leave the registers there unchecked (HeadlessRun#read_sounds_of_program),
          # so it fails the run.
          def unfinished_wakes_difference
            return if unfinished_wakes.zero?

            "the sound unit was part way through a wake at the end of #{unfinished_wakes} passes, so its DSP " \
              "registers could not be held to the sound log there"
          end

          # A wake on the sound program still going as the next pass is shown (HeadlessRun#late_wakes)
          # took more than its frame, and the passes after it were missed while it went on.
          def late_moments_difference
            return wakes_ended_late_difference if late_wakes.empty?

            "the sound unit's wake at the blank after pass #{late_wakes.first} took more than its frame" \
              "#{" (and #{late_wakes.size - 1} more)" if late_wakes.size > 1}, so the wakes after it came late"
          end

          # A wake the sound program ended after the next blank's words had begun
          # (HeadlessRun#wakes_ended_late) took more than its frame, however little, so that blank's
          # wake started late: the sound is no longer the interpreter's moment for moment.
          def wakes_ended_late_difference
            return if wakes_ended_late.zero?

            "the sound unit's wakes: #{wakes_ended_late} ended after the next blank's words had begun, so each took more than its frame"
          end

          # A DSP write the console gave up on is lost, and the sound with it: one sent at once, whose
          # turn never came (Runtime::Sound::DROPPED), or one dropped from a full queue that made no
          # room (HeadlessRun#queue_drops). One the log names would show in the registers
          # (#dsp_difference), but power-on's writes (the recordings' table among them, which every
          # voice reads) are no entry of the log, so a drop of any is found here. Both come only after
          # PATIENCE looks at a sound unit that had not answered, so a game that never waits for the
          # screen fills its queue and still drops none while the sound unit keeps up; one that answers
          # too slowly and one that never answers are both found.
          def dropped_writes_difference
            dropped = writes_dropped + queue_drops
            "the sound unit did not answer in time for #{dropped} of the DSP writes the console sent it, so they were lost" if dropped.positive?
          end

          # A blank whose mark the sound unit was not ready for (Runtime::SoundProgram::MARKS_LATE) woke
          # it a frame or more late, with the asks of its pass: nothing is lost, but the sound is
          # no longer the interpreter's moment for moment, so the run fails, however alike the logs.
          def late_marks_difference
            return if marks_late.zero?

            "the sound unit was not ready for #{marks_late} of the blank's marks, so its wakes came late"
          end

          # Why KON, where it is not held to the log's last key-on (#dsp_difference), still holds nothing the game
          # never keys, and nothing on a pass other than the one that keys it. Between the read before this one
          # (+at+ - 1) and this read, these key-ons are made, and KON is one of them:
          #
          # * Ones that must show: the log's own (DSPWrites.key_on_values_between), and the voice of the place the
          #   interpreter put each recording the log starts on (#interpreter_recording_voice_bits). The places are
          #   the interpreter's, never the cartridge's own record of them, so a cartridge that picks the wrong place
          #   does not make its own voice the required one. A key-on a pass late fails. A looping recording is
          #   logged each time round and keyed once, and the interpreter names no place for a loop coming round, so
          #   none of those must show, and none may.
          # * One still in the sound unit's list at the read before (Runtime::Strikes.key_ons_listed): the unit
          #   strikes a listed note at its own tick, so a note listed earlier can be struck after one listed later.
          #   Measured on a noise tune with a chime on the same ticks
          #   (test_song_on_driver_wakes_on_the_super_nintendo): the chime's key-on, listed in one window, is
          #   struck after the noise key-on of the next. Only the last one listed is allowed: the list's commands
          #   are struck in order, so that is the one left standing, and a drop that turns a listed note into a
          #   key-off has already taken it out of the list.
          #
          # Where nothing must show, KON may be what the read before held, since the register keeps the last
          # key-on written until another comes.
          def key_on_difference(at, entries, voicing, before:, made:, recording_voices:)
            logged, registers = dsp_reads.fetch(at)
            before_logged, before_registers = at.zero? ? [0, nil] : dsp_reads.fetch(at - 1)
            held = registers.getbyte(DSPWrites::KEY_ON)
            must = key_on_values_made(entries, voicing, before: before, made: made) +
                   interpreter_recording_voice_bits(before_logged...logged, recording_voices)
            may = []
            listed = at.positive? && !sound_program? ? listed_key_ons_each_read.fetch(at - 1) : []
            may << listed.last if listed.any?
            may << (before_registers&.getbyte(DSPWrites::KEY_ON) || 0) if must.empty?
            return if (must + may).include?(held)

            format("$%<register>02X holds $%<got>02X, which no key-on of the log or of a recording since the pass before made",
                   register: DSPWrites::KEY_ON, got: held)
          end

          # The values written to KON for the log entries at +made_places+ that were not yet at
          # +before_places+: each entry's own, but that the game's own sounds made at one blank,
          # which stand together in the log, key their voices on in one write
          # (DSPWrites.key_on_together).
          def key_on_values_made(entries, voicing, before:, made:)
            since = made - before
            own = since.select { |place| logged_wakes[place].nil? && Lowering::Sound::OWN_SOUND_KINDS.include?(entries[place].first) }
            rest = entries.values_at(*before, *(since - own))
            together = own.slice_when { |place, after| after != place + 1 }
                          .map { |places| DSPWrites.key_on_together(entries.values_at(*places), voicing) }
            DSPWrites.key_on_values_between(rest, before.size, rest.size, voicing) + together.reject(&:zero?)
          end

          # The voice bit of the place the interpreter put each recording on that log entries +entries+ (a range
          # of the log) start: a game's sample or a recorded note (Reference#sound_places). The cartridge's places
          # are the interpreter's mix slots, each with a voice of its own.
          def interpreter_recording_voice_bits(entries, recording_voices)
            entries.filter_map do |entry|
              voice = recording_voices[@interpreter_places[entry]] if @interpreter_places.key?(entry)
              1 << voice if voice
            end.uniq
          end

          # The interpreter's picture over the cartridge's screen, as the cartridge's Moments hold it
          # (HeadlessRun.moment_picture).
          def picture_check(screen, width, height)
            shown = RunComparison.pixels_over(screen, width, height)
            HeadlessRun.moment_picture(shown, @near, (mixed_cells(screen, width, height) if @near))
          end

          # A byte a pixel: 1 where the interpreter's screen mixed a see-through layer into it.
          def mixed_cells(screen, width, height)
            (0...(width * height)).map { |at| screen.mixed_at?(at) ? 1 : 0 }
          end
        end
      end
    end
  end
end
