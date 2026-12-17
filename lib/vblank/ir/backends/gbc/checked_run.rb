# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class GBC
        # A Game Boy Color cartridge played in the emulator (HeadlessRun), and then the same buttons,
        # pass for pass, played on the interpreter — stopping at the first pass the two disagree on,
        # about any variable, any list or pool, any pixel, or how far the sound log has grown — and
        # at the end, about every entry of the sound log (GBC::SoundLog reads the cartridge's) and the
        # save memory. Every checked run makes the same comparison and says it in the same words
        # (RunComparison).
        #
        # It takes the interpreter's calls, so a test written against Reference.new can be handed one
        # of these instead and play its game on a Game Boy Color with nothing else changed:
        #
        #   run = VBlank::IR::Backends::GBC::CheckedRun.new
        #   run.input_each_frame { |frame| frame < 30 ? [:right] : [] }.run(game.program, frames: 60)
        #   run[:x]
        #
        # The interpreter plays the program on the screen of the console it was built for. A program
        # built for the Advance plays on the Advance's larger screen there, so the two pictures are
        # compared over the Color's screen, the top-left 160×144 of it: what is past that the
        # cartridge cannot show. (Whether a test of a program built for the Advance is played here at
        # all is VBlank::Testing's decision.)
        class CheckedRun < HeadlessRun
          include CartridgeCheck

          private

          # A log that grew differently says which entry it first differs at, read to the end.
          def moments_difference(interpreted)
            difference = super
            return difference unless difference&.include?("sound log")

            [difference, self.class.sounds_difference(@interpreter_sounds, whole_audio)].compact.join(", and ")
          end

          def further_difference(program, before)
            difference = self.class.sounds_difference(@interpreter_sounds, audio_played)
            difference ||= wake_moments_difference
            difference || (self.class.save_difference(before, @save) if SaveLayout.named_by?(program))
          end

          # How long after its wake's moment the cartridge may make an entry, in dots of the
          # screen's clock, by what runs at the wake. Each is a bound on what mGBA measured of the
          # cartridge's own sound routines, as the processor's clock at the entry's routine less the
          # interpreter's wake (test_gbc_sound_driver_timer.rb,
          # test_gbc_sound_driver_timer_recording.rb):
          #
          # * a game on a timer: up to two lines for the line the wake is found on, the blank's copies where it comes due
          #   in the blank (the interrupt does not nest, so a wake due then waits for it), the screen's interrupt, and the
          #   wake's own work up to the entry, which the samples of a recording take a share of.
          #
          # A wake a frame late is 154 lines, so a wake batched at the pass's wait, as a lowering
          # that plays its wakes with the pass does, is later than this for a share of every game's
          # wakes.
          MOST_DOTS_AFTER_TIMER_WAKE = 28 * 456

          # A game on the blank clock plays each blank's wake (rt_blank_wake) where the blank comes
          # while the game is in the middle of a pass, from the interrupt, or, where the game is
          # waiting for the blank, after the blank's copies (sprite table, colours, scroll). The
          # checked run reads where each wake was entered from the processor's arrivals
          # (GBC::SoundLog#wake_cycles) and holds it to the code before it, counted in machine
          # cycles from the SM83's timing table (Pan Docs, "CPU Instruction Set"), on the longest
          # path of each. A machine cycle is four dots at the Color's normal speed, and fewer in its
          # double speed, so counting at four is an upper bound.
          DOTS_PER_MACHINE_CYCLE = 4

          # From the interrupt's vector to the call of the wake (Runtime::Frame#emit_interrupt):
          # JP 4; PUSH x4 16; rt_bar_sprites_back at its longest, CALL 6 and its body 30; the
          # switches of a game that plays a recording (LDH 3, PUSH 4, AND 2, OR 2, LDH 3, EI 1) 15;
          # LineWakes.emit_hold_off (LD A 4, PUSH 4, LD A 2, LD 4) 14; the switches of a game with
          # bent rows (LDH 3, PUSH 4, AND 2, LDH 3, EI 1) 13; the frame count's rt_increment32
          # (LD HL 3, CALL 6, three INC [HL] 3 + RET NZ 2 + INC HL 2, INC [HL] 3, RET 4) 37; the
          # waiting test (LD A 4, AND 1, JR NZ 2, LD A 2) 9; CALL 6.
          INTERRUPT_TO_WAKE_MACHINE_CYCLES = 4 + 16 + 36 + 15 + 14 + 13 + 37 + 9 + 6

          # From the wait's call of rt_shown_is_passes, which follows the blank's copies, to the
          # call of the wake (Runtime::Frame#emit_wait_with_songs, #emit_music_owed): the routine
          # (LD HL 3, LD DE 3, four of LD A 2, LD [DE] 2, INC DE 2, RET 4) 34; CALL rt_music_owed
          # 6; DI 1; the recording's switches 14 and hold-off 14 (the longer of that and the bent
          # rows' 13);
          # the owed count (LD A 4, AND 1, JR Z 2, LD C 1, DEC A 1, LD 4, LD A 1) 14; CALL 6.
          COPIES_TO_WAKE_MACHINE_CYCLES = 34 + 6 + 1 + 14 + 14 + 14 + 6

          # A recording's play or stop (Runtime::Clips rt_clip_play, rt_clip_stop) holds interrupts
          # off from its start to its end, and its entry is made right after it returns. The longest
          # path is the play of a looping recording: DI, CALL, LD C 8; two word tests of 10, and
          # their two RET NZ 4, 24; the playing checks (LD A 4, AND 1, JR 3, LDH 3, AND 1, JR 3,
          # XOR 1, LDH 3, LDH 3) 22; the loop's byte and the volume 9; the entry's address (LD L 1,
          # LD H 2, LD D 1, LD E 1, five doublings of ADD HL 2 and ADD HL,DE 2, LD DE 3, ADD HL 2)
          # 30; twenty-five bytes copied (LD A,[HL+] 2, LD [nn],A 4) 150 and the number kept 8; the
          # looping test and the 256ths 28; the setting-up test and RET NZ 8; the voice's start
          # (XOR 1, LD 4, LDH 3, LD A 2, LD HL 3, LD C 2) 15 and its sixteen steps of LD [HL+] 2,
          # DEC C 1, JR NZ 3 (96) and the rest of it 14; the timer's start (LD A 2, LDH 3, LDH 3,
          # LDH 3, AND 2, LDH 3, LD A 2, LDH 3) 21 and RET 4; EI 1, RET 4.
          CLIP_ROUTINE_MACHINE_CYCLES = 8 + 24 + 22 + 9 + 30 + 158 + 28 + 8 + 15 + 96 + 14 + 25 + 5

          # The blank's wake entered on the blank clock: from where in the cartridge's clock, and
          # to where the code after its return was reached (cycles), and whether the wait entered it
          # after the blank's copies.
          BlankWake = Data.define(:blank, :entered, :ended, :after_copies)

          # What a blank wake's entry is held to, in machine cycles from where it is measured: the
          # interrupt's own code from its blank, or the wait's from where it finished the copies.
          # Returns a sentence about the first wake entered later, or nil. +blanks+ are the
          # cartridge's blank cycles, +wakes+ the BlankWake of each blank that was played (nil where
          # none) and +cycles_a_dot+ how many of the cartridge's cycles are a dot of the screen's.
          def self.blank_wake_late_difference(blanks, wakes, cycles_a_dot)
            wakes.each_with_index do |wake, index|
              next unless wake

              from, machine_cycles, where = if wake.after_copies
                                              [wake.after_copies, COPIES_TO_WAKE_MACHINE_CYCLES, "after the blank's copies were done"]
                                            else
                                              [blanks.fetch(index), INTERRUPT_TO_WAKE_MACHINE_CYCLES, "after its blank's interrupt began"]
                                            end
              most = machine_cycles * DOTS_PER_MACHINE_CYCLE * cycles_a_dot
              late = wake.entered - from
              next if late <= most

              return "the wake of blank #{index + 1} was entered #{(late / cycles_a_dot).round} dots #{where}, " \
                     "where its code takes up to #{(most / cycles_a_dot).round} (#{machine_cycles} machine cycles)"
            end
            nil
          end

          # The blank wakes the cartridge entered, by the blank each played (nil for a blank none
          # played): each wake plays the earliest blank not yet played that had begun. A wake the
          # wait entered is the one after the last end of the copies since its blank.
          def self.blank_wakes(blanks, entered, ended, copies_ended)
            # A game with no tune keeps no request list and has no wake to enter: what it makes at a
            # blank (a recording's loop coming round) is made in the interrupt, from the blank.
            entered = blanks if entered.empty?
            next_blank = 0
            entered.each_with_object(Array.new(blanks.size)) do |cycle, wakes|
              next_blank += 1 while next_blank < blanks.size && wakes[next_blank]
              break wakes if next_blank >= blanks.size || blanks[next_blank] > cycle

              done = ended.find { |at| at > cycle }
              copies = copies_ended.select { |at| at > blanks[next_blank] && at <= cycle }.max
              # A wake after the copies that follows another's return is entered from there.
              copies = [copies, *ended.select { |at| at > copies && at < cycle }].max if copies
              wakes[next_blank] = BlankWake.new(blank: next_blank, entered: cycle, ended: done, after_copies: copies)
            end
          end

          # A timer wake decides every effect asked for at it before it makes any entry: the
          # first entry is the effect of highest rank among them, so each decided effect takes
          # its place in that order first (Runtime::EffectTable#emit_decide, #emit_wake), and the
          # cap's walks go over them all (Runtime::EffectsAtOnce). That costs about the same for
          # each effect, so a wake that decides several is allowed this much more for each one
          # after the first.
          #
          # Measured in mGBA over test_gbc_effects_at_once.rb's game, as the processor's clock at
          # the first entry less the interpreter's wake, for 1, 2, 5 and 10 effects asked in one
          # pass: a straight line, the same with room for two effects and for ten, whose slope
          # the constant rounds up (the figures are in the commit that added it).
          # test_gbc_checked_run_wake_moments.rb holds that a wake that decided ten effects and
          # ran a whole wake late still fails.
          MOST_DOTS_AFTER_TIMER_WAKE_PER_EFFECT_DECIDED = 1_600

          # Each entry the interpreter's wakes made, held to the moment its wake has
          # (RunComparison#wake_moments_difference), with the cartridge's clock put on the
          # interpreter's by its vertical blanks: the n-th blank's interrupt is the interpreter's
          # blank n, so the clock's cycles are the dots of the screen's clock the blanks' spacing
          # says they are.
          #
          # On the blank clock a wake's entries are held to its own work: the wake is entered within
          # the code before it (#blank_wake_late_difference), and every entry of it comes before the
          # code after its return is reached. An entry of a call the game made where it asks
          # (`this_frame: true`, or a recording's play or stop) is held to the work of the call's
          # routine, from the routine's arrival.
          def wake_moments_difference
            blanks = blank_cycles
            return if blanks.size < 2 || @interpreter_frame.nil?

            # The interpreter plays a program built for no console as the Advance, so its clock's
            # frame is not always the Color's (CartridgeCheck#play_on_interpreter), and a moment is
            # told in frames: the cartridge's blanks are one frame apart.
            frames = ->(cycles) { frames_at(cycles, blanks) }
            made = sound_entries_made.map do |entry, cycles|
              # The setting up before the first blank is the interpreter's moment 0: it keeps no
              # time of its own there.
              RunComparison::MadeEntry.new(entry: entry, moment: [frames.(cycles), 0].max * @interpreter_frame)
            end
            dots = Rational(@interpreter_frame, Console::COLOR.cycles_a_frame)
            if !@blank_clock
              decided = sound_asks_decided.map { |cycles| frames.(cycles) * @interpreter_frame }
              latest = ->(moment) { latest_after_timer_wake(moment, decided, dots) }
              ran_to = (frames.(blanks.last) * @interpreter_frame) - (MOST_DOTS_AFTER_TIMER_WAKE * dots)
            else
              cycles_a_dot = Rational(blanks.last - blanks.first, (blanks.size - 1) * Console::COLOR.cycles_a_frame)
              wakes = self.class.blank_wakes(blanks, *wake_arrivals)
              late = self.class.blank_wake_late_difference(blanks, wakes, cycles_a_dot)
              return late if late

              calls = call_routine_bounds(blanks, dots)
              latest = ->(moment) { calls.fetch(moment) { latest_in_blank_wake(moment, wakes, blanks) } }
              ran_to = (frames.(blanks.last) - 1) * @interpreter_frame
            end
            self.class.wake_moments_difference(@interpreter_timed_sounds, made,
                                               latest: latest, ran_to: ran_to)
          end

          # How long after +moment+, the blank wake of one blank, its entries may come: until the
          # code after the wake's return is reached. A wake nothing was entered for allows none.
          def latest_in_blank_wake(moment, wakes, blanks)
            frame = moment / @interpreter_frame
            wake = frame.denominator == 1 ? wakes[frame - 1] : nil
            return 0 unless wake

            (wake.ended ? (frames_at(wake.ended, blanks) * @interpreter_frame) - moment : @interpreter_frame)
          end

          # What each call the game made where it asks is held to, by its moment: a recording's play
          # or stop makes its entry within its routine's work (CLIP_ROUTINE_MACHINE_CYCLES), and a
          # `this_frame: true` song or effect plays its first frame with the blank's interrupt held
          # off, so before the next blank is taken.
          def call_routine_bounds(blanks, dots)
            frames = ->(cycles) { frames_at(cycles, blanks) * @interpreter_frame }
            clip = CLIP_ROUTINE_MACHINE_CYCLES * DOTS_PER_MACHINE_CYCLE * dots
            bounds = recordings_called.to_h { |cycles| [frames.(cycles), clip] }
            sound_calls_made.each do |cycles|
              following = blanks.find { |blank| blank > cycles }
              bounds[frames.(cycles)] = following ? frames.(following) - frames.(cycles) : @interpreter_frame
            end
            bounds
          end

          # How long after a timer wake at +moment+ its first entry may come, given +decided+, the
          # moments the cartridge decided an effect asked for: the wake's are those from its moment
          # to a frame on.
          def latest_after_timer_wake(moment, decided, dots)
            asked = decided.count { |at| at >= moment && at < moment + @interpreter_frame }
            (MOST_DOTS_AFTER_TIMER_WAKE + ([asked - 1, 0].max * MOST_DOTS_AFTER_TIMER_WAKE_PER_EFFECT_DECIDED)) * dots
          end

          # A moment of the cartridge's clock, in the processor's cycles, in frames of the
          # interpreter's clock: the first blank is frame 1 and the blanks are one frame apart.
          def frames_at(cycles, blanks)
            1 + Rational(cycles - blanks.first, blanks.last - blanks.first) * (blanks.size - 1)
          end

          # On the blank clock, each `this_frame: true` call and each play or stop of a recording is
          # played by the interpreter where the cartridge made it (Reference#move_sound_calls,
          # #move_recording_calls): a pass that spans several blanks calls
          # after some of them, and the blanks' wakes before it do not hear the song or effect.
          def play_on_interpreter(program, frames, width, height, save)
            blanks = blank_cycles
            @blank_clock = blank_clock = blanks.size >= 2 && IR::Tunes.effect_interrupt_rate(program).nil?
            @sound_call_frames = blank_clock ? sound_calls_made.map { |cycles| frames_at(cycles, blanks) } : []
            @recording_call_frames = (recordings_called.map { |cycles| frames_at(cycles, blanks) } if blank_clock)
            super
          end

          # The same clock on both sides, started at the same moment (#clock_at): the Color's chip,
          # which keeps no date, whichever console the program was built for.
          def prepare_interpreter(interpreter)
            interpreter.move_sound_calls(@sound_call_frames)
            interpreter.move_recording_calls(@recording_call_frames) if @recording_call_frames
            interpreter.clock_at(@clock_started, set: @clock_set, keeps_date: false) if @clock_started
            interpreter.frames_setting_up(dark_frames_counted)
          end

          def sounding_levels(run) = run.active_samples.dup
          def motor_of(run) = run.motor_on?
        end
      end
    end
  end
end
