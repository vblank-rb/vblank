# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class GBA
        # The display registers of the whole-picture effects (a fade, a tint's lifting of one,
        # pixelation), kept for the page flip while a tear-free screen is up.
        #
        # ### Why
        #
        # A tear-free screen shows the picture a pass drew at the page flip after it, and its
        # colours wait for that flip too (PaletteShadow). A register written as the pass asks
        # for it changes the page on show, which is the last pass's: a fade came a frame early,
        # and a tint taking over a full fade showed one frame with neither.
        #
        # ### How
        #
        # On a tear-free screen a write goes into a variable, marked as waiting, and the flip
        # writes the waiting ones to the display. On any other screen it goes to the display at
        # once. Another screen taking over writes what waits as it does, so nothing is left to
        # wait for a flip that will not come. A game with no tear-free screen builds the same
        # bytes as before.
        class FlipRegisters
          include Console::Hardware

          WINDOW = [REG_WIN0H, REG_WIN0V, REG_WININ, REG_WINOUT].freeze

          # What waits for the flip, by the register it goes to. Each holds 16 bits, and WAITING
          # while the display has not been given them.
          VARIABLES = {
            REG_BLDCNT => :__blend_control_at_flip, REG_BLDY => :__blend_brightness_at_flip,
            REG_MOSAIC => :__mosaic_at_flip, REG_WIN0H => :__window_across_at_flip,
            REG_WIN0V => :__window_down_at_flip, REG_WININ => :__window_inside_at_flip,
            REG_WINOUT => :__window_outside_at_flip,
          }.freeze

          WAITING = 0x10000

          # 1 while any register may be waiting, so a flip with none costs a load and a compare.
          ANY_WAITING = :__registers_at_flip

          def initialize(emitter:, primitives:)
            @emitter = emitter
            @primitives = primitives
            @registers = []
          end

          # Settle which registers wait: the ones this program's effects write, where it has a
          # tear-free screen.
          def prepare(program, modes:, fading:)
            return @registers = [] unless modes.any_buffered?

            kinds = program.walk.map(&:kind).uniq
            @registers = []
            @registers.push(REG_BLDCNT, REG_BLDY) if kinds.intersect?(%i[fade tint])
            @registers.concat(WINDOW) if fading.rectangle_fades?
            @registers.push(REG_MOSAIC) if kinds.include?(:pixelate)
          end

          def active? = !@registers.empty?

          def emit_write(register, value)
            @emitter.emit_number(ACC, value)
            emit_store(register)
          end

          # The low half of ACC to +register+: now, or at the flip while a tear-free screen is
          # up. Uses ACC, TMP and ADDR.
          def emit_store(register)
            return @primitives.store_halfword_acc(register) unless @registers.include?(register)

            now = @emitter.gensym
            done = @emitter.gensym
            @primitives.load_var(TMP, MODE_STATE)
            @emitter.emit(ASM.cmp_imm(TMP, MODE_BUFFERED))
            @emitter.emit_branch(:bcond, now, cond: :ne)
            @emitter.emit(ASM.orr_imm(ACC, ACC, WAITING))
            @primitives.store_var(ACC, VARIABLES.fetch(register))
            @primitives.store_word_immediate(1, @primitives.var_addr(ANY_WAITING))
            @emitter.emit_branch(:b, done)
            @emitter.place_label(now)
            @primitives.store_halfword_acc(register)
            @emitter.place_label(done)
          end

          # What +register+ holds once the flip has run, into +into+: the value waiting for
          # it, which has WAITING set above its 16 bits, or what the display holds. Only a
          # register that can be read (REG_BLDCNT) is asked for.
          def emit_load(into, register)
            done = @emitter.gensym
            if @registers.include?(register)
              @primitives.load_var(into, VARIABLES.fetch(register))
              @emitter.emit(ASM.tst_imm(into, WAITING))
              @emitter.emit_branch(:bcond, done, cond: :ne)
            end
            @emitter.emit_number(into, register)
            @emitter.emit(ASM.load_halfword(into, into))
            @emitter.place_label(done) if @registers.include?(register)
          end

          # Give the display every register that is waiting: at the page flip, and where
          # another screen takes over or the game stops, since no flip follows there.
          def emit_apply
            return unless active?

            none = @emitter.gensym
            @primitives.load_var(ACC, ANY_WAITING)
            @emitter.emit(ASM.cmp_imm(ACC, 0))
            @emitter.emit_branch(:bcond, none, cond: :eq)
            @registers.each do |register|
              kept = @emitter.gensym
              @primitives.load_var(ACC, VARIABLES.fetch(register))
              @emitter.emit(ASM.tst_imm(ACC, WAITING))
              @emitter.emit_branch(:bcond, kept, cond: :eq)
              @primitives.store_halfword_acc(register)
              @emitter.emit_number(ACC, 0)
              @primitives.store_var(ACC, VARIABLES.fetch(register))
              @emitter.place_label(kept)
            end
            @primitives.store_word_immediate(0, @primitives.var_addr(ANY_WAITING))
            @emitter.place_label(none)
          end
        end
      end
    end
  end
end
