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
        # struck, and the interpreter hears what it asks at once: so it is written at the call.
        class OwnSounds
          # The voices, each with the variable a statement puts its routine in and the one the
          # interrupt takes it from. The order is the order they are struck in.
          Slot = Data.define(:voice, :asked, :due)
          SLOTS = %i[square noise wave].map { |voice| Slot.new(voice, :"__own_#{voice}_asked", :"__own_#{voice}_due") }.freeze
          # 1 while the game sleeps at the end of a pass: what has been asked by then is part of
          # that pass, and is struck at the blank that ends it.
          WAITING = :__own_sounds_waiting
          # Not nought while a timer's handler that waits is running.
          IN_HANDLER = :__own_sounds_in_handler
          # 1 where the blank left its sounds to be struck after a wake of the driver's clock.
          STRIKE_OWED = :__own_sounds_strike_owed

          ASK = :__own_sounds_ask
          PUBLISH = :__own_sounds_publish
          STRIKE = :__own_sounds_strike      # in the interrupt routine, past its return
          STRIKE_EACH = :__own_sounds_each
          STRIKE_ALL = :__own_sounds_all

          PC = 15
          LR = 14

          def initialize(emitter:, primitives:, placement:)
            @emitter = emitter
            @primitives = primitives
            @placement = placement
            @sounds = {} # what a sound is => [its routine's label, the block that writes it]
          end

          # The variables to set as the game starts.
          def emit_setup
            [*SLOTS.flat_map { |slot| [slot.asked, slot.due] }, WAITING, IN_HANDLER, STRIKE_OWED].each { |name| emit_store(name, 0) }
          end

          # A statement's sound on +voice+ (one of SLOTS), +sound+ saying what it is: two
          # statements that make the same one share a routine. The block writes it.
          def emit_ask(voice, sound, &writes)
            label, = @sounds[sound] ||= [:"__own_sound_#{@sounds.size}", writes]
            @emitter.emit_load_label_address(ACC, label)
            @primitives.store_var(ACC, SLOTS.find { |slot| slot.voice == voice }.asked)
            @placement.emit_call_cold_routine(ASK)
          end

          # The pass is over: what it asked for is struck at the next blank. Written where the game
          # waits, ahead of the sleep.
          def emit_pass_ended
            emit_publish
            emit_store(WAITING, 1)
          end

          # The wait is over.
          def emit_pass_begun = emit_store(WAITING, 0)

          # What has been asked for is struck at the next blank.
          def emit_publish = @placement.emit_call_cold_routine(PUBLISH)

          # The block, which runs the timers' handlers that wait, with what they ask for written
          # at the call.
          def emit_in_handler
            emit_handlers_under_way(1)
            yield
            emit_handlers_under_way(-1)
          end

          # The block, which runs a timer's handler in its interrupt. What it asks is held for
          # the pass's end, whatever it has interrupted.
          def emit_in_interrupt_handler
            @primitives.load_var(ACC, IN_HANDLER)
            @emitter.emit(ASM.push(ACC))
            emit_store(IN_HANDLER, 0)
            yield
            @emitter.emit(ASM.pop(ACC))
            @primitives.store_var(ACC, IN_HANDLER)
          end

          # In the screen's interrupt: strike what is published, if anything is.
          def emit_strike_published
            awake = @emitter.gensym
            @primitives.load_var(ACC, WAITING)
            @emitter.emit(ASM.cmp_imm(ACC, 0))
            @emitter.emit_branch(:bcond, awake, cond: :eq)
            emit_publish
            @emitter.place_label(awake)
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
          # left for #emit_strike_owed, after it.
          def emit_strike_at_blank(driver)
            waiting = @emitter.gensym
            done = @emitter.gensym
            driver.emit_branch_if_wake_overdue(waiting)
            emit_strike_published
            @emitter.emit_branch(:b, done)
            @emitter.place_label(waiting)
            emit_store(STRIKE_OWED, 1)
            @emitter.place_label(done)
          end

          # After the clock's part of the interrupt routine: the strike a blank left.
          def emit_strike_owed
            none = @emitter.gensym
            @primitives.load_var(ACC, STRIKE_OWED)
            @emitter.emit(ASM.cmp_imm(ACC, 0))
            @emitter.emit_branch(:bcond, none, cond: :eq)
            emit_store(STRIKE_OWED, 0)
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
          end

          # The routines kept in the cartridge, after every statement has said its sound.
          def emit_routines
            emit_ask_routine
            emit_publish_routine
            emit_strike_all_routine
            emit_each_routine
            @sounds.each_value { |label, writes| emit_sound_routine(label, writes) }
          end

          private

          def emit_store(name, number)
            @emitter.emit(ASM.load_immediate(ACC, number))
            @primitives.store_var(ACC, name)
          end

          def emit_handlers_under_way(change)
            @primitives.load_var(ACC, IN_HANDLER)
            @emitter.emit(change.positive? ? ASM.add_imm(ACC, ACC, change) : ASM.sub_imm(ACC, ACC, -change))
            @primitives.store_var(ACC, IN_HANDLER)
          end

          # ASK: after a statement's sound is in its slot.
          def emit_ask_routine
            e = @emitter
            held = e.gensym
            e.place_label(ASK)
            e.emit(ASM.push(LR))
            @primitives.load_var(ACC, IN_HANDLER)
            e.emit(ASM.cmp_imm(ACC, 0))
            e.emit_branch(:bcond, held, cond: :eq)
            e.emit_branch(:bl, STRIKE_ALL)
            e.place_label(held)
            e.emit(ASM.pop(PC))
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

          # STRIKE_ALL, from the game's own code: publish everything and strike it, interrupts
          # held off so the blank does not strike it too. Gives back everything the game may hold.
          def emit_strike_all_routine
            e = @emitter
            e.place_label(STRIKE_ALL)
            e.emit(ASM.push(*Audio::GAME_CALL_KEEPS))
            emit_hold_off_interrupts
            emit_publish
            @placement.emit_call_irq_routine(STRIKE)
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
