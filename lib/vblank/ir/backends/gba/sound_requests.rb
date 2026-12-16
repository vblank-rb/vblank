# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class GBA
        # What the game asks of its sound program, kept in a list in memory until the program picks
        # it up. The game never changes the player's state itself: it adds a request to the list,
        # the wait at the end of its pass publishes what the pass added, and the program acts on
        # what is published as it wakes (Audio). So a request made early in a pass that takes
        # several frames is heard from the blank that ends the pass, as the interpreter says
        # (IR::SoundTimeline#plain_stamp_frame), and not from the first blank to come by.
        #
        # ### Who touches the list
        #
        # The game adds to it and publishes it; the program's interrupt takes requests off the front
        # and moves the rest down. So the game holds interrupts off from the read of the count to
        # the last write of what it changes, or a wake between the two would move the list under it.
        # A list with no room left is acted on whole before the request that found it full is added:
        # early for what was in it, and never lost.
        class SoundRequests
          include Console::Hardware

          # A request is one word: its kind in the low byte and what it names above that.
          SONG = 1   # ...the tune's number
          STOP = 2
          EFFECT = 3 # ...the effect's place in the table
          HOLD = 4   # ...1 to hold the tune, 0 to let it go
          VOLUME = 5 # ...the music volume

          CAPACITY = 32
          # Each entry's room: the request, and a word after it for the moment it is due.
          ENTRY_SHIFT = 3
          BYTES = CAPACITY << ENTRY_SHIFT

          ASKED = :__sound_requests_asked         # How many the list holds
          PUBLISHED = :__sound_requests_published # ...and how many of those, at the front, may be picked up
          # The music volume the program plays at, and the one the game last sent it.
          LEVEL_HEARD = :__sound_level_heard
          LEVEL_SENT = :__sound_level_sent
          # Counted up each time the game starts a sound where it asks (`this_frame: true`), for a
          # reader of the running cartridge to tell those starts from the program's own.
          STARTED_HERE = :__sound_started_here

          SEND = :__sound_request_send
          PUBLISH = :__sound_requests_publish
          PICK_UP = :__sound_requests_pick_up
          DRAIN = :__sound_requests_drain
          ACT_ON_FIRST = :__sound_requests_act
          ACT_ON_ONE = :__sound_request_act_on_one

          PC = 15
          LR = 14

          # +scales+: the game moves its music volume. The block writes the steps that act on a
          # request for a sound effect, given its place in the table in r1; nil in a game with none.
          def initialize(emitter:, primitives:, placement:, memory:, scales:, &emit_effect_ask)
            @emitter = emitter
            @primitives = primitives
            @placement = placement
            @scales = scales
            @emit_effect_ask = emit_effect_ask
            @memory = memory
          end

          # The variables to set as the game starts.
          def emit_setup
            store_number(ASKED, 0)
            store_number(PUBLISHED, 0)
            return unless @scales

            store_number(LEVEL_HEARD, IR::Tunes::FULL_LEVEL)
            store_number(LEVEL_SENT, IR::Tunes::FULL_LEVEL)
          end

          # Add a request of +kind+ that names +number+.
          def emit_send(kind, number = 0)
            @emitter.emit(ASM.load_immediate(ACC, kind | (number << 8)))
            call_send
          end

          # ...or one whose number the game has worked out, in ACC.
          def emit_send_worked_out(kind)
            @emitter.emit(ASM.lsl_imm(ACC, ACC, 8))
            @emitter.emit(ASM.orr_imm(ACC, ACC, kind))
            call_send
          end

          # Act on everything asked for so far, here, for a sound the game starts where it asks.
          def emit_drain_to_start_here
            @primitives.load_var(ACC, STARTED_HERE)
            @emitter.emit(ASM.add_imm(ACC, ACC, 1))
            @primitives.store_var(ACC, STARTED_HERE)
            @placement.emit_call_cold_routine(DRAIN)
          end

          # The pass is over: what it asked for may be picked up. Written where the game waits.
          def emit_pass_ended
            @placement.emit_call_cold_routine(PUBLISH)
          end

          # In the program's interrupt: pick up what is published, if anything is.
          def emit_pick_up_published
            none = @emitter.gensym
            @primitives.load_var(ACC, PUBLISHED)
            @emitter.emit(ASM.cmp_imm(ACC, 0))
            @emitter.emit_branch(:bcond, none, cond: :eq)
            @placement.emit_call_cold_routine(PICK_UP)
            @emitter.place_label(none)
          end

          # The routines, kept in the cartridge. The list is claimed here, after everything that is
          # claimed as the program is prepared, so it moves none of those, and its address is
          # loaded in a fixed number of instructions, so where it lands costs nothing different.
          def emit_routines
            @list = @memory.alloc_roomy(BYTES, Memory::Purpose.framework("the sound program's requests"))
            emit_send_routine
            emit_publish_routine
            emit_pick_up_routine
            emit_drain_routine
            emit_act_routines
          end

          private

          def call_send = @placement.emit_call_cold_routine(SEND)

          def store_number(name, number)
            @emitter.emit(ASM.load_immediate(ACC, number))
            @primitives.store_var(ACC, name)
          end

          # Interrupts off, with whether they were on kept on the stack.
          def emit_hold_off_interrupts
            e = @emitter
            e.emit(ASM.load_immediate(TMP, REG_IME))
            e.emit(ASM.load_halfword(ADDR, TMP))
            e.emit(ASM.push(ADDR))
            e.emit(ASM.load_immediate(ADDR, 0))
            e.emit(ASM.store_halfword(ADDR, TMP))
          end

          def emit_let_interrupts_back
            e = @emitter
            e.emit(ASM.pop(2))
            e.emit(ASM.load_immediate(TMP, REG_IME))
            e.emit(ASM.store_halfword(2, TMP))
          end

          # SEND: the request in ACC added to the end of the list. Keeps r4 and up.
          def emit_send_routine
            e = @emitter
            room = e.gensym
            e.place_label(SEND)
            e.emit(ASM.push(4, LR))
            e.emit(ASM.mov_reg(4, ACC))
            emit_hold_off_interrupts
            @primitives.load_var(ACC, ASKED)
            e.emit(ASM.cmp_imm(ACC, CAPACITY))
            e.emit_branch(:bcond, room, cond: :lt)
            e.emit_branch(:bl, DRAIN)
            e.emit(ASM.load_immediate(ACC, 0))
            e.place_label(room)
            e.emit(ASM.load_immediate_fixed(TMP, @list))
            e.emit(ASM.add_reg_lsl(TMP, TMP, ACC, ENTRY_SHIFT))
            e.emit(ASM.str(4, TMP))
            e.emit(ASM.add_imm(ACC, ACC, 1))
            @primitives.store_var(ACC, ASKED)
            emit_let_interrupts_back
            e.emit(ASM.pop(4, PC))
          end

          # PUBLISH: the music volume added where the pass moved it, and everything on the list
          # published. The volume counts as sent only once it is on the list.
          def emit_publish_routine
            e = @emitter
            e.place_label(PUBLISH)
            e.emit(ASM.push(LR))
            if @scales
              same = e.gensym
              @primitives.load_var(ACC, IR::Tunes::LEVEL)
              @primitives.load_var(TMP, LEVEL_SENT)
              e.emit(ASM.cmp_reg(ACC, TMP))
              e.emit_branch(:bcond, same, cond: :eq)
              e.emit(ASM.push(ACC))
              e.emit(ASM.lsl_imm(ACC, ACC, 8))
              e.emit(ASM.orr_imm(ACC, ACC, VOLUME))
              e.emit_branch(:bl, SEND)
              e.emit(ASM.pop(ACC))
              @primitives.store_var(ACC, LEVEL_SENT)
              e.place_label(same)
            end
            none = e.gensym
            @primitives.load_var(ACC, ASKED)
            e.emit(ASM.cmp_imm(ACC, 0))
            e.emit_branch(:bcond, none, cond: :eq)
            emit_hold_off_interrupts
            @primitives.load_var(ACC, ASKED)
            @primitives.store_var(ACC, PUBLISHED)
            emit_let_interrupts_back
            e.place_label(none)
            e.emit(ASM.pop(PC))
          end

          # PICK_UP, in the program's interrupt: the published requests acted on in the order sent
          # and taken off the front, and what is behind them moved down.
          def emit_pick_up_routine
            e = @emitter
            move = e.gensym
            done = e.gensym
            e.place_label(PICK_UP)
            e.emit(ASM.push(4, 5, 6, LR))
            @primitives.load_var(4, PUBLISHED)
            e.emit_branch(:bl, ACT_ON_FIRST)
            @primitives.load_var(5, ASKED)
            e.emit(ASM.sub_reg(5, 5, 4))
            @primitives.store_var(5, ASKED)
            e.emit(ASM.load_immediate(ACC, 0))
            @primitives.store_var(ACC, PUBLISHED)
            e.emit(ASM.load_immediate_fixed(TMP, @list))
            e.emit(ASM.add_reg_lsl(2, TMP, 4, ENTRY_SHIFT))
            e.place_label(move)
            e.emit(ASM.cmp_imm(5, 0))
            e.emit_branch(:bcond, done, cond: :eq)
            [0, 4].each do |word|
              e.emit(ASM.ldr_offset(ACC, 2, word))
              e.emit(ASM.str_offset(ACC, TMP, word))
            end
            e.emit(ASM.add_imm(2, 2, 1 << ENTRY_SHIFT))
            e.emit(ASM.add_imm(TMP, TMP, 1 << ENTRY_SHIFT))
            e.emit(ASM.sub_imm(5, 5, 1))
            e.emit_branch(:b, move)
            e.place_label(done)
            e.emit(ASM.pop(4, 5, 6, PC))
          end

          # DRAIN: the whole list acted on, published or not, with interrupts held off.
          def emit_drain_routine
            e = @emitter
            e.place_label(DRAIN)
            e.emit(ASM.push(4, LR))
            emit_hold_off_interrupts
            @primitives.load_var(4, ASKED)
            e.emit_branch(:bl, ACT_ON_FIRST)
            e.emit(ASM.load_immediate(ACC, 0))
            @primitives.store_var(ACC, ASKED)
            @primitives.store_var(ACC, PUBLISHED)
            emit_let_interrupts_back
            e.emit(ASM.pop(4, PC))
          end

          # ACT_ON_FIRST: the first r4 requests acted on. Keeps r4 and up.
          # ACT_ON_ONE: the request in ACC acted on.
          def emit_act_routines
            e = @emitter
            each = e.gensym
            out = e.gensym
            e.place_label(ACT_ON_FIRST)
            e.emit(ASM.push(5, LR))
            e.emit(ASM.load_immediate(5, 0))
            e.place_label(each)
            e.emit(ASM.cmp_reg(5, 4))
            e.emit_branch(:bcond, out, cond: :ge)
            e.emit(ASM.load_immediate_fixed(TMP, @list))
            e.emit(ASM.add_reg_lsl(TMP, TMP, 5, ENTRY_SHIFT))
            e.emit(ASM.ldr(ACC, TMP))
            e.emit_branch(:bl, ACT_ON_ONE)
            e.emit(ASM.add_imm(5, 5, 1))
            e.emit_branch(:b, each)
            e.place_label(out)
            e.emit(ASM.pop(5, PC))

            e.place_label(ACT_ON_ONE)
            e.emit(ASM.push(4, 5, 6, 7, 8, LR))
            e.emit(ASM.lsr_imm(TMP, ACC, 8))
            e.emit(ASM.and_imm(ACC, ACC, 0xFF))
            done = e.gensym
            act_on(SONG, done) { @primitives.store_var(TMP, Audio::MUSIC_WANTED) }
            act_on(STOP, done) do
              e.emit(ASM.load_immediate(ACC, 0))
              @primitives.store_var(ACC, Audio::MUSIC_WANTED)
              @primitives.load_var(ACC, Audio::MUSIC_STOPS)
              e.emit(ASM.add_imm(ACC, ACC, 1))
              @primitives.store_var(ACC, Audio::MUSIC_STOPS)
            end
            act_on(HOLD, done) { @primitives.store_var(TMP, Audio::MUSIC_HELD) }
            act_on(VOLUME, done) { @primitives.store_var(TMP, LEVEL_HEARD) } if @scales
            act_on(EFFECT, done) { @emit_effect_ask.call } if @emit_effect_ask
            e.place_label(done)
            e.emit(ASM.pop(4, 5, 6, 7, 8, PC))
          end

          def act_on(kind, done)
            other = @emitter.gensym
            @emitter.emit(ASM.cmp_imm(ACC, kind))
            @emitter.emit_branch(:bcond, other, cond: :ne)
            yield
            @emitter.emit_branch(:b, done)
            @emitter.place_label(other)
          end
        end
      end
    end
  end
end
