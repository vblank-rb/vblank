# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class GBA
        # The clock of a game whose sound driver's every wake falls on a blank, once a frame or
        # once every few: the screen's own interrupt plays each wake, as the common driver of the
        # console's games is called (MusicPlayer2000: pret/pokeemerald, src/main.c VBlankIntr
        # calling m4aSoundMain), and no hardware timer is claimed.
        #
        # ### Why no timer
        #
        # A timer counts in steps of 1024 cycles (GBATEK, "GBA Timers"), and a frame is not a
        # whole number of them, so a timer aimed at a blank is raised within a step of it, on
        # either side. Early is by the emulator's rule that a timer starts on the last step of its
        # prescaler (mGBA, src/gba/timer.c); the console's documents do not say that it comes
        # early. Either way, a timer does not fix the order of a wake and the blank's own work.
        # Played from the blank's interrupt, the order is fixed: the wake, then the note shapes
        # and the mix.
        #
        # ### When the clock starts
        #
        # Blank 1 is the blank that ends the pass that sets the game up, so the clock is started by
        # the first screen interrupt after the game's first pass has published its requests. The
        # blank's interrupt is taken while a timer's handler runs, so a busy pass or a long handler
        # loses no blank and no wake.
        class DriverBlankClock
          # Whether every wake of +program+'s driver falls on a blank: its wakes a whole number of
          # frames apart, the first on a blank too, and the game never moving its clock.
          def self.covers?(program)
            timeline = IR::SoundTimeline.of(program)
            frame = program.described_console.cycles_a_frame
            timeline.timer? && (timeline.wake_period % frame).zero? && (Rational(timeline.first_wake) % frame).zero?
          end

          # The variables a clock keeps, out of DriverTimer's, which the requests and the player
          # read by those names.
          VARIABLES = (DriverTimer::VARIABLES - [DriverTimer::SLACK, DriverTimer::LOOK]).freeze

          # Cycles of a line, the unit the requests count a wake's moment in, and the lines of a
          # frame, which a request at a row past the frame is counted into.
          attr_reader :line_units, :lines_a_frame

          def initialize(program:, emitter:, primitives:)
            @emitter = emitter
            @primitives = primitives
            console = program.described_console
            timeline = IR::SoundTimeline.of(program)
            @line_units = console.cycles_a_line
            @lines_a_frame = console.cycles_a_frame / console.cycles_a_line
            @period_frames = (timeline.wake_period / console.cycles_a_frame).to_i
            @first_frame = (Rational(timeline.first_wake) / console.cycles_a_frame).to_i
          end

          # No interrupt of its own: the screen's is on for the game's wait already.
          def interrupt_bit = 0

          def display_announces = 0

          # The kind of raise the emulator records for this clock's interrupt.
          def raise_kind = :vblank

          # The variables to set as the game starts.
          def emit_setup
            @emitter.emit(ASM.load_immediate(ACC, 0))
            VARIABLES.each { |name| @primitives.store_var(ACC, name) }
          end

          # In the screen's interrupt: the blank counted, or the clock started at blank 1, and every
          # wake due by it played by the block, which writes one wake of the program.
          def emit_blank
            e = @emitter
            off, due, done = Array.new(3) { e.gensym }
            e.mark(:blank_answered) # which interrupt answered this blank, for GBA::WakeMoments
            load(ACC, DriverTimer::ON)
            e.emit(ASM.cmp_imm(ACC, 0))
            e.emit_branch(:bcond, off, cond: :eq)
            load(ACC, DriverTimer::VBLANKS)
            e.emit(ASM.add_imm(ACC, ACC, 1))
            @primitives.store_var(ACC, DriverTimer::VBLANKS)
            e.emit_branch(:b, due)
            e.place_label(off)
            load(ACC, DriverTimer::PASS_PUBLISHED)
            e.emit(ASM.cmp_imm(ACC, 0))
            e.emit_branch(:bcond, done, cond: :eq)
            e.mark(:clock_started)
            store_number(DriverTimer::ON, 1)
            store_number(DriverTimer::VBLANKS, 1)
            store_number(DriverTimer::WAKE_FRAME, @first_frame)
            store_number(DriverTimer::INTO, 0)
            e.place_label(due)
            load(ACC, DriverTimer::WAKE_FRAME)
            load(TMP, DriverTimer::VBLANKS)
            e.emit(ASM.cmp_reg(ACC, TMP))
            e.emit_branch(:bcond, done, cond: :gt)
            e.mark(:wake)
            yield
            e.mark(:wake_returns)
            e.emit_branch(:b, due)
            e.place_label(done)
          end

          # The game's wait has come back: the pass that starts now starts at this blank.
          def emit_pass_started
            load(ACC, DriverTimer::VBLANKS)
            @primitives.store_var(ACC, DriverTimer::START_FRAME)
          end

          # A wake has no timer's period to write.
          def emit_next_period; end

          # The next wake's moment moved on a wake.
          def emit_move_on
            load(ACC, DriverTimer::WAKE_FRAME)
            @emitter.emit(ASM.load_immediate(TMP, @period_frames))
            @emitter.emit(ASM.add_reg(ACC, ACC, TMP))
            @primitives.store_var(ACC, DriverTimer::WAKE_FRAME)
          end

          def emit_routines; end

          private

          def load(reg, name) = @primitives.load_var(reg, name)

          def store_number(name, number)
            @emitter.emit(ASM.load_immediate(ACC, number))
            @primitives.store_var(ACC, name)
          end
        end
      end
    end
  end
end
