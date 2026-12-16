# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class GBA
        # The clock of a sound driver's timer in a game that holds every hardware timer itself,
        # with its own timers and the two its recordings take. The display raises an interrupt as
        # it starts a line written to DISPSTAT's top byte (GBATEK, "LCD I/O Interrupts and
        # Status"), so the wakes come from that: each at the first line that starts at or after
        # its moment, under a line late.
        #
        # ### Whether a wake is due
        #
        # A match says only that the display is on a line, and it comes on that line of every
        # frame. So the interrupt never counts matches: it asks the frames counted and the line
        # being drawn whether the next wake's moment has come, plays every wake that has, and then
        # sets the match for the next. An interrupt answered late loses no wake, and the wakes
        # after it stay on their moments. A line that goes by while it is being set would not match
        # again for a frame, so the question is asked once more after the line is written.
        #
        # ### Sharing the match with the mix of recordings
        #
        # A game with recordings builds each frame's sound from the same interrupt, at the first
        # line of the picture (GBA#mixes_at_first_line?). Then the screen's interrupt marks a mix
        # as wanted (MIX_WANTED, from MIX_LINE on), and the match is set for whichever comes
        # first, the mix or the wake. An interrupt holds the others off, so a wake that comes due
        # while a mix runs is played as the mix ends.
        class DriverLineClock < DriverTimer
          MIX_WANTED = :__driver_line_mix_wanted
          MIX_LINE = :__driver_line_mix_from # The line of the picture the mix can start on
          LOOK = :__driver_line_look         # Not nought when the screen's interrupt wants the match looked at

          LINE_VARIABLES = [MIX_WANTED, MIX_LINE, LOOK].freeze

          WAKE_DUE = :__driver_line_wake_due
          SET_MATCH = :__driver_line_set_match

          BLANK_LINE = 160 # The line the blank starts on, where a frame of the sound's clock starts

          # +mixes+ answers whether the mix of recordings shares the match, asked as the interrupt
          # is written, once the build knows.
          def initialize(mixes:, **given)
            @mixes = mixes
            super(timer: nil, **given)
          end

          def interrupt_bit = IRQ_VCOUNT

          def display_announces = DISPSTAT_VCOUNT_IRQ

          def emit_setup
            super
            LINE_VARIABLES.each { |name| @primitives.store_var(ACC, name) }
          end

          def emit_blank
            super
            if @mixes.call
              store_number(MIX_WANTED, 1)
              store_number(MIX_LINE, 0)
            end
            # The match is looked at in this same interrupt: the line it was last set for may have
            # gone by while this one waited to be answered.
            store_number(LOOK, 1)
          end

          def emit_next_period; end

          def emit_routines
            emit_start_routine
            emit_move_on_routine
            emit_wake_due_routine
            emit_set_match_routine
          end

          # The line match's part of the dispatcher, after the screen's own. The block named +wake+
          # writes one wake of the program, and +mix+ the mix of a frame's recordings, or nil in a
          # game with none at the first line. +waits_for_gap+ is as Mixer::GAP_WRITES_RUNNING says.
          #
          # The match is acknowledged before it is answered, not after: a match for the line set
          # here can come before the end, and an acknowledgement after that would drop it.
          def emit_interrupt(wake:, mix:, waits_for_gap:)
            e = @emitter
            answer, top, wakes, set, done = Array.new(5) { e.gensym }
            unmatched = e.gensym
            e.emit(ASM.load_immediate(TMP, REG_IF))
            e.emit(ASM.load_halfword(ACC, TMP))
            e.emit(ASM.tst_imm(ACC, IRQ_VCOUNT))
            e.emit_branch(:bcond, unmatched, cond: :eq)
            e.emit(ASM.load_immediate(ACC, IRQ_VCOUNT))
            e.emit(ASM.store_halfword(ACC, TMP))
            e.emit_branch(:b, answer)
            e.place_label(unmatched)
            @primitives.load_var(ACC, LOOK)
            e.emit(ASM.cmp_imm(ACC, 0))
            e.emit_branch(:bcond, done, cond: :eq)

            e.place_label(answer)
            store_number(LOOK, 0)
            e.place_label(top)
            emit_mix_if_wanted(mix, waits_for_gap, wakes) if mix
            e.place_label(wakes)
            @primitives.load_var(ACC, ON)
            e.emit(ASM.cmp_imm(ACC, 0))
            e.emit_branch(:bcond, set, cond: :eq)
            emit_branch_unless_wake_due(set)
            wake.call
            e.emit_branch(:b, top)

            e.place_label(set)
            @placement.emit_call_cold_routine(SET_MATCH)
            emit_look_again(top, done, mix)
            e.place_label(done)
          end

          private

          # The clock has no 16-bit period to fit a wake or a first wake in.
          def refuse_rate_too_slow!(_console, _timeline); end
          def refuse_first_wake_too_late!(_console, _first); end

          def emit_branch_unless_wake_due(label)
            @placement.emit_call_cold_routine(WAKE_DUE)
            @emitter.emit(ASM.cmp_imm(ACC, 0))
            @emitter.emit_branch(:bcond, label, cond: :eq)
          end

          # The mix, if one is wanted and the picture has reached its line. While the game's writes
          # from the gap are still going it is put off a line at a time, as it is in a game with no
          # driver (Mixer#emit_mixer_fill_after_gap_writes).
          def emit_mix_if_wanted(mix, waits_for_gap, past)
            e = @emitter
            start = e.gensym
            @primitives.load_var(ACC, MIX_WANTED)
            e.emit(ASM.cmp_imm(ACC, 0))
            e.emit_branch(:bcond, past, cond: :eq)
            emit_read_line(2)
            e.emit(ASM.cmp_imm(2, BLANK_LINE))
            e.emit_branch(:bcond, past, cond: :hs)
            @primitives.load_var(ACC, MIX_LINE)
            e.emit(ASM.cmp_reg(2, ACC))
            e.emit_branch(:bcond, past, cond: :lo)
            if waits_for_gap
              @primitives.load_var(ACC, Mixer::GAP_WRITES_RUNNING)
              e.emit(ASM.cmp_imm(ACC, 0))
              e.emit_branch(:bcond, start, cond: :eq)
              e.emit(ASM.cmp_imm(2, Mixer::MIX_LATEST_LINE))
              e.emit_branch(:bcond, start, cond: :hs)
              e.emit(ASM.add_imm(2, 2, 1))
              @primitives.store_var(2, MIX_LINE)
              e.emit_branch(:b, past)
            end
            e.place_label(start)
            store_number(MIX_WANTED, 0)
            mix.call
          end

          # With the match set: back to +top+ if what it was set for came while it was being set.
          def emit_look_again(top, done, mix)
            e = @emitter
            no_wake = e.gensym
            @primitives.load_var(ACC, ON)
            e.emit(ASM.cmp_imm(ACC, 0))
            e.emit_branch(:bcond, no_wake, cond: :eq)
            @placement.emit_call_cold_routine(WAKE_DUE)
            e.emit(ASM.cmp_imm(ACC, 0))
            e.emit_branch(:bcond, top, cond: :ne)
            e.place_label(no_wake)
            return unless mix

            @primitives.load_var(ACC, MIX_WANTED)
            e.emit(ASM.cmp_imm(ACC, 0))
            e.emit_branch(:bcond, done, cond: :eq)
            emit_read_line(2)
            e.emit(ASM.cmp_imm(2, BLANK_LINE))
            e.emit_branch(:bcond, done, cond: :hs)
            @primitives.load_var(ACC, MIX_LINE)
            e.emit(ASM.cmp_reg(2, ACC))
            e.emit_branch(:bcond, top, cond: :hs)
          end

          def emit_read_line(reg)
            @emitter.emit(ASM.load_immediate(TMP, REG_VCOUNT))
            @emitter.emit(ASM.load_halfword(reg, TMP))
          end

          def emit_start_routine
            e = @emitter
            e.place_label(START)
            e.emit(ASM.push(LR))
            store_number(ON, 1)
            store_number(VBLANKS, 1)
            store_number(WAKE_FRAME, @first_frame)
            store_number(INTO, @first_into)
            e.emit(ASM.pop(PC))
          end

          # WAKE_DUE: r0 = 1 where the next wake's moment is at or before the start of the line
          # being drawn, else 0. A blank that has come and whose interrupt has not been answered
          # is not in VBLANKS yet, so it is added; only early in the frame, since a blank that
          # came after the line was read belongs to the frame after. Uses r0 to r3 and r12.
          def emit_wake_due_routine
            e = @emitter
            counted, due, no, out = Array.new(4) { e.gensym }
            e.place_label(WAKE_DUE)
            e.emit(ASM.push(LR))
            emit_read_line(2)
            e.emit(ASM.subs_imm(2, 2, BLANK_LINE))
            e.emit(ASM.add_imm_cond(:lt, 2, 2, lines_a_frame)) # 2 = lines since the blank
            @primitives.load_var(3, VBLANKS)
            e.emit(ASM.load_immediate(TMP, REG_IF))
            e.emit(ASM.load_halfword(ACC, TMP))
            e.emit(ASM.tst_imm(ACC, IRQ_VBLANK))
            e.emit_branch(:bcond, counted, cond: :eq)
            e.emit(ASM.cmp_imm(2, lines_a_frame / 2))
            e.emit(ASM.add_imm_cond(:lo, 3, 3, 1))
            e.place_label(counted)
            @primitives.load_var(ACC, WAKE_FRAME)
            e.emit(ASM.cmp_reg(ACC, 3))
            e.emit_branch(:bcond, due, cond: :lt)
            e.emit_branch(:bcond, no, cond: :gt)
            e.emit(ASM.load_immediate(TMP, line_units))
            e.emit(ASM.mul(3, 2, TMP))
            @primitives.load_var(ACC, INTO)
            e.emit(ASM.cmp_reg(ACC, 3))
            e.emit_branch(:bcond, no, cond: :gt)
            e.place_label(due)
            e.emit(ASM.load_immediate(ACC, 1))
            e.emit_branch(:b, out)
            e.place_label(no)
            e.emit(ASM.load_immediate(ACC, 0))
            e.place_label(out)
            e.emit(ASM.pop(PC))
          end

          # SET_MATCH: the match set for the next wake's line, or for the mix's where that comes
          # first. The wake's line is the lines before its moment, rounded up, found a bit at a
          # time since the processor has no divide. Uses r0 to r3 and r12.
          def emit_set_match_routine
            e = @emitter
            write = e.gensym
            e.place_label(SET_MATCH)
            e.emit(ASM.push(LR))
            @primitives.load_var(3, INTO)
            e.emit(ASM.load_immediate(2, 0))
            7.downto(0) do |bit|
              e.emit(ASM.add_imm(ACC, 2, 1 << bit))
              e.emit(ASM.load_immediate(ADDR, line_units))
              e.emit(ASM.mul(TMP, ACC, ADDR))
              e.emit(ASM.cmp_reg(TMP, 3))
              e.emit(ASM.mov_reg_cond(:lt, 2, ACC))
            end
            e.emit(ASM.cmp_imm(3, 0))
            e.emit(ASM.add_imm_cond(:gt, 2, 2, 1))
            e.emit(ASM.add_imm(2, 2, BLANK_LINE)) # as the display counts it
            e.emit(ASM.cmp_imm(2, lines_a_frame))
            e.emit(ASM.sub_imm_cond(:hs, 2, 2, lines_a_frame))
            e.emit(ASM.cmp_imm(2, lines_a_frame)) # a moment in the frame's last part of a line
            e.emit(ASM.sub_imm_cond(:hs, 2, 2, lines_a_frame))
            emit_prefer_mix_line(write) if @mixes.call
            e.place_label(write)
            e.emit(ASM.load_immediate(TMP, REG_DISPSTAT + 1))
            e.emit(ASM.strb(2, TMP))
            e.emit(ASM.pop(PC))
          end

          # r2, the wake's line, replaced by the mix's where a mix is wanted and its line comes
          # sooner. With no clock running yet, there is only the mix's.
          def emit_prefer_mix_line(write)
            e = @emitter
            take = e.gensym
            @primitives.load_var(ACC, ON)
            e.emit(ASM.cmp_imm(ACC, 0))
            e.emit_branch(:bcond, take, cond: :eq)
            @primitives.load_var(ACC, MIX_WANTED)
            e.emit(ASM.cmp_imm(ACC, 0))
            e.emit_branch(:bcond, write, cond: :eq)
            @primitives.load_var(ACC, MIX_LINE) # before ADDR holds anything: a variable's address goes there
            emit_read_line(3)
            e.emit(ASM.sub_reg(ADDR, 2, 3)) # lines until the wake's
            e.emit(ASM.cmp_imm(ADDR, 0))
            e.emit(ASM.add_imm_cond(:lt, ADDR, ADDR, lines_a_frame))
            e.emit(ASM.sub_reg(TMP, ACC, 3)) # lines until the mix's
            e.emit(ASM.cmp_imm(TMP, 0))
            e.emit(ASM.add_imm_cond(:lt, TMP, TMP, lines_a_frame))
            e.emit(ASM.cmp_reg(TMP, ADDR))
            e.emit_branch(:bcond, write, cond: :hs)
            e.place_label(take)
            @primitives.load_var(2, MIX_LINE)
          end
        end
      end
    end
  end
end
