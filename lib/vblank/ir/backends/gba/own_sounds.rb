# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class GBA
        # The game's own `beep`, `noise`, `wave` and `stop_wave` on a sound driver's timer, held to
        # the end of the pass that asked for them and written to the chip at that blank
        # (Reference::SoundProgram#play_own_sound_before).
        #
        # Each distinct sound is a routine of its own, holding the writes the statement would have
        # made where it stood. All of a pass's sounds are written at one blank, so on each voice
        # only the last one asked can be heard: a statement keeps its routine's address in its
        # voice's one slot, the pass's end moves the slots to be struck, and the screen's interrupt
        # at the blank calls what they hold. A pass that runs long strikes at the blank that ends
        # it and not the blank it ran past.
        #
        # One sound stands for all the earlier ones on its voice because each routine writes all
        # that its voice's result depends on: the square voice's and the noise's control and
        # trigger, and for a `wave` the whole of wave memory, the switch, the level and the
        # trigger. A `stop_wave` writes the switch alone. A `wave` it replaces in the same pass is
        # never written, so wave memory holds what it held before, and the next note a song plays
        # on the voice sets its own speakers.
        #
        # ### When a sound is struck by the game itself
        #
        # A timer's handler that waits runs as the game wakes, after that blank's sounds were
        # struck, and the interpreter hears what it asks at once: so that one sound is written at
        # the call, and every other stays in its slot for its own pass's end. That call is marked,
        # so a checked run can hold each sound written there to the call (GBA::WakeMoments).
        class OwnSounds
          # The voices, each with the variable a statement puts its routine in and the one the
          # interrupt takes it from. The order is the order they are struck in.
          Slot = Data.define(:voice, :asked, :due)
          SLOTS = %i[square noise wave].map { |voice| Slot.new(voice, :"__own_#{voice}_asked", :"__own_#{voice}_due") }.freeze
          # 1 where the blank left its sounds to be struck after a wake of the driver's clock.
          STRIKE_AFTER_WAKE = :__own_sounds_strike_after_wake

          PUBLISH = :__own_sounds_publish
          STRIKE = :__own_sounds_strike      # in the interrupt routine, past its return
          STRIKE_EACH = :__own_sounds_each
          STRIKE_ONE = :__own_sounds_one      # in the interrupt routine, past its return
          STRIKE_NOW = :__own_sounds_now
          STRIKE_ASKED = :__own_sounds_strike_asked

          PC = 15
          LR = 14

          # +handlers_wait+ answers whether a timer's handler of the game's waits, which keeps
          # Audio::IN_WAITING_HANDLER. Asked as each statement is written, once that is known.
          def initialize(emitter:, primitives:, placement:, handlers_wait:)
            @handlers_wait = handlers_wait
            @emitter = emitter
            @primitives = primitives
            @placement = placement
            @sounds = {} # what a sound is => [its routine's label, the block that writes it]
          end

          # The variables to set as the game starts.
          def emit_setup
            [*SLOTS.flat_map { |slot| [slot.asked, slot.due] }, STRIKE_AFTER_WAKE].each { |name| emit_store(name, 0) }
          end

          # A statement's sound on +voice+ (one of SLOTS), +sound+ saying what it is: two
          # statements that make the same one share a routine. The block writes it.
          def emit_ask(voice, sound, &writes)
            label, = @sounds[sound] ||= [:"__own_sound_#{@sounds.size}", writes]
            asked = SLOTS.find { |slot| slot.voice == voice }.asked
            @emitter.emit_load_label_address(ACC, label)
            return @primitives.store_var(ACC, asked) unless @handlers_wait.call

            now = @emitter.gensym
            done = @emitter.gensym
            @primitives.load_var(TMP, Audio::IN_WAITING_HANDLER)
            @emitter.emit(ASM.cmp_imm(TMP, 0))
            @emitter.emit_branch(:bcond, now, cond: :ne)
            @primitives.store_var(ACC, asked)
            @emitter.emit_branch(:b, done)
            @emitter.place_label(now)
            @emitter.mark(:own_sound_now)
            @placement.emit_call_cold_routine(STRIKE_NOW)
            @emitter.mark(:own_sound_now_returns)
            @emitter.place_label(done)
          end

          # What has been asked for is struck at the next blank.
          def emit_publish = @placement.emit_call_cold_routine(PUBLISH)

          # The game's own code, where it starts a sound: what it has asked for so far struck now.
          def emit_strike_asked = @placement.emit_call_cold_routine(STRIKE_ASKED)

          # In the screen's interrupt: strike what is published, if anything is.
          def emit_strike_published
            none = @emitter.gensym
            SLOTS.each_with_index do |slot, at|
              @primitives.load_var(at.zero? ? ACC : TMP, slot.due)
              @emitter.emit(ASM.orr_reg_lsl(ACC, ACC, TMP, 0)) unless at.zero?
            end
            @emitter.emit(ASM.cmp_imm(ACC, 0))
            @emitter.emit_branch(:bcond, none, cond: :eq)
            @placement.emit_call_irq_routine(STRIKE)
            @emitter.place_label(none)
          end

          # In the screen's interrupt, on a game whose sound wakes on +driver+, a DriverTimer: the
          # blank's sounds come after every wake due before the blank, whose notes they play over.
          # One still waiting is played by the clock's part of this interrupt, so the strike is
          # left for #emit_strike_after_wake, after it.
          def emit_strike_at_blank(driver)
            waiting = @emitter.gensym
            done = @emitter.gensym
            driver.emit_branch_if_wake_overdue(waiting)
            emit_strike_published
            @emitter.emit_branch(:b, done)
            @emitter.place_label(waiting)
            emit_store(STRIKE_AFTER_WAKE, 1)
            @emitter.place_label(done)
          end

          # After the clock's part of the interrupt routine: the strike a blank left.
          def emit_strike_after_wake
            none = @emitter.gensym
            @primitives.load_var(ACC, STRIKE_AFTER_WAKE)
            @emitter.emit(ASM.cmp_imm(ACC, 0))
            @emitter.emit_branch(:bcond, none, cond: :eq)
            emit_store(STRIKE_AFTER_WAKE, 0)
            emit_strike_published
            @emitter.place_label(none)
          end

          # Emitted inside the interrupt routine, past its return, so a checked run can see the
          # processor enter and leave it (GBA::WakeMoments).
          def emit_interrupt_routine
            e = @emitter
            e.place_label(STRIKE)
            e.emit(ASM.push(LR))
            e.mark(:own_sounds)
            @placement.emit_call_cold_routine(STRIKE_EACH)
            e.mark(:own_sounds_returns)
            e.emit(ASM.pop(PC))
            emit_one_routine
          end

          # The routines kept in the cartridge, after every statement has said its sound.
          # +starts_here+: the game starts a sound where it asks, which strikes these first.
          def emit_routines(starts_here:)
            emit_publish_routine
            emit_strike_now_routine
            emit_strike_asked_routine if starts_here
            emit_each_routine
            @sounds.each_value { |label, writes| emit_sound_routine(label, writes) }
          end

          private

          def emit_store(name, number)
            @emitter.emit(ASM.load_immediate(ACC, number))
            @primitives.store_var(ACC, name)
          end

          # PUBLISH: each sound asked for moved to be struck. Interrupts are held off for all of
          # them at once: a blank that came between two would strike one pass's sounds over two.
          def emit_publish_routine
            e = @emitter
            e.place_label(PUBLISH)
            e.emit(ASM.push(LR))
            emit_hold_off_interrupts
            SLOTS.each do |slot|
              none = e.gensym
              @primitives.load_var(ACC, slot.asked)
              e.emit(ASM.cmp_imm(ACC, 0))
              e.emit_branch(:bcond, none, cond: :eq)
              @primitives.store_var(ACC, slot.due)
              emit_store(slot.asked, 0)
              e.place_label(none)
            end
            emit_let_interrupts_back
            e.emit(ASM.pop(PC))
          end

          # STRIKE_ONE: the sound routine in ACC played once, marked as the strikes are.
          def emit_one_routine
            e = @emitter
            e.place_label(STRIKE_ONE)
            e.emit(ASM.push(4, LR))
            e.emit(ASM.mov_reg(4, ACC))
            e.mark(:own_sounds)
            e.emit_call_through(4)
            e.mark(:own_sounds_returns)
            e.emit(ASM.pop(4, PC))
          end

          # STRIKE_ASKED, from the game's code: what it has asked for moved to be struck and
          # struck at once, interrupts held off. Gives back everything the game may hold.
          def emit_strike_asked_routine
            e = @emitter
            e.place_label(STRIKE_ASKED)
            e.emit(ASM.push(*Audio::GAME_CALL_KEEPS))
            emit_hold_off_interrupts
            e.emit_branch(:bl, PUBLISH)
            emit_strike_published
            emit_let_interrupts_back
            keeps = Audio::GAME_CALL_KEEPS - [LR]
            e.emit(ASM.pop(*keeps, PC))
          end

          # STRIKE_NOW, from a waiting handler's code: the sound routine in ACC played here,
          # interrupts held off so the blank's strike does not come between its writes. Gives
          # back everything the game may hold.
          def emit_strike_now_routine
            e = @emitter
            e.place_label(STRIKE_NOW)
            e.emit(ASM.push(*Audio::GAME_CALL_KEEPS))
            e.emit(ASM.mov_reg(4, ACC))
            emit_hold_off_interrupts
            e.emit(ASM.mov_reg(ACC, 4))
            @placement.emit_call_irq_routine(STRIKE_ONE)
            emit_let_interrupts_back
            keeps = Audio::GAME_CALL_KEEPS - [LR]
            e.emit(ASM.pop(*keeps, PC))
          end

          # STRIKE_EACH: the sound in each voice's slot, played once.
          def emit_each_routine
            e = @emitter
            e.place_label(STRIKE_EACH)
            e.emit(ASM.push(4, LR))
            SLOTS.each do |slot|
              none = e.gensym
              @primitives.load_var(4, slot.due)
              e.emit(ASM.cmp_imm(4, 0))
              e.emit_branch(:bcond, none, cond: :eq)
              emit_store(slot.due, 0)
              e.emit_call_through(4)
              e.place_label(none)
            end
            e.emit(ASM.pop(4, PC))
          end

          def emit_sound_routine(label, writes)
            @emitter.place_label(label)
            @emitter.emit(ASM.push(LR))
            writes.call
            @emitter.emit(ASM.pop(PC))
          end

          # Interrupts off, with whether they were on kept on the stack.
          def emit_hold_off_interrupts
            e = @emitter
            e.emit(ASM.load_immediate(TMP, VBlank::Console::Hardware::REG_IME))
            e.emit(ASM.load_halfword(ADDR, TMP))
            e.emit(ASM.push(ADDR))
            e.emit(ASM.load_immediate(ADDR, 0))
            e.emit(ASM.store_halfword(ADDR, TMP))
          end

          def emit_let_interrupts_back
            e = @emitter
            e.emit(ASM.pop(2))
            e.emit(ASM.load_immediate(TMP, VBlank::Console::Hardware::REG_IME))
            e.emit(ASM.store_halfword(2, TMP))
          end
        end
      end
    end
  end
end
