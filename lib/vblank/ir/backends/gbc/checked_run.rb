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
          # On the blank clock a wake's entries are held to the order the cartridge's routines were
          # reached in (BlankWakeOrder): the wake is entered before any code of the game's pass has
          # run since its blank, or the wait's copies are made first, and every entry of it comes
          # before the code after its return is reached. An entry of a call the game made where it
          # asks (`this_frame: true`, or a recording's play or stop) is held to the call's routine.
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
              order = BlankWakeOrder.new(sound_arrivals)
              out_of_order = order.wake_order_difference || order.entries_outside_wakes_difference
              return out_of_order if out_of_order

              calls = call_routine_bounds(order, blanks)
              latest = ->(moment) { calls.fetch(moment) { latest_in_blank_wake(moment, order, blanks) } }
              ran_to = (frames.(blanks.last) - 1) * @interpreter_frame
            end
            self.class.wake_moments_difference(@interpreter_timed_sounds, made,
                                               latest: latest, ran_to: ran_to)
          end

          # How long after +moment+, the blank wake of one blank, its entries may come: until the
          # code after the wake's return is reached, or the run's end where it stopped inside the
          # wake. A wake nothing was entered for allows none.
          def latest_in_blank_wake(moment, order, blanks)
            frame = moment / @interpreter_frame
            wake = frame.denominator == 1 ? order.wakes[frame - 1] : nil
            return 0 unless wake

            (frames_at(order.wake_end_cycle(wake), blanks) * @interpreter_frame) - moment
          end

          # What each call the game made where it asks is held to, by its moment: the code that
          # follows its routine (BlankWakeOrder#call_limits).
          def call_routine_bounds(order, blanks)
            frames = ->(cycles) { frames_at(cycles, blanks) * @interpreter_frame }
            order.call_limits.to_h { |from, limit| [frames.(from), frames.(limit) - frames.(from)] }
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
