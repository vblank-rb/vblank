# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class GBA
        # A copy of the console's colour memory in the roomy memory, which every colour the running game moves
        # is written into, and which the screen's interrupt copies into the console's colour memory in the gap.
        #
        # ### Why
        #
        # The console's colour memory is safe to write only while nothing is drawn (GBATEK, "Memory Access
        # Timing" and "LCD VRAM, Palette and OAM Access"): a colour written part way down a picture shows
        # from the line being drawn on, so the rows above show the old colours and the rows below the new. A
        # tint, a fade and a screen sending its colours walk hundreds of entries, and a pass that has done
        # other work first starts the walk late, so it ran on past the gap and tore the picture, the backdrop
        # included. The walk now works its colours out into this copy at whatever time the pass reaches it,
        # and the copy goes across in one step in the gap, where it cannot tear.
        #
        # ### When the copy goes across
        #
        # A pass that ends inside the gap copies at its end, so what it worked out is shown on the same frame
        # it always was. A pass that ends outside the gap leaves it to the screen's interrupt, which copies at
        # the start of the next gap. A pass still running when that gap starts is not copied from, since
        # what it has written so far is half of a walk: its end copies, if it ends in the gap, or the gap
        # after it does.
        #
        # A tear-free screen shows the picture a pass drew at the page flip after it, so
        # its colours wait for the gap of that flip: the interrupt copies them there, and
        # the pass's end does not. A copy at the end of a quick pass would colour the page
        # on show, which is the last pass's. A late page shown at once has no gap to wait
        # for, so its colours are copied as it is shown (#emit_copy_for_late_page).
        #
        # ### When nothing moved
        #
        # Each write into the copy marks it as changed, and a copy goes across only while the mark is set,
        # then clears it. A game whose colours are still, and a frame after a fade has finished, copy
        # nothing.
        #
        # ### Where the game stops
        #
        # A game that halts, or stops on a fault, never reaches another wait, so its last pass is marked as
        # ended where it stops (#emit_pass_ended_for_stop): the interrupt then copies what it drew.
        #
        # ### What it costs
        #
        # One kilobyte of the roomy memory, and about twenty instructions in the interrupt and at the end of
        # each pass. The block copy itself, run only on a frame whose colours moved, takes a row or two of the gap
        # (see LAST_COPY_LINE). Each write into the copy is marked by six instructions where the write
        # is set up. A game that moves no colours builds the same bytes as before.
        class PaletteShadow
          include Console::Hardware

          # The console's colour memory: 256 background colours, then 256 sprite colours, two bytes each.
          BYTES = 0x400

          # Whether the game's pass is running, 1, or has reached its wait, 0. The interrupt copies only in a
          # pass that has reached its wait.
          PASS_RUNNING = :__palette_pass_running

          # Whether the copy holds colours the console's colour memory has not been given yet, 1, or not, 0.
          CHANGED = :__palette_changed

          # Where the gap starts and the last line a copy is begun on, so one begun late in the gap is not
          # still going at the first picture row, even when an interrupt delays it. Begun as the gap starts, the
          # copy was seen in the emulator to take no more than three rows (the roomy memory is 16 bits
          # wide with wait states, so a couple of rows and not less), and the gap is 68 rows long: the margin is
          # far more than the copy needs.
          GAP_START = SCREEN_HEIGHT
          LAST_COPY_LINE = 214

          # The words one pass of the copy moves, in registers 3 to 10, and what it keeps for its caller.
          BLOCK_WORDS = 8
          BLOCK_REGISTERS = (3..10).to_a.freeze
          SAVED_REGISTERS = (2..10).to_a.freeze

          attr_reader :base

          def initialize(emitter:, primitives:)
            @emitter = emitter
            @primitives = primitives
            @base = nil
          end

          # Keep the copy at +base+, in the roomy memory.
          def use_at(base)
            @base = base
          end

          def active? = !@base.nil?

          # Where a write meant for +address+ goes: the same place in the copy when it is in the colour
          # memory, and +address+ itself otherwise. A write into the copy is marked as a change, by code
          # placed here, ahead of the instructions that set the write up.
          def written_at(address)
            return address unless @base && address.is_a?(Integer) && address >= PALETTE_START && address < PALETTE_START + BYTES

            emit_mark_changed
            @base + (address - PALETTE_START)
          end

          # At power-on, before anything writes a colour: the copy is what the colour memory holds, so entries
          # nothing writes stay as they were.
          def emit_boot_copy
            return unless active?

            @primitives.emit_start_copy_engine(from: PALETTE_START, to: @base, control: (BYTES / 2) | DMA_ENABLE)
            @primitives.store_word_immediate(1, @primitives.var_addr(PASS_RUNNING)) # setting up is a pass
            @primitives.store_word_immediate(0, @primitives.var_addr(CHANGED)) # the copy is the colour memory
          end

          # The pass has reached its wait. What it wrote is whole, so the interrupt may copy it; and where the
          # pass ended inside the gap, it is copied now, if anything is waiting to be.
          # The block is what is done once the colours are across: the layers a sending held off come on.
          # +turns_pages+ says the game has a tear-free screen, on which the copy is left to the
          # interrupt while such a screen is up.
          #
          # Colours still to copy on such a screen leave the layers held off as they are, as
          # a pass that ends outside the gap does.
          def emit_pass_ended(turns_pages: false)
            return unless active?

            @primitives.store_word_immediate(0, @primitives.var_addr(PASS_RUNNING))
            outside = @emitter.gensym
            nothing_to_copy = @emitter.gensym
            @emitter.emit_number(TMP, REG_VCOUNT)
            @emitter.emit(ASM.load_halfword(ACC, TMP))
            @emitter.emit(ASM.cmp_imm(ACC, GAP_START))
            @emitter.emit_branch(:bcond, outside, cond: :lo)
            @emitter.emit(ASM.cmp_imm(ACC, LAST_COPY_LINE))
            @emitter.emit_branch(:bcond, outside, cond: :hs)
            @primitives.load_var(ACC, CHANGED)
            @emitter.emit(ASM.cmp_imm(ACC, 0))
            @emitter.emit_branch(:bcond, nothing_to_copy, cond: :eq)
            if turns_pages
              @primitives.load_var(ACC, MODE_STATE)
              @emitter.emit(ASM.cmp_imm(ACC, MODE_BUFFERED))
              @emitter.emit_branch(:bcond, outside, cond: :eq)
            end
            emit_copy
            @emitter.place_label(nothing_to_copy)
            yield # the colours are across, or none were waiting: what a sending held off comes on
            @emitter.place_label(outside)
          end

          # Where the game stops for good, on a halt or a fault: the pass it was in is over, so the interrupt
          # may copy what it drew.
          def emit_pass_ended_for_stop
            return unless active?

            @primitives.store_word_immediate(0, @primitives.var_addr(PASS_RUNNING))
          end

          # A late page shown at once in the gap takes its colours with it: copy what is
          # waiting, where the gap has room for it, and branch to +wait+ where it has not.
          # +line+ holds the line the screen is on, and is kept.
          def emit_copy_for_late_page(wait, line:)
            return unless active?

            none = @emitter.gensym
            @primitives.load_var(ACC, CHANGED)
            @emitter.emit(ASM.cmp_imm(ACC, 0))
            @emitter.emit_branch(:bcond, none, cond: :eq)
            @emitter.emit(ASM.cmp_imm(line, LAST_COPY_LINE))
            @emitter.emit_branch(:bcond, wait, cond: :hs)
            emit_copy
            @emitter.place_label(none)
          end

          # Send the copy now, for colours that belong to the picture already up. Called in the
          # gap; branches to +too_late+ where too little of it is left. Keeps the two scratch
          # registers and uses no flags of the caller's.
          def emit_copy_in_gap(too_late)
            @emitter.emit_number(TMP, REG_VCOUNT)
            @emitter.emit(ASM.load_halfword(TMP, TMP))
            @emitter.emit(ASM.cmp_imm(TMP, LAST_COPY_LINE))
            @emitter.emit_branch(:bcond, too_late, cond: :hs)
            @emitter.emit(ASM.push(ACC, TMP))
            emit_copy
            @emitter.emit(ASM.pop(ACC, TMP))
          end

          # Branch to +label+ when the copy holds colours not yet sent. A late page is not
          # shown at once part way down the picture then, since its colours cannot be copied
          # there without tearing.
          def emit_branch_if_changed(label)
            return unless active?

            @primitives.load_var(ACC, CHANGED)
            @emitter.emit(ASM.cmp_imm(ACC, 0))
            @emitter.emit_branch(:bcond, label, cond: :ne)
          end

          # The wait is over and the next pass begins.
          def emit_pass_begun
            return unless active?

            @primitives.store_word_immediate(1, @primitives.var_addr(PASS_RUNNING))
          end

          # In the screen's interrupt, as the gap starts: the copy goes across unless the pass is still running.
          # The block is what is done once the colours are across (see #emit_pass_ended).
          def emit_copy_in_interrupt
            return unless active?

            skip = @emitter.gensym
            nothing_to_copy = @emitter.gensym
            @primitives.load_var(ACC, PASS_RUNNING)
            @emitter.emit(ASM.cmp_imm(ACC, 0))
            @emitter.emit_branch(:bcond, skip, cond: :ne)
            @primitives.load_var(ACC, CHANGED)
            @emitter.emit(ASM.cmp_imm(ACC, 0))
            @emitter.emit_branch(:bcond, nothing_to_copy, cond: :eq)
            emit_copy
            @emitter.place_label(nothing_to_copy)
            yield # a hold with no colours waiting must still be lifted, or nothing ever lifts it
            @emitter.place_label(skip)
          end

          private

          # The whole copy into the colour memory, eight words at a time by the processor, and registers 2 to 10
          # kept on the stack around it. The processor copies, not a copying engine, because the engines are
          # the game's: DMA3 is set up in three writes an interrupt could land between, and the first three
          # are a light's or a bend's copiers. A copy by the processor costs about twice what one by an engine
          # does, and nothing else.
          def emit_copy
            @emitter.emit(ASM.push(*SAVED_REGISTERS))
            @emitter.emit_number(ACC, @base)
            @emitter.emit_number(TMP, PALETTE_START)
            @emitter.emit_number(2, BYTES / (4 * BLOCK_WORDS))
            again = @emitter.gensym
            @emitter.place_label(again)
            @emitter.emit(ASM.ldmia_writeback(ACC, *BLOCK_REGISTERS))
            @emitter.emit(ASM.stmia_writeback(TMP, *BLOCK_REGISTERS))
            @emitter.emit(ASM.subs_imm(2, 2, 1))
            @emitter.emit_branch(:bcond, again, cond: :ne)
            @emitter.emit(ASM.pop(*SAVED_REGISTERS))
            @primitives.store_word_immediate(0, @primitives.var_addr(CHANGED))
          end

          # Mark the copy as changed, keeping the two scratch registers as they were.
          def emit_mark_changed
            @emitter.emit(ASM.push(ACC, TMP))
            @primitives.store_word_immediate(1, @primitives.var_addr(CHANGED))
            @emitter.emit(ASM.pop(ACC, TMP))
          end
        end
      end
    end
  end
end
