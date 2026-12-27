# frozen_string_literal: true

require "vblank"

# An Advance lowering that gets one thing wrong, made to show a checked run finds it: the faults
# (a module each, mixed into the part of the lowering that does what it changes).
class BrokenAdvanceLowering < VBlank::IR::Backends::GBA
  module WrongStatement; end
  module WrongExpression; end
  module WrongList; end
  module WrongSave; end
  module WrongBackground; end

  # `x += n` takes n away.
  module AddTakesAway
    include WrongStatement

    def emit_add(node)
      gba = VBlank::IR::Backends::GBA
      emit_accumulate(node) { gba::ASM.sub_reg(gba::ACC, gba::TMP, gba::ACC) }
    end
  end

  # A loop counted in a register goes round one time too few.
  module LoopRoundTooFew
    include WrongStatement

    def emit_repeat_in_registers(node)
      fewer = node.copy
      fewer.replace_operand(fewer.count, VBlank::IR::Build.int(node.count.value - 1))
      super(fewer)
    end
  end

  # Every comparison branches the other way round.
  module ComparesBackwards
    include WrongExpression

    def emit_branch_on_comparison(test, holds, label) = super(test, !holds, label)
  end

  # A list's write keeps only the low byte of the number.
  module ListKeepsLowByte
    include WrongList

    def emit_store_element(info, from, addr, **) = super(info, from, addr, bytes: 1)
  end

  # A background's set of tiles is brought in, and the number that keeps which is in place says
  # the first whatever came.
  module SetNumberAWrongOne
    include WrongBackground

    def emit_bring_set_in(name, bg)
      super
      @emitter.emit_number(VBlank::IR::Backends::GBA::ACC, 0)
      @primitives.store_var(VBlank::IR::Backends::GBA::ACC, bg.sets.var)
    end
  end

  # A save keeps the number without its top byte.
  module SaveDropsTopByte
    include WrongSave

    def emit_save_store(node)
      super
      @emitter.emit_number(VBlank::IR::Backends::GBA::TMP,
                           VBlank::Console::Hardware::SRAM_START + VBlank::IR::SaveLayout.save_var_at(node.slot) + 3)
      @emitter.emit_number(VBlank::IR::Backends::GBA::ACC, 0)
      @emitter.emit(VBlank::IR::Backends::GBA::ASM.strb(VBlank::IR::Backends::GBA::ACC, VBlank::IR::Backends::GBA::TMP))
    end
  end

  # A lowering with +fault+ mixed in. A class of its own, since a lowering makes a second of its
  # own kind to measure the game.
  def self.with(fault) = Class.new(self) { const_set(:FAULT, fault) }

  def initialize(**)
    super
    fault = self.class::FAULT
    @statements.extend(fault) if fault <= WrongStatement
    @expressions.extend(fault) if fault <= WrongExpression
    @lists.extend(fault) if fault <= WrongList
    @save.extend(fault) if fault <= WrongSave
    @background_drawing.extend(fault) if fault <= WrongBackground
  end
end
