# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class Genesis
        # A Genesis cartridge played in the emulator with nobody watching, driven and read back
        # through the calls a test makes on Backends::Reference (CartridgeHeadlessRun says how a
        # pass is read). What is the Genesis's own: its work RAM read by address, high byte first,
        # and a run of no frames ending before the screen is on.
        #
        # The emulator's frame starts at the vertical blank, where the cartridge copies a pass's
        # changes to the console, and goes on through the lines of the picture, which are drawn
        # after the copy. So a pass's picture is on the frame that shows it, as it is on the Super
        # Nintendo's emulator, and the base run reads it there.
        class HeadlessRun < CartridgeHeadlessRun
          include UnendedPassSounds
          include RunEndPlaces

          # The buttons a Genesis pad has, as the emulator names them: the same names as a game's.
          PAD_BUTTONS = Console::GENESIS.buttons

          # A Genesis cartridge has no rumble motor, so it never runs (Reference#motor_on?).
          def motor_on? = false

          # The sound log up to the moment the run ended, or the one at the frame boundary a
          # watching block is asked at, in the interpreter's words (the build's sound_entries, by
          # the number the cartridge's own log keeps: Runtime::Sound, read as
          # Music.interpreter_entry). It is the test's to clear as it watches, as the interpreter's
          # is: what comes after is added to what the test left.
          def audio
            @audio.concat(in_interpreter_words(@logged_entries[@audio_handed...@sounds])) if @sounds > @audio_handed
            @audio_handed = [@audio_handed, @sounds].max
            @audio
          end

          # The sound log up to the moment the run ended, every entry, whatever a test did to
          # #audio.
          def audio_played = in_interpreter_words(@logged_entries.take(@sounds))

          # What the chips held each time the game was found waiting at a pass's end, each with how
          # many entries the sound log held then: [entries, [the PSG's registers, the FM chip's]],
          # oldest first. A checked run holds them to the interpreter's sound log as far as those
          # entries (ChipWrites.after). Empty for a game that makes no sound.
          attr_reader :chip_reads

          # The game's own sounds a program that plays on made after its halt, and what the chips
          # held once its end was shown; nil where it made none (#sounds_of_playing_on).
          EndChipRead = Data.define(:own, :chips)
          attr_reader :end_chip_read

          # For each of #chip_reads, how many ticks of a song the Z80 had walked by then, for a
          # game whose songs the Z80 plays; nil in a read of any other game. A falling voice's
          # attenuation depends on it.
          attr_reader :song_ticks_at_chip_reads

          # For each of #chip_reads, how many wakes the Z80 had stepped its song through by then
          # (Runtime::ClockPlayer's :song_tick, once a wake, a tick of the song or not); nil in a
          # read of
          # any other game. What the player steps a wake at a time, a slide's pitch, depends on it.
          attr_reader :wakes_at_chip_reads

          # For each of #chip_reads, how many wakes of whichever processor plays the songs had
          # stepped its slides by then (frames of the player, where the blanks step them), for a
          # checked run to know how far a slide has got. Nil where that is not known.
          def slide_wakes_at_chip_reads
            wakes_at_chip_reads.zip(@wakes_68000_at_chip_reads).map { |z80, on_68000| z80 || on_68000 }
          end

          # What was heard: the loudest sample in each screen frame from power-on, left or right, as
          # a number from 0 to 32768. A frame is the finest it sees.
          attr_reader :loudest_each_frame

          # Every sample the console made in a run that asked for them (+keep_sound+), left and
          # right in turn.
          attr_reader :sound_made

          # Where the 68000 reached the routines that say when the game's sound was made, each with
          # the console's clock (SoundClock), for a game on its sound driver's timer; nil for any
          # other.
          attr_reader :sound_clock

          # Where the Z80 entered each wake and each overflow of the FM chip's second timer, as the
          # emulator logged them, for a game built with the Z80 clock driver (Runtime::ClockDriver);
          # nil for any other. +arrivals+ are Z80WakeOrder::Arrival, +overflows+ the console's clock
          # at each overflow of Timer B, +records_missed+ how many the emulator had no room for.
          # +start+ is what the Z80 kept of its start, for Z80Start (Z80Start::Facts without the
          # clocks of the 68000): the counter's byte, the ticks of its loop, the ticks it loaded,
          # the cycles its looks at the timer's flag added up to and the cycles it kept for the
          # first overflow's fall past the wake's moment.
          # +entries+ are the entries of the sound log the Z80 made itself, in the interpreter's
          # words (a game built with Runtime::ClockDriver's log), each beside the arrival
          # (:log_entry) that says when.
          Z80Log = Data.define(:arrivals, :overflows, :records_missed, :start, :batches, :entries) do
            def initialize(arrivals:, overflows:, records_missed:, start: nil, batches: [], entries: []) = super

            def wakes = arrivals.count { |arrival| arrival.kind == :wake }

            # The clock the timer's load ended at: the arrival after it less the instructions
            # between.
            def timer_loaded_at
              arrival = arrivals.find { |each| each.kind == :timer_loaded } or return nil
              arrival.cycle - (Runtime::ClockDriver::Z80_CHIP_WRITE_RETURN * Runtime::ClockDriver::CYCLES_A_TSTATE)
            end
          end

          Z80Start = Data.define(:counter_byte, :loop_ticks, :first_ticks, :waited, :first_remainder)

          # A batch of requests the 68000 put in the Z80's ring: the number of the blank that ends
          # the pass it is of (+tag+, from the ring itself) and the console's clock when the 68000
          # had put it there (+put_in+).
          Z80Batch = Data.define(:tag, :put_in)

          # One recording the Z80 played, from the wake that started it to the way it ended: +wake+
          # is the number of the wake that started it and +wake_cycle+ the clock that wake was
          # entered at (the chip's clock counts the recording from there), +begun_at+ the place of
          # its start among the arrivals. +ended+ is :ran_out (its last byte was played), :stopped
          # (a rest or the song's stop), :restarted (a note began it again) or nil; the end's wake,
          # clock and place among the arrivals follow. +glides+ are the glides that found it
          # sounding, each as [the clock of the wake it was made in, its place among the arrivals].
          # How many sample ticks before the count from the begin a recording's end can be marked,
          # measured: the tests' ends fall at or after it (#z80_recording_end_difference).
          EARLIEST_END_TICKS = 0

          RecordingPlay = Data.define(:wake, :wake_cycle, :begun_at, :ended, :end_wake, :end_cycle, :end_index, :glides)

          # The Z80's log so far (Z80Log), or nil where the game has no Z80 clock.
          def z80_log
            return unless @z80_driver

            start = @z80_start
            # The first run-out is the throw-away tick that lines the Z80 up with the chip (see
            # ClockDriver): no wake is its.
            Z80Log.new(arrivals: @z80_arrivals, overflows: @timer_overflows.drop(1), records_missed: @z80_records_missed, start: start,
                       batches: z80_batches, entries: in_interpreter_words(@z80_entries))
          end

          # The batches the 68000 put in the ring, oldest first. The ring says which blank each is
          # of (a byte that comes round, made whole here as the blanks go on) and the 68000's
          # arrivals at the two places that finish a batch say when. A batch left out for want of
          # room is in neither.
          def z80_batches
            put_ins = @sound_clock&.arrivals&.select { |arrival| arrival.kind == :batch_put_in }&.map(&:cycle) || []
            round = 0
            before = 0
            @z80_batch_tags.zip(put_ins).filter_map do |tag, put_in|
              next unless put_in

              round += 256 if tag < before
              before = tag
              Z80Batch.new(tag: round + tag, put_in: put_in)
            end
          end

          # Every entry the cartridge logged, in the interpreter's words, each with the console's
          # clock as it was logged (SoundClock#entry_cycles): [entry, clock]. Empty where
          # #sound_clock is nil.
          def sound_entries_made
            return [] unless @sound_clock
            return z80_entries_made if z80_plays?

            entries = in_interpreter_words(audio_as_logged)
            entries.zip(@sound_clock.entry_cycles).reject { |_, clock| clock.nil? }
          end

          # The recording sounding as the run ended (Reference#active_samples): the cartridge's own
          # count (Runtime::Recordings), at most the one a Genesis plays.
          def active_samples = (@sounding || []) + (@chiming || [])

          # The plays of the sounds the FM chip makes (IR::ChipSounds) sounding at the moment of
          # +frame+, one for each voice in order: as the pass's wait ended
          # (Runtime::ChipSounds::KEPT_BY_PASS), or as it is now for the moment the run ended.
          private def chiming_at(frame)
            plays = @built_for && IR::ChipSounds.of(@built_for, Console::GENESIS)
            return [] unless plays

            voices = plays.channels.size
            numbers = Array.new(voices) do |position|
              if frame == :end
                half(runtime_place(Runtime::ChipSounds::HEARD) + (2 * position)).zero? ? 0 : half(runtime_place(Runtime::ChipSounds::NAME) + (2 * position))
              else
                slot = frame % Runtime::Frame::STEPS_KEPT
                half(runtime_place(Runtime::ChipSounds::KEPT_BY_PASS) + (2 * ((slot * voices) + position)))
              end
            end
            numbers.reject(&:zero?).map { |number| plays.sounds.keys.fetch(number - 1) }
          end

          # A Genesis plays a recording all or nothing, so one sounding is at full
          # (Reference#level_of).
          def level_of(name) = active_samples.include?(name) ? Audio::Envelope::FULL : nil

          # Whose the recording sounding was as the run ended (Reference#sound_owners): :game for
          # the game's own,
          # [:song, part] for a song's recorded part, [effect, part] for a sound effect's.
          def sound_owners = @owners || []

          # The plays and notes that found the place busy, and whether a song's held it at one of
          # those moments (Reference#sound_drops), as the cartridge counted them.
          def sound_drops
            return Diagnostics::SoundDrops::Reading.new(dropped: 0, music_held: 0, voices: 1) unless @drops

            Diagnostics::SoundDrops::Reading.new(dropped: @drops.first, music_held: @drops.last, voices: 1)
          end

          # +keep_sound+ keeps every sample the console makes, for a test of what they are: a run
          # plays a good deal of them, so only a test that asks for them pays for it.
          def initialize(save: SaveImage.new, keep_sound: false)
            super(save: save)
            @keep_sound = keep_sound
          end

          # The rest of what the interpreter answers, each refused by name.
          refuses :clock_at, :mixed_sound

          # The moments' sound counts, once the run is over and every wake of it is in the Z80's log
          # (#z80_entries_by_moment): a wake before a pass's blank can enter after it, so the count
          # cannot be taken as the pass is found waiting.
          def run(...)
            super.tap do
              flush_queued_chip_reads
              next unless z80_plays?

              # The run ends where pass N + 1 would begin, but the interpreter played N passes: the
              # wakes it has are those before the blank that ends pass N, which its moment counts.
              last_pass = @moments.reverse.find { |moment| moment.frame != :end }&.frame || :end
              passes = @moments.reject { |moment| moment.frame == :end }
              @sounds = passes.empty? ? 0 : z80_entries_by_moment(passes.last.frame)
              @moments = @moments.map do |moment|
                frame = moment.frame == :end ? last_pass : moment.frame
                sounding = z80_recording? ? z80_sounding_at(frame) + @chiming_by_pass.fetch(moment.frame, []) : moment.sounding
                moment.with(sounds: z80_entries_by_moment(frame), sounding: sounding)
              end
              @sounds = @moments.last.sounds
            end
          end

          private

          def kit = Console.for(:genesis)

          # The Genesis's player keeps the interpreter's fields
          # (CartridgeHeadlessRun#song_taken_up).
          def next_song_number = song_taken_up(Runtime::Music)

          def big_endian? = true

          # A game that reads the third, fourth or fifth player is played with a Team Player in the
          # second port, as a person playing it with five would have.
          def power_on
            start_sound_clock
            start_z80_log
            @core.take_sound_writes if queued_fm_writes? && !@sound_clock # starts the log
            program = @rom.built.source_program
            @core.plug_in_team_player(six_buttons: Runtime::Frame.reads_six_buttons?(program)) if Runtime::Frame.reads_team_player?(program)
            set_buttons(@held)
          end

          # The buttons a game names, on the pads': the same names, the second player's on the
          # second pad, and through a Team Player the third's, fourth's and fifth's on its next
          # plugs. A button a Genesis pad lacks is one no cartridge for it can read, so it is not
          # pressed.
          def held_words
            [Runtime::Frame::HELD, *Runtime::Frame::OTHER_CONTROLLERS.map(&:held)]
              .take_while { |name| @places.runtime.key?(name) }.map { |name| half(runtime_place(name)) }
          end

          def set_buttons(buttons)
            Buttons.by_controller(Buttons.held_names(buttons).map(&:to_sym), controllers: Console::GENESIS.controllers)
                   .each_with_index { |held, port| @core.set_buttons(held & PAD_BUTTONS, port: port) }
          end

          # A run of no frames ends as the first pass does, before anything is shown
          # (CartridgeHeadlessRun#end_before_first_picture): the runtime turns the screen on as the
          # first pass is shown.
          def ends_before_first_picture?(frames) = frames.zero?

          # The screen switched off is the video chip's own: its screen bit clear. It then shows
          # only the backdrop colour, which a game can set before its screen comes on, so the
          # picture alone cannot tell.
          def screen_forced_off?
            hardware = Console::GenesisHardware
            (@core.vdp_registers[hardware::REG_MODE2] & hardware::MODE2_SCREEN_ON_BIT).zero?
          end

          # A pass's moment waits for the count of its sounds (#sounds_counted?), but for the moment
          # the run ends on.
          def moment_ready?(pass, frames) = pass > frames || sounds_counted?(pass)

          # How many entries the cartridge's sound log holds now, those read into the log in the
          # interpreter's words, and the chips' registers kept beside the count (#chip_reads); 0 for
          # a game that makes no sound.
          def read_sounds
            return 0 unless sound?
            return read_z80_sounds if z80_plays?

            logged = half(runtime_place(Runtime::Sound::LOGGED))
            read_sound_entries(logged)
            if !inside_interrupt_handler?
              keep_chip_read_once_written(logged)
            elsif @sound_clock
              defer_chip_read
            end
            logged
          end

          # The chips as a wait found them part way through an interrupt, kept to be read where the
          # wake it is in returns (#finish_deferred_chip_read): a driver whose wakes fall at every
          # vertical blank has every wait found there.
          def defer_chip_read
            @deferred_chips = chips_now
            @deferred_from = @sound_clock.arrivals.size
            @deferred_psg_latch = @psg_latch
          end

          # A deferred read finished, once a wake has returned: the chips as the wait found them
          # with each write of +writes+ since, up to the return, beside the entries and wakes there
          # had been by then. +writes+ are the frame's (Core#take_sound_writes, timed).
          def finish_deferred_chip_read(writes)
            return unless @deferred_chips

            since = @sound_clock.arrivals.drop(@deferred_from)
            at = since.index { |arrival| arrival.kind == :wake_returns }
            returned = at && since[at].cycle
            psg, fm = @deferred_chips
            writes.each do |chip, register, value, clock|
              @deferred_psg_latch = ChipWrites.apply_write(psg, fm, @deferred_psg_latch, chip, register, value) unless returned && clock > returned
            end
            return @deferred_from = @sound_clock.arrivals.size unless at

            after = since.drop(at + 1).map(&:kind)
            keep_chip_read(@sound_clock.count(:entry) - after.count(:entry), nil, nil, chips: @deferred_chips,
                                                                                    on_68000: @sound_clock.count(:wake) - after.count(:wake))
            @deferred_chips = nil
          end

          def chips_now = [@core.psg_registers, @core.fm_registers.dup]

          # A read of the chips made as a wait found them, in a game whose writes of the FM chip go
          # through the Z80's queue (every game that plays a recording): the chip holds the writes
          # still waiting there only once the Z80 has made them. Such a read is kept until those
          # writes are seen, in order, in the writes the emulator lists (#finish_queued_chip_reads).
          QueuedChipRead = Data.define(:entries, :chips, :on_68000, :awaited)

          def keep_chip_read_once_written(logged)
            flush_queued_chip_reads
            awaited = queued_fm_writes? ? fm_writes_waiting : []
            return keep_chip_read(logged, nil, nil) if awaited.empty?

            take_sound_writes # those made before now are not the ones awaited
            @queued_reads << QueuedChipRead.new(entries: logged, chips: chips_now, on_68000: wakes_stepped_on_68000, awaited: awaited)
          end

          def queued_fm_writes? = playing_recordings? && !z80_plays?

          # The writes of the FM chip in the Z80's queue not made yet, oldest first, as
          # [register, value], the second part's registers from $100. An entry's first byte is 0 or 2
          # for the chip's part, and above that for a play (Runtime::Recordings::QUEUE).
          def fm_writes_waiting
            queue = Runtime::Recordings
            mailbox = queue::MAILBOX
            read = @core.z80_ram_read8(mailbox + queue::QUEUE_READ)
            count = (@core.z80_ram_read8(mailbox + queue::QUEUE_WRITTEN) - read) % queue::QUEUE_PLACES
            Array.new(count) { |i| queue::QUEUE + ((read + i) % queue::QUEUE_PLACES) }.filter_map do |at|
              part = @core.z80_ram_read8(at)
              next if part >= queue::PLAY_ENTRY

              [@core.z80_ram_read8(at + queue::REGISTER_PAGE) + (part.zero? ? 0 : 0x100), @core.z80_ram_read8(at + queue::VALUE_PAGE)]
            end
          end

          # Each read waiting for the queue given the writes of +writes+ it waits for, and kept once
          # they have all been made.
          def finish_queued_chip_reads(writes)
            writes.each do |chip, register, value, _|
              next unless chip == :fm

              @queued_reads.each do |read|
                next unless read.awaited.first == [register, value]

                read.awaited.shift
                read.chips.last.setbyte(register, value)
              end
            end
            flush_queued_chip_reads if @queued_reads.all? { |read| read.awaited.empty? }
          end

          # The reads still waiting kept with what they have: one whose writes never came holds a
          # register wrongly, and the check says so.
          def flush_queued_chip_reads
            @queued_reads.each { |read| keep_chip_read(read.entries, nil, nil, chips: read.chips, on_68000: read.on_68000) }
            @queued_reads.clear
          end

          # Whether the emulator stopped inside one of the cartridge's interrupt handlers, which a
          # frame's end can do: a wake logs an entry and writes the chips as separate steps, so the
          # log and the chips agree only between them, as they would to a reader of a real console.
          # The game's own code runs with every interrupt let in, the handlers with the interrupt's
          # own level or above.
          def inside_interrupt_handler?
            (@core.registers.fetch(:sr) >> 8).anybits?(0x07)
          end

          def sound? = @places.runtime.key?(Runtime::Sound::LOGGED)

          # Starts the emulator recording the sound's routines (SoundClock) in a game on a driver's
          # timer, and in a game with none what #watch_frame_paced_sound says.
          def start_sound_clock
            return unless sound?
            return watch_frame_paced_sound unless on_timer?

            @sound_clock = SoundClock.new(@places.code)
            @core.watch_arrivals(@sound_clock.addresses)
            @core.take_sound_writes # starts the log
          end

          # With no timer the frames of the sound are watched for two things: where a song slides,
          # each frame of its player, to know how far the slide has got, and where the blank
          # interrupt moves the sound on (Runtime::Frame#emit_blank_tick), each frame it moves, to
          # know which entries of the log it made.
          def watch_frame_paced_sound
            return if z80_plays?

            kinds = {}
            kinds.merge!(SoundClock::FRAME_KINDS) if slides?
            kinds.merge!(SoundClock::BLANK_TICK_KINDS, SoundClock.level_write_kinds(@places.code)) if blank_ticks?
            return if kinds.empty?

            @frame_clock = SoundClock.new(@places.code, kinds)
            @core.watch_arrivals(@frame_clock.addresses)
          end

          def slides? = @places.code.key?("rt_music_slides")

          def blank_ticks? = @places.code.key?("rt_vblank_tick_begins")

          # Whether the Z80 plays this game's songs (Runtime::ClockPlayer), so the sound log is the
          # one it makes and not the 68000's.
          def z80_plays? = !@z80_driver.nil? && @rom.built.code.key?("rt_clock_driver_plays")

          # How many entries the Z80's log holds now, those in +@logged_entries+ (the interpreter's
          # words as the cartridge logged them), and the chips' registers kept beside the count
          # unless the Z80 is part way through a tick (ClockPlayer::TICKING) or the 68000 in an
          # interrupt.
          def read_z80_sounds
            @logged_entries = @z80_entries
            count = @z80_entries.size
            ticking = @core.z80_ram_read8(Runtime::ClockPlayer::TICKING) == 1
            keep_chip_read(count, z80_song_ticks_walked, z80_wakes_stepped) unless ticking || inside_interrupt_handler?
            count
          end

          def keep_chip_read(entries, song_ticks, wakes, chips: chips_now, on_68000: (wakes_stepped_on_68000 unless wakes))
            @chip_reads << [entries, chips]
            @song_ticks_at_chip_reads << song_ticks
            @wakes_at_chip_reads << wakes
            @wakes_68000_at_chip_reads << on_68000
          end

          # The wakes the 68000 has played: its timer's, or nil where it is part way through one
          # (the wait plays wakes outside the interrupts), or else the frames its player has run.
          # Nil where neither is watched.
          def wakes_stepped_on_68000
            return (@frame_clock&.count(:wake) if slides?) unless @sound_clock

            @sound_clock.count(:wake) if @sound_clock.count(:wake) == @sound_clock.count(:wake_returns)
          end

          def z80_song_ticks_walked = @z80_arrivals.count { |arrival| arrival.kind == :song_tick }

          # The wakes the Z80 has finished stepping its song through (the end of :song_tick).
          def z80_wakes_stepped = @z80_arrivals.count { |arrival| arrival.kind == :wake_stepped }

          # The wake a slide struck by each entry of the sound log counts from, in order, among the
          # Z80's, the 68000's timer's, or the frames its player has run: the wake that made the
          # entry, or the next one for an entry made between two wakes, as a `now: true` call
          # makes (Runtime::Music, rt_music_play_now).
          def wakes_begun_at_entries
            return z80_wakes_started_at_entries if z80_plays?

            clock = @sound_clock || (@frame_clock if slides?) or return []
            wakes = 0
            inside = false
            clock.arrivals.each_with_object([]) do |arrival, counted_from|
              case arrival.kind
              when :wake then wakes, inside = wakes + 1, true
              when :wake_returns then inside = false
              when :entry then counted_from << (inside ? wakes : wakes + 1)
              end
            end
          end

          # The number of wakes the Z80 had begun stepping its song through when it made each entry
          # of its sound log, in order.
          def z80_wakes_started_at_entries
            wakes = 0
            @z80_arrivals.each_with_object([]) do |arrival, begun|
              wakes += 1 if arrival.kind == :wake_started
              begun << wakes if arrival.kind == :log_entry
            end
          end

          # The number of song ticks the Z80 had begun when it made each entry of its sound log, in
          # order (the tick a note struck in is the one its fall counts from).
          def z80_song_ticks_at_entries
            ticks = 0
            @z80_arrivals.each_with_object([]) do |arrival, begun|
              ticks += 1 if arrival.kind == :song_tick
              begun << ticks if arrival.kind == :log_entry
            end
          end

          # The recording the Z80 sounds at the moment of pass +frame+ (the blank that ends it), as
          # a list. A recording begins at the moment of the wake that starts it (the moment its log
          # entry is counted at, #z80_moment_of_wake) and a rest or the song's stop ends it at the
          # moment of the wake that makes it; one that plays out its last byte ends where the
          # Z80 made that mark on the chip's own clock, so a recording that never ends, or ends a
          # pass early or late, reads as it did.
          def z80_sounding_at(frame)
            play = z80_recording_playing_at(frame) or return []

            [z80_recording_row(play).name]
          end

          # The play the Z80 is sounding at pass +frame+'s blank, or nil for none.
          def z80_recording_playing_at(frame)
            pass = z80_pass_of(frame)
            play = z80_recording_plays.reverse.find { |began| z80_moment_of_wake(began.wake) <= pass } or return
            heard = case play.ended
                    when nil then true
                    when :ran_out then play.end_cycle > z80_blank_cycle(pass)
                    else pass < z80_moment_of_wake(play.end_wake)
                    end
            play if heard
          end

          # Whether the recording sounding at pass +frame+ is one whose last byte, by the chip's
          # clock from the wake that began it, comes before the blank that ends the next pass: the
          # one place the Z80 and the interpreter may differ
          # (CheckedRun#moments_with_mixer_end_allowed). A rest or the song's stop can end it
          # sooner. A recording that never ends is not one. Where the Z80 plays it out, how late is
          # held by #z80_recording_end_difference.
          def recording_runs_out_within_next_pass?(frame)
            play = z80_recording_playing_at(frame) or return false
            next_blank = @sound_clock.blank_cycles[z80_pass_of(frame)] or return false
            return false if play.ended.nil?

            z80_recording_played_out(play) <= next_blank
          end

          # The console's clock a sample of a recording takes: the first timer's tick.
          def z80_sample_tick_cycles = TimerBSchedule::TICK_CYCLES / Runtime::ClockRecordings::SAMPLES_A_TICK

          # Whether the recording sounding at pass +frame+ began in that pass.
          def recording_begins_at?(frame)
            play = z80_recording_playing_at(frame)
            !play.nil? && z80_moment_of_wake(play.wake) == z80_pass_of(frame)
          end

          def z80_pass_of(frame) = frame == :end ? @sound_clock.blank_cycles.size : frame

          # The console's clock at the blank that ends pass +pass+.
          def z80_blank_cycle(pass)
            blanks = @sound_clock.blank_cycles
            blanks[pass - 1] || blanks.last
          end

          # The pass a wake's entries are counted at: the first whose blank the wake's moment on the
          # plan comes before (#z80_entries_by_moment).
          def z80_moment_of_wake(number)
            plan = Runtime::Wakes.plan_of(@rom.built.source_program)
            ((plan.first + ((number - 1) * plan.wake)) / Runtime::Wakes.lines_a_frame).floor + 2
          end

          # Every recording the Z80 began, in order, each with how it ended: read from where the Z80
          # arrived at the start of a play, at the mark that a recording has run out, and at a rest
          # or the song's stop, and the wake each came in.
          def z80_recording_plays
            @z80_recording_plays ||= begin
              wakes = 0
              wake_cycle = 0
              @z80_arrivals.each_with_index.with_object([]) do |(arrival, index), plays|
                case arrival.kind
                when :wake
                  wakes += 1
                  wake_cycle = arrival.cycle
                when :recording_begun
                  plays[-1] = ended_play(plays.last, :restarted, wakes, arrival.cycle, index) if plays.last&.ended.nil? && plays.any?
                  plays << RecordingPlay.new(wake: wakes, wake_cycle: wake_cycle, begun_at: index, ended: nil, end_wake: nil, end_cycle: nil, end_index: nil, glides: [])
                when :recording_glided
                  plays[-1] = plays.last.with(glides: [*plays.last.glides, [wake_cycle, index]]) if plays.any? && plays.last.ended.nil?
                when :recording_stopped, :recording_ran_out
                  next unless plays.any? && plays.last.ended.nil?

                  plays[-1] = ended_play(plays.last, arrival.kind == :recording_ran_out ? :ran_out : :stopped, wakes, arrival.cycle, index)
                end
              end
            end
          end

          # Where the Z80 made a recording's end on the chip's own clock, held against the length
          # of the recording: the first of those that is wrong in words, or nil.
          #
          # The reader is at the recording's place by the chip's clock at every wake (a wake pays
          # what the one before it covered), so a recording that began as a wake was entered has
          # played its last byte a tick of the sample clock for each sample on, and marks itself
          # played out the tick after. That is never earlier. It is later by what has not been paid
          # yet where the wake after it has not come: the time of the wake last entered before the
          # end, the tick that wake's own write to the chip's timers can lose, and the tick or two
          # the 68000 costs each frame in stopping the Z80 for the controllers. And a wake entered
          # while the end is due pays what is left and returns before the mark is made.
          def z80_recording_end_difference
            return unless z80_recording?

            tick = z80_sample_tick_cycles
            blanks = @sound_clock.blank_cycles
            wakes = z80_wakes_made
            z80_recording_plays.each do |play|
              next unless play.ended == :ran_out

              row = z80_recording_row(play)
              name = row.name
              whole = z80_recording_played_out(play)
              begun = whole + z80_recording_begun_after(play)
              played_out = whole + z80_recording_begin_wake_length(play, wakes)
              last_entered, last_returned = wakes.reverse.find { |entered, _| entered <= played_out }
              stops = blanks.count { |blank| blank > last_entered && blank <= play.end_cycle }
              still_running = [last_returned - played_out, 0].max
              latest = played_out + tick + still_running + tick + (stops * STOP_FOR_PADS_TICKS * tick)
              wakes.each do |entered, returned|
                latest = [latest, returned + (2 * tick)].max if entered > played_out && entered <= latest
              end
              # Earliest: the whole count from where the begin note was written in its wake, less
              # the most the ends measured fall short of it (the reader is placed by the chip's
              # clock at each wake, so it can lead by a few ticks, never by the begin wake's
              # length).
              # Latest: the sample clock sounds from the end of the begin wake.
              next if play.end_cycle.between?(begun - (EARLIEST_END_TICKS * tick), latest)

              ticks = ->(cycles) { ((cycles - play.wake_cycle) / tick.to_f).round(1) }
              return "the Z80 marked #{name.inspect} as played out #{ticks.(play.end_cycle)} sample ticks after the wake that began it, " \
                     "where its #{z80_recording_length(name)} samples, read #{row.step} 65536ths of one a tick, end between #{ticks.(begun)} and #{ticks.(latest)}"
            end
            nil
          end

          # How long after the wake that began +play+ was entered the recording was begun: the
          # part's note that starts it is written part way through the wake.
          def z80_recording_begun_after(play)
            @z80_arrivals.fetch(play.begun_at).cycle - play.wake_cycle
          end

          # How long the wake that began +play+ ran: the sample clock sounds from its end.
          def z80_recording_begin_wake_length(play, wakes)
            _, returned = wakes.find { |entered, _| entered == play.wake_cycle }
            returned ? returned - play.wake_cycle : 0
          end

          # The Z80's memory against its arrivals, at every read made between wakes: it names a
          # recording (PLAYING_ROW) just while a play is begun and not ended. A Z80 that reaches the
          # mark that a recording has run out and leaves it named, or names one it never began,
          # is told here, in words, or nil.
          def z80_recording_row_difference
            return unless z80_recording?

            plays = z80_recording_plays
            @z80_row_reads.each do |arrivals_read, names|
              open = plays.any? { |play| play.begun_at < arrivals_read && (play.end_index.nil? || play.end_index >= arrivals_read) }
              next if open == names.any?

              return "the Z80's memory #{names.any? ? "names #{names.first.name.inspect} as sounding" : 'names no recording'} " \
                     "where its arrivals say a recording is #{open ? 'still playing' : 'not playing'}"
            end
            nil
          end

          # The most sample ticks the 68000's stop of the Z80 for the controllers can cost once a
          # frame: it holds the Z80 for about 560 T-states, a little over two ticks, which loses
          # the tick it spans and the one beside it.
          STOP_FOR_PADS_TICKS = 3

          # The ticks of the sample clock a recording read at +row+'s step takes to play out: its
          # last byte is played when the reader's place is past it, a tick for each step.
          def z80_recording_ticks(row) = ((z80_recording_length(row.name) * 65_536) + row.step - 1) / row.step

          # The console's clock a recording's last byte has its tick at, by the chip's clock from
          # the wake that began it. A glide changes the step at the wake it was made in: the
          # reader's place there is the ticks of the chip's sample clock since the last change
          # times the step then, and the rest is read at the glide's step (#z80_glide_step).
          def z80_recording_played_out(play)
            row = z80_recording_row(play)
            return play.wake_cycle + (z80_recording_ticks(row) * z80_sample_tick_cycles) if play.glides.empty?

            from = play.wake_cycle
            step = z80_play_step(play, row)
            position = 0
            play.glides.each do |wake_cycle, index|
              position += z80_sample_ticks_between(from, wake_cycle) * step
              from = wake_cycle
              # A glide with no note logged in its wake keeps the step it had:
              # #z80_glide_difference tells it.
              step = z80_glide_step(row.name, index) || step
            end
            from + (((((z80_recording_length(row.name) * 65_536) - position) + step - 1) / step) * z80_sample_tick_cycles)
          end

          # The step the play began at: its row's (the first read of the Z80's memory,
          # #z80_recording_row).
          def z80_play_step(_play, row) = row.step

          # The ticks of the sample clock (Timer A's overflows) between the wake entered at +from+
          # and
          # the one entered at +to+: each wake is entered just after the overflow of Timer B that is
          # nearest to it, and the chip counts four of those ticks for each tick of Timer B.
          def z80_sample_ticks_between(from, to)
            over = ->(entered) { @timer_overflows.min_by { |clock| (clock - entered).abs } }
            first = over.(from)
            last = over.(to)
            @timer_a_overflows.count { |clock| clock > first && clock <= last }
          end

          # The step a glide of the Z80's went on at, from the song table: the glide's own note is
          # the
          # next entry the Z80 logged in the same wake as the glide (#z80_glide_difference holds
          # that), whose pitch the table's step for the recording is worked out for. Nil where the
          # wake
          # logged none.
          def z80_glide_step(name, arrival_index)
            frequency = z80_glide_note(arrival_index)&.last or return
            Z80SongTable.new(@places.source_program).step_of(name, frequency)
          end

          # The interpreter's entry [:note, song, pitch] for the glide that arrived at
          # +arrival_index+: the first note the Z80 logged after it in its wake that is of a pitch
          # some glide of the game's songs has. Nil where there is none.
          def z80_glide_note(arrival_index)
            logged = @z80_arrivals.first(arrival_index).count { |arrival| arrival.kind == :log_entry }
            words = in_interpreter_words(@z80_entries)
            entries = []
            @z80_arrivals.drop(arrival_index).each do |arrival|
              break if arrival.kind == :wake

              entries << words[logged + entries.size] if arrival.kind == :log_entry
            end
            pitches = glide_pitches
            entries.compact.find { |entry| entry.first == :note && pitches.include?(entry.last) }
          end

          # The pitches the game's songs glide to.
          def glide_pitches
            @glide_pitches ||= @places.source_program.walk.select { |node| node.kind == :song }.flat_map do |song|
              song.voices.flat_map { |part| part.events.select { |event| IR::Tunes.glides?(event) }.map { |event| event[1] } }
            end.uniq
          end

          # Each glide the Z80 made, held to the wake that logged the glide's note: the log entry is
          # pinned to its wake (wake_moments_difference), so a step taken in another wake is the
          # glide a wake early or late. A glide with no such entry is told in words, or nil.
          def z80_glide_difference
            return unless z80_recording? && @rom.built.code.key?("rt_clock_driver_glides")

            z80_recording_plays.each do |play|
              play.glides.each do |_wake_cycle, index|
                next if z80_glide_note(index)

                return "the Z80 took a glided note's step in a wake that logged no note for the glide"
              end
            end
            nil
          end

          # The samples a recording has.
          def z80_recording_length(name)
            declared = @places.source_program.walk.find { |node| node.kind == :sample && node.name == name }
            Assets::Sample.of(declared).length
          end

          # Each wake the Z80 entered, as [the clock it was entered at, the clock it returned at].
          def z80_wakes_made
            @z80_arrivals.each_with_object([]) do |arrival, wakes|
              case arrival.kind
              when :wake then wakes << [arrival.cycle, nil]
              when :wake_returns then wakes.last[1] = arrival.cycle if wakes.any? && wakes.last[1].nil?
              end
            end.select(&:last)
          end

          def ended_play(play, how, wake, cycle, index) = play.with(ended: how, end_wake: wake, end_cycle: cycle, end_index: index)

          # Which recording a play is of: the one the Z80's memory named (PLAYING_ROW) at the first
          # read made between wakes while the play was sounding. A play too short to be read between
          # two wakes is the one recording the game's songs play, where they play only one.
          def z80_recording_row(play)
            # A read after the play's first glide names the glide's row, not the note's.
            first_glide = play.glides.first&.last
            reads = @z80_row_reads.select do |arrivals_read, names|
              names.any? && arrivals_read > play.begun_at && (play.end_index.nil? || arrivals_read <= play.end_index) && (first_glide.nil? || arrivals_read <= first_glide)
            end
            return reads.first.last.first if reads.any?

            known = recording_rows_by_place.values.uniq
            return known.first if known.one?

            raise CannotAnswer, "no read of the Z80's memory saw which recording a play of the songs' sounded, and they play #{known.size}"
          end

          # How many entries the Z80 made that the interpreter holds as the blank that ends pass
          # +frame+ comes (or, for the moment the run ended on, as its last blank comes): those of a
          # wake whose moment on the plan is at or before the blank, however late the Z80 entered
          # it (how late is held apart, by Z80WakeOrder), and those of a request in a batch of that
          # blank or before it, which the 68000 logs where it applies its queue at the blank. A
          # wake exactly on the blank is in the pass that ends there, as it is in the interpreter
          # (IR::SoundTimeline#wakes_through). Pass n ends at the n-th blank the wakes' clock
          # counts, and the plan's moments are lines from the first of them.
          def z80_entries_by_moment(frame)
            blanks = @sound_clock&.blank_cycles or return @z80_entries.size
            pass = frame == :end ? blanks.size : frame
            plan = Runtime::Wakes.plan_of(@rom.built.source_program)
            blank_lines = (pass - 1) * Runtime::Wakes.lines_a_frame
            z80_entry_origins.count do |kind, number, _clock|
              kind == :wake ? plan.first + ((number - 1) * plan.wake) <= blank_lines : number <= pass
            end
          end

          # Where each entry of the Z80's log came from, in order: [:wake, the number of the wake it
          # was made in, the clock it was made at] or [:batch, the number of the blank its request
          # is of, the clock of that blank, where the 68000 logs such a request].
          def z80_entry_origins
            batches = z80_batches
            blanks = @sound_clock.blank_cycles
            pending = []
            origins = []
            taken = 0
            wakes = 0
            @z80_arrivals.each do |arrival|
              case arrival.kind
              when :wake then wakes += 1
              when :log_entry then pending << [arrival.cycle, wakes]
              when :batch_taken
                tag = batches[taken]&.tag || 0
                taken += 1
                origins.concat(pending.map do |cycle, wake|
                  origin_of_batch_entry(tag, blanks[tag - 1] || cycle, wake, cycle, origins.size)
                end)
                pending.clear
              when :wake_returns
                origins.concat(pending.map { |cycle, _wake| [:wake, wakes, cycle] })
                pending.clear
              end
            end
            origins.concat(pending.map { |cycle, _wake| [:wake, wakes, cycle] })
          end

          # The origin of entry number +index+ of the Z80's log, which came with a batch of requests
          # (+tag+, whose blank is at +blank_cycle+). The play or stop of a recording is logged by
          # the wake that takes the request and starts the recording, which the interpreter times
          # at that wake (Reference::SoundProgram, :recording), so it is that wake's (+wake+, at
          # +cycle+); any other request's entry is its blank's.
          def origin_of_batch_entry(tag, blank_cycle, wake, cycle, index)
            recording = %i[sample stop_sample].include?(in_interpreter_words([@z80_entries.fetch(index)]).first.first)
            recording ? [:wake, wake, cycle] : [:batch, tag, blank_cycle]
          end

          # Every entry of the Z80's log, in the interpreter's words, with the console's clock it is
          # held at (#z80_entry_origins).
          def z80_entries_made = in_interpreter_words(@z80_entries).zip(z80_entry_origins.map(&:last))

          # Starts the emulator logging where the Z80 enters its wakes and when the timer runs out,
          # in a game built with the Z80 clock driver.
          def start_z80_log
            return unless @rom.built.code.key?("rt_clock_driver_line_seen")

            @z80_driver = Runtime::ClockDriver.built_like(@rom.built.code) { Runtime::ClockDriver.program(Runtime::Wakes.plan_of(@rom.built.source_program)) }
            @z80_kinds = { @z80_driver.address_of(:wake_entry) => :wake, @z80_driver.address_of(:wake_return) => :wake_returns,
                           @z80_driver.address_of(:batch_taken) => :batch_taken,
                           @z80_driver.address_of(:timer_started) => :timer_loaded }
            @z80_kinds[@z80_driver.address_of(:log_made)] = :log_entry if @rom.built.code.key?("rt_clock_driver_logs")
            @z80_kinds[@z80_driver.address_of(:song_frame)] = :song_tick if z80_plays?
            @z80_kinds[@z80_driver.address_of(:song_tick)] = :wake_started if z80_plays?
            @z80_kinds[@z80_driver.address_of(:switch_do)] = :song_request if z80_plays?
            @z80_kinds[@z80_driver.address_of(:song_tick_over)] = :wake_stepped if z80_plays?
            if @rom.built.code.key?("rt_clock_driver_recordings")
              @z80_kinds[@z80_driver.address_of(:recording_begin)] = :recording_begun
              @z80_kinds[@z80_driver.address_of(:recording_stop)] = :recording_stopped
              @z80_kinds[@z80_driver.address_of(Runtime::ClockRecordings::LABEL_RAN_OUT)] = :recording_ran_out
              @z80_kinds[@z80_driver.address_of(Runtime::ClockRecordings::LABEL_GLIDED)] = :recording_glided if @rom.built.code.key?("rt_clock_driver_glides")
            end
            @core.watch_z80_arrivals(@z80_kinds.keys)
            @core.take_timer_overflows # starts the log
          end

          # What the emulator logged of the Z80 and the timer since the last frame, added to the
          # log.
          def read_z80_log
            return unless @z80_driver

            dropped, arrivals = @core.take_z80_arrivals
            overflows_dropped, overflows = @core.take_timer_overflows
            @z80_records_missed += dropped + overflows_dropped
            @z80_arrivals.concat(arrivals.map { |address, cycle| Z80WakeOrder::Arrival.new(@z80_kinds.fetch(address), cycle) })
            @timer_overflows.concat(overflows.select { |timer, _| timer == :b }.map(&:last))
            @timer_a_overflows.concat(overflows.select { |timer, _| timer == :a }.map(&:last))
            keep_z80_start
            keep_batch_tags
            keep_z80_entries
          end

          # The entries the Z80 has made in its own sound log since the last frame, read from its
          # ring as the interpreter's entries. The ring holds
          # Runtime::ClockDriver::SOUND_LOG_ENTRIES, so a frame that makes more cannot be read.
          def keep_z80_entries
            return unless @rom.built.code.key?("rt_clock_driver_logs")

            driver = Runtime::ClockDriver
            # The recording sounding is read at every moment between wakes: one part way through a
            # wake has made some of its entries and not yet the note's play, or the other way about.
            @z80_row_reads << [@z80_arrivals.size, z80_recordings_sounding] if z80_recording? && @core.z80_ram_read8(Runtime::ClockPlayer::TICKING).zero?
            made = @core.z80_ram_read8(driver::SOUND_LOGGED) | (@core.z80_ram_read8(driver::SOUND_LOGGED + 1) << 8)
            if made - @z80_entries.size > driver::SOUND_LOG_ENTRIES
              raise CannotAnswer, "the Z80 logged more than #{driver::SOUND_LOG_ENTRIES} sounds in one frame, more than its sound log holds"
            end

            (@z80_entries.size...made).each do |count|
              at = driver::SOUND_LOG + ((count % driver::SOUND_LOG_ENTRIES) * 2)
              number = @core.z80_ram_read8(at) | (@core.z80_ram_read8(at + 1) << 8)
              @z80_entries << @places.sound_entries.fetch(number & ~Runtime::Wakes::DIRECT_BIT)
            end
          end

          # A pass whose requests did not fit the ring was dropped whole by the 68000 and counted
          # (Runtime::ClockDriver::LOST), which loses its sound where the Z80 plays it. A build
          # refuses the games it can see do that (SoundRequestsPerPass); this stops a run that finds
          # it anyway, so no sound is lost without a word.
          def refuse_lost_requests!
            return unless @rom.built.code.key?("rt_clock_driver_plays")

            lost = @core.z80_ram_read8(Runtime::ClockDriver::LOST)
            return if lost.zero?

            raise LoweringError, "The sound requests of #{lost} pass#{'es' if lost > 1} did not fit in the sound processor's ring, " \
                                 "and were lost. To fix this, ask for fewer sounds in one pass."
          end

          # The tag of each batch the 68000 has put in the Z80's ring since the last frame, read
          # from the ring itself: a batch is its tag, the number of commands and the commands.
          def keep_batch_tags
            refuse_lost_requests!
            head = @core.z80_ram_read8(Runtime::ClockDriver::HEAD)
            ring = ->(place) { @core.z80_ram_read8(Runtime::ClockDriver::RING + (place & 0xFF)) }
            while @z80_ring_read != head
              @z80_batch_tags << ring.(@z80_ring_read)
              count = ring.(@z80_ring_read + 1)
              @z80_ring_read = (@z80_ring_read + 2 + (count * Runtime::ClockDriver::COMMAND_BYTES)) & 0xFF
            end
          end

          # What the Z80 kept of its start in its own memory, read while the console is still open
          # (Z80Log#start).
          def keep_z80_start
            mailbox = ->(place) { @core.z80_ram_read8(place) }
            two_bytes = ->(place) { mailbox.(place) | (mailbox.(place + 1) << 8) }
            frame_ticks = Runtime::ClockDriver.frame_and_start_delay.divmod(TimerBSchedule::TICK_CYCLES).first
            @z80_start = Z80Start.new(counter_byte: mailbox.(Runtime::ClockDriver::LINES),
                                      loop_ticks: mailbox.(Runtime::ClockDriver::ELAPSED) - frame_ticks,
                                      first_ticks: mailbox.(Runtime::ClockDriver::FIRST_TICKS),
                                      waited: two_bytes.(Runtime::ClockDriver::FIRST_WAITED),
                                      first_remainder: two_bytes.(Runtime::ClockDriver::FIRST_REMAINDER))
          end

          # How many entries the sound log held as pass +pass+'s wait ended.
          def logged_by_pass(pass) = half(logged_slot(pass) + 2)

          # Whether the cartridge has kept that count for +pass+ yet: its slot carries the pass's
          # number. True for a game that makes no sound.
          def sounds_counted?(pass)
            return true if z80_plays?

            !sound? || half(logged_slot(pass)) == (pass & 0xFFFF)
          end

          def logged_slot(pass)
            runtime_place(Runtime::Sound::LOGGED_BY_PASS) + ((pass % Runtime::Frame::STEPS_KEPT) * Runtime::Sound::LOGGED_SLOT_BYTES)
          end

          # The cartridge's sound log read into the interpreter's words as far as +logged+ entries.
          def read_sound_entries(logged)
            return if z80_plays?

            if logged - @logged_entries.size > Runtime::Sound::LOG_LENGTH
              raise CannotAnswer, "the Genesis cartridge logged more than #{Runtime::Sound::LOG_LENGTH} sounds in one pass, " \
                                  "more than its sound log holds"
            end

            ring = runtime_place(Runtime::Sound::LOG)
            shifted = runtime_place(Runtime::Sound::LOG_SHIFT) if @places.runtime.key?(Runtime::Sound::LOG_SHIFT)
            (@logged_entries.size...logged).each do |count|
              at = (count % Runtime::Sound::LOG_LENGTH) * 2
              number = half(ring + at)
              @direct_entries << count if number.anybits?(Runtime::Wakes::DIRECT_BIT) && on_timer?
              entry = @places.sound_entries.fetch(on_timer? ? number & ~Runtime::Wakes::DIRECT_BIT : number)
              @logged_entries << (shifted ? with_fall_shifted(entry, half(shifted + at)) : entry)
            end
          end

          # +entry+ as logged under +shift+ (a signed word): a voice entry's fall has its first drop
          # that many 256ths of a frame later, as the music moves it on a later time round of a song
          # that keeps the fraction of its loop.
          def with_fall_shifted(entry, shift)
            fall = entry.first == :voice ? entry[ChipWrites::FALL_OF_VOICE_ENTRY] : nil
            return entry unless fall.is_a?(Audio::NoteFall) && fall.steps.positive?

            moved = entry.dup
            moved[ChipWrites::FALL_OF_VOICE_ENTRY] = fall.with(after: fall.after + (shift >= 0x8000 ? shift - 0x10000 : shift))
            moved
          end

          def in_interpreter_words(entries) = entries.map { |entry| Music.interpreter_entry(entry) }

          # Whether the Z80 plays recordings the game starts itself (`play_sample`), taken as
          # requests (Runtime::ClockRecordings#emit_own_plays).
          def z80_plays_samples? = z80_plays? && @rom.built.code.key?("rt_clock_driver_samples")

          # Whether the Z80 plays the game's recorded song parts (Runtime::ClockRecordings).
          def z80_recording? = z80_plays? && @rom.built.code.key?("rt_clock_driver_recordings")

          # The recording the Z80 is sounding now, as a list: its row's place is kept in its memory
          # (ClockRecordings::PLAYING_ROW). A Genesis sounds one at a time.
          def z80_recordings_sounding
            row = @core.z80_ram_read8(Runtime::ClockRecordings::PLAYING_ROW) | (@core.z80_ram_read8(Runtime::ClockRecordings::PLAYING_ROW + 1) << 8)
            return [] if row.zero?

            [recording_rows_by_place.fetch(row)]
          end

          # The recording and the step each row of the songs' table is for, kept: the cartridge was
          # built with that table.
          def recording_rows_by_place = (@recording_rows_by_place ||= Z80SongTable.new(@places.source_program).recording_rows_by_place)

          def playing_recordings? = @places.runtime.key?(Runtime::Recordings::PLACE)

          def place_of_recording = runtime_place(Runtime::Recordings::PLACE)

          # The recording the place held at the moment of +frame+, as a list: as the pass's wait
          # ended (Runtime::Recordings::KEPT_BY_PASS), the interpreter's mix at that frame boundary,
          # or as it is now for the moment the run ended. None for a game that plays none.
          def recordings_at(frame)
            return [] if z80_recording?
            return [] unless playing_recordings?

            number = if frame == :end
                       run_end_place.recording
                     else
                       half(runtime_place(Runtime::Recordings::KEPT_BY_PASS) + ((frame % Runtime::Frame::STEPS_KEPT) * 2))
                     end
            number.zero? ? [] : [@places.recording_names.fetch(number - 1)]
          end

          # The recording the place holds as the run ends (RunEndPlaces).
          def run_end_place = merge_run_end_places([place_now], @place_at_halt && [@place_at_halt]).first

          def place_now
            PlaceState.new(recording: half(place_of_recording + Runtime::Recordings::HELD),
                           owner: half(place_of_recording + Runtime::Recordings::OWNER))
          end

          # Whose the recording +place+ holds is, in the interpreter's words (#sound_owners).
          def owners_of(place)
            return [] if place.recording.zero?

            owner = place.owner
            if owner.zero? then [:game]
            elsif owner < Runtime::Recordings::EFFECT_OWNER then [[:song, owner - 1]]
            else [[@places.sound_voicing.effects.fetch((owner >> 8) - 1), (owner & 0xFF) - 1]]
            end
          end

          # The buttons are the ones held from power-on for the first emulated frame, which is where
          # the cartridge reads them (Runtime::Boot), and from the second on each frame's own,
          # decided before the frame is played. The frames the runtime counts (Frame::FRAMES) start
          # as the screen comes on, a few emulated frames in, with the frame whose interrupt
          # switches it on as the first: every frame before it is the first's, and the interrupts of
          # those read the buttons the script gave for it.
          def start_run(_program)
            @sound_clock = nil
            @frame_clock = nil
            @z80_driver = nil
            @z80_arrivals = []
            @z80_batch_tags = []
            @z80_entries = []
            @z80_row_reads = []
            @z80_recording_plays = nil
            @z80_ring_read = 0
            @timer_overflows = []
            @timer_a_overflows = []
            @z80_records_missed = 0
            @setting_up = nil
            @frames_played = 0
            @deciding = true
            @logged_entries = []
            @chip_entries = nil
            @direct_entries = Set.new
            @unheard_entries_dropped = 0
            @sounds = 0
            @place_at_halt = nil
            @owners = nil
            @played_on = false
            @end_chip_read = nil
            @chiming = []
            @chiming_by_pass = {}
            @audio = []
            @audio_handed = 0
            @chip_reads = []
            @song_ticks_at_chip_reads = []
            @wakes_at_chip_reads = []
            @wakes_68000_at_chip_reads = []
            @psg_latch = 0 # the square chip's register its last byte with one went to
            @deferred_chips = nil
            @queued_reads = []
            @loudest_each_frame = []
            @sound_made = []
          end

          def next_screen_frame = screen_on? ? super : 1

          # The count is written as the screen comes on for the first pass, which may be after the
          # game was found waiting at that pass's end, so it is read again at every moment.
          def read_setting_up
            @setting_up = half(runtime_place(Runtime::Frame::SETTING_UP)) if @places.runtime.key?(Runtime::Frame::SETTING_UP)
          end

          # The moment of +frame+ — a pass's number, or :end for the moment the run ended on.
          # +sounds+ is how many entries the sound log held as the game was found waiting
          # (#read_sounds). A pass's sounds include its frame boundary's music, which the cartridge
          # plays where the wait ends, after the game was found waiting, so a pass's moment takes
          # the count the cartridge kept as that wait ended (Runtime::Sound::LOGGED_BY_PASS). The
          # moment the run ended on has no boundary after it.
          def record_moment(frame, variables, lists, picture, sounds)
            read_setting_up
            @vars = variables
            @lists = lists
            @screen = picture
            @sounds = sounds_at_moment(frame, sounds)
            read_sound_entries(@sounds) if sound?
            add_queued_own_sounds if frame == :end && !@played_on
            @owners = owners_of(run_end_place) if frame == :end && playing_recordings?
            @sounding = recordings_at(frame)
            @chiming = @chiming_by_pass[frame] = chiming_at(frame)
            @drops = [half(runtime_place(Runtime::Recordings::DROPS)), half(runtime_place(Runtime::Recordings::DROPS_MUSIC))] if playing_recordings?
            @moments << Moment.new(frame: frame, variables: variables, picture: picture_check_of(picture.shown),
                                   sounds: @sounds, sprites: @sprites, collections: game_state.except(:vars), sounding: active_samples)
            @on_vblank&.call(frame) unless frame == :end
          end

          # The game's own sounds (`beep`, `noise`) the run's last pass asked for are played by the
          # interpreter at once, since no wake comes after it (Reference::SoundProgram#finish_run).
          # On a driver's timer the cartridge queues them and logs each as it applies the queue at
          # the blank that ends the pass (Runtime::Wakes), which a run stopped in the pass never
          # reaches. Each one still queued is counted as the cartridge's own, in the order asked.
          def add_queued_own_sounds
            queued = queued_own_sound_entries
            @logged_entries.concat(queued)
            @sounds += queued.size
          end

          # The log entries of the sounds waiting in the 68000's queue of requests
          # (Runtime::Wakes::QUEUE), each a call of rt_sound_log with the entry's number in D0.
          def queued_own_sound_entries
            return [] unless sound? && on_timer? && !z80_plays? && @places.code.key?("rt_sound_log")

            log = @places.code.fetch("rt_sound_log")
            queue = runtime_place(Runtime::Wakes::QUEUE)
            (0...half(runtime_place(Runtime::Wakes::QUEUED))).filter_map do |index|
              at = queue + (index * Runtime::Wakes::ENTRY_BYTES)
              @places.sound_entries.fetch(read32(at + 4)) if read32(at) == log
            end
          end

          # How many entries of the sound log the moment of +frame+ holds, given +sounds+ as the
          # game was found waiting. A pass's moment holds the count kept as its blank came
          # (LOGGED_BY_PASS). The moment the run ends on has no blank after it, and what the
          # cartridge logged past the last pass's count as it moved the sound on through the pass
          # it stops in is left out (UnendedPassSounds): on a driver's timer its wakes' entries,
          # with no timer those of the frames the blank interrupt moved. The entries of the game's
          # own code stay, and are compared.
          def sounds_at_moment(frame, sounds)
            return sounds if z80_plays?
            return sounds unless sound?
            return logged_by_pass(frame) unless frame == :end
            return sounds unless state == runtime::Frame::RUNNING && passes.positive? && sounds_counted?(passes - 1)

            # Counted again, where the arrivals that say what was moved on are read: the pass can be
            # found before it waits (#counted_not_shown?), and a blank's frame of the music can
            # come in between.
            sounds = half(runtime_place(Runtime::Sound::LOGGED))
            read_sound_entries(sounds)
            from = logged_by_pass(passes - 1)
            left_out = on_timer? ? wake_entry_numbers(from, sounds) : blank_tick_entry_numbers(from, sounds)
            sounds - drop_entries_of_unended_pass(left_out, passes - 1)
          end

          # The entries from +from+ up to +to+ of a game on a driver's timer that its wakes logged:
          # all but those game code logged in the same stretch (a recording played or stopped,
          # Wakes::DIRECT_BIT).
          def wake_entry_numbers(from, to) = (from...to).reject { |number| @direct_entries.include?(number) }

          # The entries from +from+ up to +to+ logged by the frames the blank interrupt moved.
          def blank_tick_entry_numbers(from, to)
            return [] unless blank_ticks?

            made = entry_numbers_made_between(@frame_clock.arrivals, begins: %i[blank_tick_begins], ends: %i[blank_tick_over])
            made.select { |number| number >= from && number < to }
          end

          # The same of the pass the game halted in: what was logged since the last pass's count,
          # by the wakes before the game stopped (as far as entry +wakes_until+, or
          # Runtime::Wakes::STOP_FROM for nil) or by the blank interrupt's frames of the sound. How
          # many there were.
          def drop_entries_of_halting_pass(sounds, wakes_until: nil)
            return 0 unless sound? && sounds_counted?(passes)

            from = logged_by_pass(passes)
            left_out = on_timer? ? wake_entry_numbers(from, wakes_until || half(runtime_place(Runtime::Wakes::STOP_FROM))) : blank_tick_entry_numbers(from, sounds)
            drop_entries_of_unended_pass(left_out, passes)
          end

          # Leaves the entries numbered +indices+, made in the pass after the +passes_compared+ a
          # check compares, out of the log, and keeps how the program moved its sound on in that
          # pass (UnendedPassSounds#unended_pass): a step is a wake of the driver's timer, or a
          # frame of the sound the blank interrupt moves. The Z80's driver has neither to count.
          #
          # The blank interrupt's frame reads the music's volume where the game's code keeps it
          # (Runtime::Music, +level_at+), so through such a pass each plays at what that pass had
          # set by then, a fade walking as it goes. A driver's timer takes the volume as a pass
          # ends.
          def drop_entries_of_unended_pass(indices, passes_compared)
            return drop_unheard_entries(indices) if z80_plays? || !(on_timer? || blank_ticks?)

            arrivals = on_timer? ? @sound_clock.arrivals : without_steps_of_waits(@frame_clock.arrivals)
            begins, ends = on_timer? ? %i[wake wake_returns] : %i[sound_step blank_tick_over]
            drop_unended_pass_entries(indices, arrivals, passes_compared, kept_at: on_timer? ? :pass_logged : :wait_over,
                                                                          begins: [begins], ends: [ends], blank: :blank,
                                                                          level_read_live: !on_timer?, unheld_calls: on_timer? ? :every : :after_step)
          end

          # +arrivals+ without the frames of the sound a pass's wait moved on itself: the ones the
          # blank interrupt moved, from its start to its end, are the unended pass's.
          def without_steps_of_waits(arrivals)
            in_tick = false
            arrivals.reject do |arrival|
              in_tick = arrival.kind == :blank_tick_begins if %i[blank_tick_begins blank_tick_over].include?(arrival.kind)
              arrival.kind == :sound_step && !in_tick
            end
          end

          # Whether the game's sound is on its driver's timer (Runtime::Wakes).
          def on_timer? = @places.runtime.key?(Runtime::Wakes::NEXT)

          # The game halted: its last picture is shown by the blank that marks it, and the moment is
          # the end of the run.
          #
          # A game whose songs play on once it is over (IR::Tunes.plays_past_end?) goes on logging
          # sound, and the interpreter's run is over where the game is. So the state as it is found
          # halted is the end of the run (#read_at_halt), and its sounds are counted once the end is
          # shown, from what the program logged (#sounds_of_playing_on).
          def finish_after_halt
            plays_on = Lowering::Sound.plays_past_end?(@rom.built.source_program)
            read = read_at_halt if plays_on
            (1..passes).last(Runtime::Frame::STEPS_KEPT).each { |pass| note_frames_took(pass) unless @frames_took.key?(pass) }
            frames = 0
            until shown_pass == Runtime::Frame::END_SHOWN || frames > LONGEST_PASS_FRAMES
              play_frame
              frames += 1
            end
            @sprites = read_sprites
            sounds = plays_on ? sounds_of_playing_on(read) : sounds_of_halting_pass
            record_moment(:end, read_variables, read_lists, picture_now(read_camera), sounds)
          end

          # What is read as a game that plays on is found halted, before it goes on: its recording,
          # and how many entries its sound log holds.
          def read_at_halt
            @place_at_halt = place_now if playing_recordings?
            @played_on = true
            read_sounds
          end

          # How many entries the sound log held as the game halted.
          def sounds_of_halting_pass
            sounds = read_sounds
            sounds - drop_entries_of_halting_pass(sounds)
          end

          # How many entries of the log belong to the run of a game that plays on, once its end is
          # shown: those made before it reached its halt (the clock's record, or the count the
          # program kept there), and the game's own sounds of its last pass, which are queued then
          # and made as the program goes on. An entry is the program's own where it was made outside
          # every wake and frame of the sound, so a queued sound the program never made is missing
          # from the count, and the interpreter has it. What the chips hold of those is kept too,
          # for a checked run to hold to the log (#end_chip_read). +read+, the count as the game was
          # found halted, is the answer itself where the Z80 plays the sound or there is none.
          def sounds_of_playing_on(read)
            return read if z80_plays? || !sound?

            play_frame if playing_recordings? # the Z80 makes the writes queued for it
            total = half(runtime_place(Runtime::Sound::LOGGED))
            read_sound_entries(total)
            clock = @sound_clock || @frame_clock
            halted = clock ? clock.arrivals.take_while { |arrival| arrival.kind != :halt }.count { |arrival| arrival.kind == :entry } : logged_at_halt
            own = clock ? own_entry_numbers_after_halt(halted, total, clock.arrivals) : []
            @end_chip_read = EndChipRead.new(own: own.map { |number| @logged_entries[number] }, chips: chips_now) unless own.empty?
            drop_unheard_entries((halted...total).to_a - own)
            drop_entries_of_halting_pass(halted, wakes_until: halted)
            @logged_entries.size
          end

          # How many entries the log held as the game reached its halt, for a run with no clock.
          def logged_at_halt = half(runtime_place(Runtime::Sound::LOGGED_AT_HALT))

          # The entries from +halted+ up to +total+ that the program made itself, not a wake of the
          # sound driver's timer, and with no driver those made before the sound next moved on.
          def own_entry_numbers_after_halt(halted, total, arrivals)
            return (halted...total).to_a - entry_numbers_made_between(arrivals, begins: %i[wake], ends: %i[wake_returns]) if on_timer?

            unstepped = arrivals.drop_while { |arrival| arrival.kind != :halt }
                                .take_while { |arrival| !%i[wake sound_step blank_tick_begins].include?(arrival.kind) }
            (halted...[halted + unstepped.count { |arrival| arrival.kind == :entry }, total].min).to_a
          end

          def play_frame
            @frames_played += 1
            decide_buttons unless @frames_played == 1
            @core.run_frame
            (@sound_clock || @frame_clock)&.read(*@core.take_arrivals)
            read_z80_log
            take_sound_writes if @sound_clock || queued_fm_writes?
            sound = @core.take_audio
            @loudest_each_frame << (sound.map(&:abs).max || 0)
            @sound_made.concat(sound) if @keep_sound
          end

          def take_sound_writes
            dropped, writes = @core.take_sound_writes(timed: true)
            @sound_clock&.read_sound_writes(dropped, writes)
            finish_deferred_chip_read(writes) if @sound_clock
            finish_queued_chip_reads(writes)
            writes.each { |chip, _, value, _| @psg_latch = ChipWrites.latched_after(@psg_latch, value) if chip == :psg }
          end

          def screen_on? = half(runtime_place(Runtime::Frame::DISPLAY_ON)) == 1

          # The emulator's picture, each pixel the 15-bit colour the console holds (the three bits
          # of each channel it keeps, widened), and where the camera put the view, [x, y], as the
          # pass left it. Most frames show the picture the last one did, and the core hands the same
          # list back for those, so its colours are widened once.
          def picture_now(camera)
            Picture.new(shown: @core.colors_as(pixel_to_color), width: @core.width, height: @core.height, camera_x: camera[0], camera_y: camera[1])
          end

          # The picture's check, worked out once for a picture shown frame after frame.
          def picture_check_of(shown)
            return @check_of_shown if shown.equal?(@shown_checked)

            @shown_checked = shown
            @check_of_shown = RunComparison.picture_check(shown)
          end

          # The emulator's 9-bit colours (red in the low three bits, then green, then blue) as the
          # 15-bit colours of the rest of the library, each channel's three bits widened to five.
          COLORS = Ractor.make_shareable(Array.new(512) do |color|
            red = Console::GenesisHardware.widen(color & 7)
            green = Console::GenesisHardware.widen((color >> 3) & 7)
            blue = Console::GenesisHardware.widen((color >> 6) & 7)
            red | (green << 5) | (blue << 10)
          end)

          # Each pixel the emulator draws (a 16-bit number) as that 15-bit colour, in one lookup, so
          # a picture is read into one list (RubyGenesisEmulator::Core#colors_as). Made when first
          # asked, as the emulator is loaded then, and once per Ractor, which each keeps its own.
          def pixel_to_color
            Ractor.store_if_absent(:genesis_pixel_to_color) do
              RubyGenesisEmulator::Core::PIXEL_COLORS.map { |color| COLORS.fetch(color) }.freeze
            end
          end

          # Where a painted screen's camera puts the view; [0, 0] until a painted screen is made.
          def read_camera
            return [0, 0] unless @places.runtime.key?(Runtime::Paint::CAMERA)

            at = runtime_place(Runtime::Paint::CAMERA)
            [half(at), half(at + 2)].map { |word| word >= 0x8000 ? word - 0x10000 : word }
          end

          # The sprites the game placed in its last pass, back to front, as the interpreter gives
          # them (Reference#sprites): the runtime keeps a row for each (Runtime::Tiles::DRAWN) —
          # whose, which picture, where — and SpriteNames turns the numbers back into names
          # (Places#drawn_sprite_rows, which the one reader reads too).
          def read_sprites = @places.drawn_sprite_rows(@drawn_sprites) { |address| half(address) }

          # A pool's list read back where its layout placed its slots (Lowering#place_pools), any
          # other list a slot after another.
          def slot_place_of(name, width) = @places.slot_places.fetch(name) { super }

          # The Genesis's work RAM, read and written by address.
          def byte(address) = @core.wram_read8(address)
          def half(address) = @core.wram_read16(address)
          def read32(address) = @core.wram_read32(address)
          def write32(address, value) = @core.wram_write32(address, value)

          def state = half(runtime_place(Runtime::Frame::STATE))

          # Whether the game is in a pass's wait, at its end. A wait works out the pass's picture
          # before it marks itself as waiting, which for a big map's view or a bent screen's lines
          # is long, so a frame can end in between: the pass is counted and not yet shown.
          def waiting? = half(runtime_place(Runtime::Frame::WAITING)) == 1 || counted_not_shown?

          # A pass counted and not yet shown, with nothing of the game's left to move: after the
          # count only its timers move, and a game that has timers notes when they have
          # (Frame::TIMERS_MOVED).
          def counted_not_shown?
            return false unless shown_pass < passes

            moved = @places.runtime[Runtime::Frame::TIMERS_MOVED] or return true
            half(moved) == (passes & 0xFFFF)
          end

          # FAULT: what went wrong (a word), the list's place (a long), and two numbers that show
          # how (a long each).
          def read_fault
            at = runtime_place(Runtime::Frame::FAULT)
            [half(at), read32(at + Runtime::Frame::FAULT_LIST), word(at + Runtime::Frame::FAULT_FIRST),
             word(at + Runtime::Frame::FAULT_SECOND)]
          end

          def console_fault_message(code, _first, _second)
            words = FAULT_WORDS[code] or return super

            raise RunComparison::CartridgeStopped, "the Genesis cartridge stopped: #{words}"
          end

          # What stopped a cartridge, for the stops only a Genesis's runtime makes in these words.
          FAULT_WORDS = Ractor.make_shareable({
            CartridgeFaults::CPU_EXCEPTION => "the processor met something it cannot do (an odd address, a division " \
                                              "it cannot make, or an instruction it does not know)",
            CartridgeFaults::CAMERA_TOO_FAR => "the game moved the camera past #{Runtime::Paint::CAMERA_ACROSS} pixels " \
                                               "across or #{Runtime::Paint::CAMERA_DOWN} down, further than a painted " \
                                               "screen can show on a Genesis"
          })
        end
      end
    end
  end
end
