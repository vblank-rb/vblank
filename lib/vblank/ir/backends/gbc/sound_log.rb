# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class GBC
        # What a running color cartridge played, said in the interpreter's words (Reference#audio):
        # sound switched on, a beep, a hit on the noise voice, the wave voice told to play or stop,
        # a song's notes, the music stopped, and a sound effect starting, its notes, and the voices it
        # lets go at its end (Runtime::Effects, whose routines are each reached at a label of their
        # own).
        #
        # Nothing is added to the cartridge to say so. The emulator records the processor each
        # time it reaches one of the runtime's sound routines (Core#record_arrivals), and what the
        # routine was handed shows what it played: rt_sound_writes is handed the table of writes
        # one word of the game makes, and the build kept what each table is to the interpreter;
        # the music player's rt_music_note is handed the note it plays, in the music table the
        # build laid out (GBC::Music#notes), and at rt_music_note_voice it holds the volume the
        # voice is told. rt_music_quiet is every voice of the tune going quiet, which is the
        # interpreter's [:stop_music] when a tune was playing, and rt_music_from_the_top is a tune
        # starting.
        #
        # A song's notes are logged the way the interpreter's player logs a part on one of the
        # console's own voices (Reference::Player#play_song_frame): the note, the voice set, its
        # loudness when the game sets how loud the music is, and what the wave or noise voice is
        # doing.
        #
        # Where a pass's sounds end. The interpreter moves the music on at the frame boundary after
        # a pass, by every frame the pass took, before anything reads the frame
        # (Reference#advance_frame), so what it has logged at the end of pass N holds that
        # boundary's notes. The cartridge's player plays them in the screen's interrupt, on each
        # frame as it comes — while the game waits, and in the middle of a pass that spans several.
        # So what the player does is held back and logged where the game takes up its next pass,
        # the wait over (rt_wait_vblank_buttons), and the log of a pass is read there; what the
        # game itself plays goes in where it is played.
        class SoundLog
          # A new music level reaching a voice already sounding (Runtime::Music#emit_relevel), by
          # voice: B holds the voice's new loudness there.
          RELEVELS = (1..Runtime::Music::HELD_VOICES).to_h { |voice| ["rt_music_relevel_voice_#{voice}", voice] }.freeze

          # A wobbling voice turning to the other side of its note's pitch (Runtime::Music#emit_wobbles),
          # by voice: A holds the steps it turns to there, below nought for the swing below.
          WOBBLE_TURNS = (1..Runtime::Music::WOBBLE_VOICES).to_h { |voice| ["rt_wobble_turned_#{voice}", voice] }.freeze

          # A square voice stepping to a shape other than last frame's (Runtime::Music#emit_shapes), by
          # voice: A holds the shape's two bits there.
          SHAPE_CHANGES = (1..Runtime::Music::SHAPE_VOICES).to_h { |voice| ["rt_shape_changed_#{voice}", voice] }.freeze

          # A swelling note held under the music volume struck again (Runtime::Music#emit_swells), by
          # voice: at its ceiling, holding, where B holds the volume; and where it was held, swelling
          # on, where C holds the fade as well.
          SWELLS_HELD = Runtime::Music::SWELL_VOICES.to_h { |voice| ["rt_swell_struck_holding_#{voice}", voice] }.freeze
          SWELLS_ON = Runtime::Music::SWELL_VOICES.to_h { |voice| ["rt_swell_struck_swelling_#{voice}", voice] }.freeze

          ROUTINES = (%w[rt_sound_writes rt_music_note rt_music_note_voice rt_music_quiet rt_music_from_the_top
                         rt_wait_vblank_buttons rt_sfx_note rt_clip_came_round rt_music_play_now rt_sfx_now rt_sfx_ask_apply
                         rt_clip_play rt_clip_stop rt_clip_call_moment rt_wake_check_last_look rt_clip_play_held
                         rt_clip_stop_held rt_blank_wake rt_shown_is_passes rt_music_owed_next rt_vblank_music_done
                         rt_wait_vblank rt_timer_alarm_decided rt_wake_decided rt_timer_alarm_holds rt_wake_holds
                         rt_timer_alarm_waits rt_wake_waits rt_timer_wake rt_timer_run_held_for_blank
                         rt_timer_run_waiting rt_timer_share_over_run rt_upload_holds_wakes rt_timer_held_restamp
                         rt_timer_held_moved_run
                         rt_timer_publish_renamed rt_timer_publish_decided rt_stop_with_state rt_timer_line_read
                         rt_timer_line_told rt_timer_called rt_timer_finished_decided
                         rt_timer_finished_waits rt_timer_finished_renamed_decided rt_timer_finished_rejoins] +
                      RELEVELS.keys + WOBBLE_TURNS.keys + SHAPE_CHANGES.keys +
                      SWELLS_HELD.keys + SWELLS_ON.keys).freeze

          # Where the processor goes for each interrupt (#record_new_arrival!).
          INTERRUPT_VECTORS = [Console::GBCHardware::VBLANK_VECTOR, Console::GBCHardware::STAT_VECTOR,
                               Console::GBCHardware::TIMER_VECTOR, Console::GBCHardware::SERIAL_VECTOR,
                               Console::GBCHardware::JOYPAD_VECTOR].freeze

          # +places+ is the build record (GBC::Places). +blank_of_wake+ is called with a timer wake's
          # number and gives the number of the blank it is due exactly on, or nil for a wake between
          # blanks (GBC::SoundLog#own_sounds_at).
          def initialize(places, blank_of_wake: nil)
            @blank_of_wake = blank_of_wake
            @wakes_played = 0
            @wake_on_blank = nil # [the blank, where its entries start in @music] of the last wake on one
            code = places.code
            @tables = places.sound_tables.to_h { |label, entry| [code.fetch(label).address, entry] }
            bytes = Music.note_bytes(Music.slides_in?(places.notes), Music.pans_in?(places.notes),
                                     Music.shapes_in?(places.notes), Music.wobbles_in?(places.notes),
                                     Music.carries_in?(places.notes), Music.waves_in?(places.notes))
            # Each note by where it is. Songs kept in the cartridge's banks (GBC::Music#sections) put
            # notes of two banks at one address, so there a note is known by its bank as well, which
            # the player holds in A as the note arrives (Runtime::Music#emit_notes).
            @on_timer = code.key?("rt_timer_start_unless_on") # a sound driver of its own, and not the blank's
            @wakes_on_lines = code.key?("rt_wake_check") # ...or one woken by the display's lines
            @banked = places.notes.each_key.any? { |label| code.fetch(label).bank.positive? }
            @notes = places.notes.each_with_object({}) do |(label, notes), at|
              place = code.fetch(label)
              notes.each_with_index { |note, k| at[note_key(place.bank, place.address + (k * bytes))] = note }
            end
            @routines = ROUTINES.filter_map { |name| [code.fetch(name).address, name] if code.key?(name) }.to_h
            # A sound effect starting (Runtime::Effects#emit_frame), and letting a voice go at its end
            # (Runtime::Effects#emit_finish), by where the processor reaches each.
            @effects_starting = {}
            @voices_let_go = {}
            # Effects played from their rows (Runtime::EffectTable) share these two places, and the
            # registers hold which effect, and which voice. Their notes are known by their bank.
            @effect_names = places.sound_effects
            @effects_in_banks = code.key?("rt_sfx_started")
            if @effects_in_banks
              @routines[code.fetch("rt_sfx_started").address] = :table_effect_starting
              @routines[code.fetch("rt_sfx_free").address] = :table_voice_let_go
            end
            places.sound_effects.each_with_index do |name, n|
              @routines[code.fetch("rt_sfx_now_#{n}").address] = "rt_sfx_now" if code.key?("rt_sfx_now_#{n}")
              next if @effects_in_banks

              @effects_starting[code.fetch("rt_sfx_started_#{n}").address] = name
              (1..4).each do |voice|
                label = "rt_sfx_#{n}_free_#{voice}"
                @voices_let_go[code.fetch(label).address] = [name, voice] if code.key?(label)
              end
            end
            @routines.merge!(@effects_starting.keys.to_h { |pc| [pc, :effect_starting] },
                             @voices_let_go.keys.to_h { |pc| [pc, :voice_let_go] })
            @follows_level = places.music_follows_level
            @recordings = places.recordings
            @entries = []
            @entry_cycles = [] # the console's clock as the cartridge made each entry, in step with @entries
            @music = [] # what the player did since the last wait ended, logged where the next one ends
            @playing = false
            @music_cycles = [] # the same for @music
            @own = [] # the game's own sounds on a timer, since the last wait ended: logged after the pass's wakes
            @own_cycles = [] # the same for @own
            @own_by_pass = [] # the game's own sounds of each pass counted (#own_sounds_past)
            @coming_back_to = Set.new # [place, stack] of each arrival an interrupt will come back to (#record_new_arrival!)
            @call_cycles = [] # the console's clock as the game made each call to start a song or effect this frame
            @call_stamps = [] # each such call a timer game stamped (CallStamp)
            @line_read = @mode_read = nil
            @recording_cycles = [] # the console's clock as the game played or stopped a recording
            @recording_calls = [] # ...the entry of each, in the order made, logged yet or held
            @calls_by_pass = [] # how many of those were made as each pass's wait ended
            @clip_routine_reached = false # a recording's play or stop routine ran, and its log entry follows
            @last_look = nil # the console's clock at the last look for a wake due, after it was played
            @longest_look_to_call = 0 # cycles from that look to the routine that made a call after it
            @clip_call_place = nil # on the timer, how much @music held as that routine made its call
            @arrivals = [] # every arrival the log reads, in the order the processor made them (Arrival)
            @ask_cycles = [] # the console's clock as a wake decided each effect asked for
            @raises = [] # the console's clock as the timer raised each interrupt
            @records_missed = 0
            @blank_cycles = [] # the console's clock as each vertical blank's interrupt was taken
            @display_switches = [] # [the console's clock, on] as each write turned the display on or off
            @passes = [] # how many entries the log held as each pass's wait ended
          end

          # Every entry so far, oldest first.
          attr_reader :entries

          # The console's clock, in the processor's cycles since power-on, as the cartridge made
          # each entry of #entries: when the routine that plays or logs it was reached
          # (Core#take_arrivals). An entry the music player makes is held to its pass's wait before
          # it joins the log, but keeps the clock it was made at.
          attr_reader :entry_cycles

          # The console's clock as the game called rt_music_play_now or an effect's rt_sfx_now, one
          # for each `now: true` it wrote, in the order it reached them.
          attr_reader :call_cycles

          # One call a game on a driver's timer stamped (Runtime::DriverTimer's rt_timer_call_made):
          # the console's clock as the processor finished reading the screen's line counter (LY),
          # what it read there (+ly+), and, where that was nought, what it read of the mode after it
          # (+stat+, nil otherwise); then the frame and the line it stamped, the line counted from
          # that frame's blank. The two readings are the processor's own registers, as the emulator
          # saw them.
          CallStamp = Data.define(:read_at, :ly, :stat, :frame, :line) do
            # The line of its frame the call was made on, counted from the blank. The counter
            # reads nought on line 0 and on most of line 153 (Pan Docs, "LY"), and the mode
            # tells the two apart: it is still the blank's on 153. With the screen off no mode is
            # read, and the call is at the start of the frame.
            def line_read
              ((ly.zero? ? line_of_nought : ly) - Console::GBCHardware::SCREEN_HEIGHT) % Console::GBCHardware::LINES
            end

            private

            # The screen's line where the counter read nought. With the screen off no mode is read,
            # and the call is taken to be at the start of the frame, the blank's first line.
            def line_of_nought
              return Console::GBCHardware::SCREEN_HEIGHT unless stat

              (stat & 3) == 1 ? Console::GBCHardware::LINES - 1 : 0
            end
          end

          # Each call stamped, in the order made.
          attr_reader :call_stamps

          # The console's clock as the game logged a play or stop of a recording (the entry is made
          # as the call is), one for each it wrote, in the order it reached them.
          attr_reader :recording_cycles

          # The entry of each play and stop of a recording the game made after the wait of pass
          # +pass+ ended, in the order made, whether the log holds it yet or not. A recording coming
          # round again is no call and is not among them.
          def recording_calls_after_pass(pass) = @recording_calls.drop(pass.zero? ? 0 : @calls_by_pass.fetch(pass - 1))

          # The most cycles a play or stop of a recording came after the last look for a wake due
          # before it: nought where the wakes do not come on the display's lines.
          attr_reader :longest_look_to_call

          # One place the processor reached that the log reads, by its kind (ARRIVAL_KINDS) and the
          # console's clock, in the processor's cycles since power-on, as it was reached.
          Arrival = Data.define(:kind, :cycle)

          # What each routine reached is, to the order checks (BlankWakeOrder). A routine in none of
          # these makes an entry of the sound log (:made). A vertical blank is :blank and another
          # interrupt's vector :interrupt, which are read from the vectors.
          ARRIVAL_KINDS = {
            "rt_blank_wake" => :wake, # the blank's frame of music begins
            "rt_vblank_music_done" => :interrupt_done, # the vertical-blank interrupt's own music is over
            "rt_music_owed_next" => :owed_next, # the wait's loop of owed frames, at its start of each turn
            "rt_shown_is_passes" => :copies_done, # the wait has made the blank's copies
            "rt_music_play_now" => :call_now, # a `now: true` song
            "rt_sfx_now" => :call_now, # a `now: true` effect
            "rt_clip_play" => :clip_call, "rt_clip_stop" => :clip_call, # a recording played or stopped
            "rt_clip_call_moment" => :other, "rt_wake_check_last_look" => :other, # ...its moment
            "rt_clip_play_held" => :other, "rt_clip_stop_held" => :other, # ...and about to be made
            "rt_sound_writes" => :words_written, # the game's word logged
            "rt_wait_vblank" => :wait_begins, # the game's pass reaches its wait
            "rt_wait_vblank_buttons" => :wait_over, # the wait is over, the next pass begins
            "rt_sfx_ask_apply" => :other, "rt_stop_with_state" => :other,
            "rt_timer_line_read" => :other, "rt_timer_line_told" => :other, "rt_timer_called" => :other, # a call stamped
            "rt_timer_alarm_decided" => :wake_decided, "rt_wake_decided" => :wake_decided, # a timer wake is due
            "rt_timer_finished_decided" => :wake_finished, # ...one that waited for the pass's end, decided late
            "rt_timer_finished_waits" => :wake_waits, # ...and waits for the next pass
            "rt_timer_finished_renamed_decided" => :wake_finished_renamed, # ...one the publish finishes
            "rt_timer_finished_rejoins" => :wake_rejoins, # ...and plays with the waiting ones
            "rt_timer_alarm_holds" => :wake_held, "rt_wake_holds" => :wake_held, # ...and waits for the blank's copies
            "rt_timer_alarm_waits" => :wake_waits, "rt_wake_waits" => :wake_waits, # ...and waits for the next pass
            "rt_timer_wake" => :timer_wake, # a timer wake is played
            "rt_timer_run_held_for_blank" => :held_run, # the wakes held for the copies are played
            "rt_timer_run_waiting" => :waiting_run, # the wakes waiting for the pass are played
            "rt_timer_share_over_run" => :share_over, # a blank's copies are made, and more are to come
            "rt_upload_holds_wakes" => :share_held, # ...and none of them made: no wake is played
            "rt_timer_held_moved_run" => :held_run, # the wakes moved to the held ones are played with them
            "rt_timer_held_restamp" => :end_moved, # the wait ran past the blank named: the pass ends on a later one
            "rt_timer_publish_renamed" => :pass_renamed, # the pass ends a blank later from here
            "rt_timer_publish_decided" => :pass_decided # ...and which blank ends it is named
          }.freeze

          # Every place the processor reached that the log reads, oldest first (Arrival).
          attr_reader :arrivals

          # The console's clock as the timer raised each interrupt, oldest first (Core#take_raises).
          attr_reader :raises

          # Whether the game's sound runs from a timer of its own, whose raises are worth recording.
          def timer? = @on_timer

          # Whether the game plays a recording, whose samples have the timer: the wakes then come
          # from the display's line match (Runtime::LineWakes), and the timer's raises are not
          # theirs.
          def timer_has_recording? = !@recordings.empty?

          # How many arrivals and raises the emulator had no room to keep, in all.
          attr_reader :records_missed

          # Sets how many the emulator had no room to keep (Core#arrivals_missed, #raises_missed).
          def count_missed(total)
            @records_missed = total
            self
          end

          # Adds the clock of each timer interrupt raised (Core#take_raises).
          def read_raises(clocks)
            @raises.concat(clocks)
            self
          end

          # The console's clock as a wake decided an effect asked for (rt_sfx_ask_apply), one for
          # each effect, in the order decided.
          attr_reader :ask_cycles

          # The console's clock as the processor took each vertical blank's interrupt, oldest first:
          # the cartridge's own blanks, which place its clock on the interpreter's axis.
          attr_reader :blank_cycles

          # Each [clock, on] of the display turned on or off, oldest first: the blanks it asks for
          # are counted from each time it comes on.
          attr_reader :display_switches

          # Reads +writes+ to the display's control register (Core#take_changes), oldest first.
          def read_display_writes(writes)
            writes.each do |write|
              on = write[:now].anybits?(Console::GBCHardware::LCDC_ON)
              @display_switches << [write[:cycle], on] unless write[:was].anybits?(Console::GBCHardware::LCDC_ON) == on
            end
          end

          # The game's own sounds of pass +pass+ that are not among the first +found+ entries, on a
          # timer. They are held for that pass's end (#log_held_entries), and the pass a run stops
          # in may not have been counted there as the run is read. The interpreter logs them as its
          # run ends, so they are part of the moment the run is read at.
          def own_sounds_past(found, pass)
            return @own.dup unless counted?(pass)

            size_after_pass(pass) <= found ? [] : @own_by_pass.fetch(pass - 1)
          end

          # How many entries the log held at the end of pass +pass+ (counted from 1), the music of
          # the frame boundary after it included.
          def size_after_pass(pass) = @passes.fetch(pass - 1)

          # Whether the log has taken pass +pass+'s sounds yet: its wait has reached the place the
          # log is counted at. Passes are counted from 1, so a game that runs off its end before
          # its first wait has no pass counted.
          def counted?(pass) = pass.positive? && @passes.size >= pass

          # Whether the game makes any sound at all: a game that does not is not watched.
          def any? = !@tables.empty? || !@notes.empty?

          # The instructions the emulator records arrivals at.
          def addresses = @routines.keys + INTERRUPT_VECTORS

          # Reads +arrivals+ (Core#take_arrivals), oldest first, into the log.
          def read(arrivals)
            arrivals.each do |pc, af, bc, de, hl, sp, back, handed, cycle|
              @blank_cycles << cycle if pc == Console::GBCHardware::VBLANK_VECTOR
              @arrivals << Arrival.new(pc == Console::GBCHardware::VBLANK_VECTOR ? :blank : :interrupt, cycle) if INTERRUPT_VECTORS.include?(pc)
              next unless record_new_arrival!(pc, sp, back)

              entries_before = @entries.size
              music_before = @music.size
              own_before = @own.size
              case @routines[pc]
              when "rt_sound_writes"
                entry = @tables.fetch(handed)
                if entry.first == :sample || entry == [:stop_sample] # a call the game made on a recording
                  # The play or stop routine ran just before and gave the call's moment; a stop of a
                  # recording the game never plays has no routine, so its entry gives it.
                  @recording_cycles << cycle unless @clip_routine_reached
                  @clip_routine_reached = false
                  @recording_calls << entry
                  music_before += 1 if log_recording_call(entry, cycle)
                else
                  # On the timer the interpreter stamps the game's own sound as its pass ends, after
                  # the wakes that came in the pass (Reference::SoundProgram#play_own_sound_before).
                  (@on_timer && entry.first != :enabled ? @own : @entries) << entry
                end
              when "rt_music_note" then note_arrived(@notes.fetch(note_key(af >> 8, hl - 2))) # handed past the note's frame
              when "rt_music_note_voice" then voice_told(bc >> 8) if @note
              when "rt_music_quiet"
                @music << [:stop_music] if @playing
                @playing = false
              when "rt_music_from_the_top" then @playing = true
              when "rt_clip_play", "rt_clip_stop"
                @recording_cycles << cycle
                @clip_routine_reached = true
              when "rt_wake_check_last_look" then @last_look = cycle
              when "rt_clip_call_moment"
                # The call is made as of the last look for a wake due, which came after its routine
                # was entered: the wakes due by that line have played, and no later one can until
                # the call is over (Runtime::LineWakes, rt_clip_frames_at_call).
                @recording_cycles[-1] = @last_look && @last_look > @recording_cycles[-1] ? @last_look : cycle
              when "rt_clip_play_held", "rt_clip_stop_held"
                # Where the wakes come on the display's lines, those due by the call have played by
                # here (Runtime::LineWakes), so its entry goes where @music stands now.
                @clip_call_place = @music.size if @wakes_on_lines
                @longest_look_to_call = [@longest_look_to_call, cycle - @last_look].max if @wakes_on_lines && @last_look
              when "rt_music_play_now", "rt_sfx_now" then @call_cycles << cycle
              when "rt_timer_line_read"
                @line_read = [cycle, af >> 8]
                @mode_read = nil
              when "rt_timer_line_told" then @mode_read = af >> 8
              when "rt_timer_called"
                read_at, ly = @line_read
                @call_stamps << CallStamp.new(read_at: read_at, ly: ly, stat: @mode_read, frame: de, line: bc >> 8)
              when "rt_sfx_ask_apply" then @ask_cycles << cycle
              when "rt_timer_wake" then note_wake_played
              when "rt_wait_vblank_buttons"
                @own_by_pass << @own.dup
                log_held_entries
                @passes << @entries.size
                @calls_by_pass << @recording_calls.size
              when "rt_stop_with_state" then log_held_entries # a game that stops ends its pass
              when *RELEVELS.keys then @music << [:loudness, RELEVELS.fetch(@routines[pc]), bc >> 8]
              when *WOBBLE_TURNS.keys
                steps = af >> 8
                @music << [:wobble, WOBBLE_TURNS.fetch(@routines[pc]), steps >= 0x80 ? steps - 0x100 : steps]
              when *SHAPE_CHANGES.keys
                @music << [:duty, SHAPE_CHANGES.fetch(@routines[pc]), VBlank::Audio::Duty::NAMES.fetch((af >> 8) & 3)]
              when *SWELLS_HELD.keys then @music << [:loudness, SWELLS_HELD.fetch(@routines[pc]), bc >> 8]
              when *SWELLS_ON.keys
                @music << [:loudness, SWELLS_ON.fetch(@routines[pc]), bc >> 8, VBlank::Audio::NoteFade.from_bits(bc & 0xFF)]
              when "rt_clip_came_round" then @music << [:sample, @recordings.fetch(af >> 8)] # a loop round again
              when "rt_sfx_note" # past the note's frame, in view or in the bank A holds
                effect_note(@notes.fetch(note_key(@effects_in_banks ? af >> 8 : 0, hl - 2)))
              when :effect_starting then @music << [:sound_effect, @effects_starting.fetch(pc)]
              when :voice_let_go then voice_let_go(*@voices_let_go.fetch(pc))
              when :table_effect_starting then @music << [:sound_effect, @effect_names.fetch(af >> 8)]
              when :table_voice_let_go then voice_let_go(@effect_names.fetch(bc >> 8), bc & 0xFF)
              end
              @arrivals << Arrival.new(ARRIVAL_KINDS.fetch(@routines[pc], :made), cycle)
              @entry_cycles.concat([cycle] * (@entries.size - entries_before)) unless logs_held_entries?(pc)
              @music_cycles.concat([cycle] * (@music.size - music_before)) unless logs_held_entries?(pc)
              @own_cycles.concat([cycle] * (@own.size - own_before)) unless logs_held_entries?(pc)
            end
            self
          end

          private

          # The interpreter plays a recording's play or stop where the call was made among the
          # entries of the pass's wakes and blanks (Reference#move_recording_calls), which are held
          # back until the pass's wait. So +entry+ goes among them: where the wakes come on the
          # display's lines, where @music stood as the call was made, since a wake can play before
          # the routine returns, and on the blank's clock after what the blanks of this pass have
          # made. True where it went in among them.
          def log_recording_call(entry, cycle)
            place = @clip_call_place || @music.size
            @clip_call_place = nil
            if @music.empty?
              @entries << entry
              return false
            end

            @music.insert(place, entry)
            @music_cycles.insert(place, cycle)
            true
          end

          # Keeps where the entries of a timer wake due on a blank start.
          def note_wake_played
            @wakes_played += 1
            blank = @blank_of_wake&.call(@wakes_played)
            @wake_on_blank = [blank, @music.size] if blank
          end

          # Where the pass ends, at its wait or where the game stops, what it held back is logged;
          # those entries keep the clocks they were made at.
          def logs_held_entries?(pc) = %w[rt_wait_vblank_buttons rt_stop_with_state].include?(@routines[pc])

          # What the pass's music and the game's own sounds are held back as, into the log, as the
          # pass ends.
          def log_held_entries
            at = own_sounds_at
            @entries.concat(@music[...at], @own, @music[at..])
            @entry_cycles.concat(@music_cycles[...at], @own_cycles, @music_cycles[at..])
            @wake_on_blank = nil
            @music.clear
            @music_cycles.clear
            @own.clear
            @own_cycles.clear
          end

          # Where in the pass's music the game's own sounds go: at the end, unless a wake is due on
          # the blank that ended the pass. That wake hears the pass's sounds (IR::SoundTimeline
          # #wakes_through), so they go ahead of its entries. The pass's blank is the last one taken.
          def own_sounds_at
            blank, at = @wake_on_blank
            return @music.size unless blank && blank == last_blank_number

            at
          end

          # The number of the last blank taken, the first being 1: a blank's interrupt can be taken
          # late, so it is the nearest on the screen's rhythm.
          def last_blank_number
            frame = 2 * Console.described(:gbc).cycles_a_frame
            Rational(@blank_cycles.last - @blank_cycles.first, frame).round + 1
          end

          # An interrupt taken just as the processor reaches an instruction comes back to it, and the
          # emulator records it reached twice, with one run of it. The interrupt shows it itself:
          # the place it will return to, on top of the stack as its vector is reached, is the
          # instruction just recorded, which has not run yet. So the arrival there with the stack
          # as it was is that same one. Interrupts nest, so more than one place can be waiting to
          # be come back to, and an interrupt's own code can reach the same routine, which the
          # deeper stack tells apart. A vector is never an arrival of its own.
          def record_new_arrival!(pc, sp, back)
            if INTERRUPT_VECTORS.include?(pc)
              @coming_back_to << @last_arrival if @last_arrival == [back, sp + 2]
              return false
            end
            first = !@coming_back_to.delete?([pc, sp])
            @last_arrival = [pc, sp]
            first
          end

          # What a note at +address+ in bank +bank+ is found by: its address alone, unless songs are
          # kept in the banks.
          def note_key(bank, address) = @banked ? [bank, address] : address

          # A note's entries, at once for music played at full, or once its loudness is known.
          def note_arrived(note)
            @note = note
            voice_told(nil) unless @follows_level
          end

          def voice_told(volume)
            note = @note
            @note = nil
            @music << [:note, note.song, note.pitch]
            @music << voice_log_entry(note)
            @music << [:loudness, note.voice, note.pitch.zero? ? 0 : volume] if volume
            kind = Tunes.part_kind(note.part)
            @music << wave_or_noise(kind, note) if %i[wave noise].include?(kind)
          end

          # A sound effect's note, as Reference::Player#play_effect_frame logs one: it keeps its own
          # volume, so nothing is logged of a music level.
          def effect_note(note)
            @music << [:note, note.song, note.pitch]
            @music << voice_log_entry(note)
            kind = Tunes.part_kind(note.part)
            @music << wave_or_noise(kind, note) unless kind == :square
          end

          def voice_log_entry(note) = Tunes.voice_entry(note.voice, note.song, note.pitch, note.volume,
                                                        fade: note.fade, slide: note.slide, vibrato: note.vibrato,
                                                        side: note.side, duty: note.duty)

          # An effect over, letting a voice it held go quiet (Reference::Player#finish_effect).
          def voice_let_go(name, voice)
            @music << [:note, name, 0]
            @music << [:voice, voice, name, 0, 0]
            @music << [:noise, nil] if voice == Music::NOISE_VOICE
            @music << [:stop_wave] if voice == Music::WAVE_VOICE
          end

          # What the wave or noise voice is doing now, as Reference::Player#log_wave_or_noise logs it.
          def wave_or_noise(kind, note)
            part = note.part
            if kind == :wave
              note.pitch.zero? ? [:stop_wave] : [:wave, { shape: note.wave, frequency: note.pitch, volume: part.volume }]
            else
              return [:noise, nil] if note.pitch.zero?

              [:noise, { pitch: note.pitch, decay: part.decay, volume: part.volume, metallic: note.metallic }]
            end
          end
        end
      end
    end
  end
end
