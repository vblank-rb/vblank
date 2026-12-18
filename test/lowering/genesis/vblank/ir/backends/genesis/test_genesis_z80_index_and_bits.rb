# frozen_string_literal: true

require "test_helper"

# The Z80 assembler's index registers, bit instructions, shifts and rotates (Genesis::Z80): each
# instruction's bytes against the opcodes in Zilog's Z80 CPU User Manual (UM0080), whose opcode
# tables give the prefix DD for IX and FD for IY, CB for bits, shifts and rotates, and the order of
# the displacement in an indexed bit instruction (prefix, CB, displacement, opcode).
class TestGenesisZ80IndexAndBits < Minitest::Test
  Z80 = VBlank::IR::Backends::Genesis::Z80

  private def assemble
    z = Z80.new
    yield z
    z.assembled.code.to_a
  end

  def test_loads_of_a_byte_at_an_index_register
    assert_equal [0xDD, 0x7E, 0x05], assemble { |z| z.load :a, [:ix, 5] }      # LD A,(IX+5)
    assert_equal [0xFD, 0x46, 0xFE], assemble { |z| z.load :b, [:iy, -2] }     # LD B,(IY-2)
    assert_equal [0xDD, 0x71, 0x03], assemble { |z| z.load [:ix, 3], :c }      # LD (IX+3),C
    assert_equal [0xFD, 0x77, 0x00], assemble { |z| z.load [:iy, 0], :a }      # LD (IY+0),A
    assert_equal [0xDD, 0x36, 0x00, 0x07], assemble { |z| z.load [:ix, 0], 7 } # LD (IX+0),n
    assert_equal [0xDD, 0x66, 0x7F], assemble { |z| z.load :h, [:ix, 127] }    # LD H,(IX+127)
  end

  def test_loads_and_stack_of_an_index_register
    assert_equal [0xDD, 0x21, 0x34, 0x12], assemble { |z| z.load :ix, 0x1234 }     # LD IX,nn
    assert_equal [0xFD, 0x21, 0x00, 0x1F], assemble { |z| z.load :iy, 0x1F00 }     # LD IY,nn
    assert_equal [0xDD, 0x2A, 0x00, 0x1F], assemble { |z| z.load :ix, [0x1F00] }   # LD IX,(nn)
    assert_equal [0xDD, 0x22, 0x00, 0x1F], assemble { |z| z.load [0x1F00], :ix }   # LD (nn),IX
    assert_equal [0xDD, 0xE5, 0xFD, 0xE1], assemble { |z| z.push :ix; z.pop :iy }  # PUSH IX; POP IY
  end

  def test_sums_on_an_index_register_and_on_a_byte_at_one
    assert_equal [0xDD, 0x23], assemble { |z| z.inc :ix }                    # INC IX
    assert_equal [0xFD, 0x2B], assemble { |z| z.dec :iy }                    # DEC IY
    assert_equal [0xDD, 0x19], assemble { |z| z.add_index :ix, :de }         # ADD IX,DE
    assert_equal [0xDD, 0x29], assemble { |z| z.add_index :ix, :ix }         # ADD IX,IX
    assert_equal [0xFD, 0x39], assemble { |z| z.add_index :iy, :sp }         # ADD IY,SP
    assert_equal [0xDD, 0x34, 0x02], assemble { |z| z.inc [:ix, 2] }         # INC (IX+2)
    assert_equal [0xFD, 0x35, 0x01], assemble { |z| z.dec [:iy, 1] }         # DEC (IY+1)
    assert_equal [0xDD, 0x86, 0x04], assemble { |z| z.add_a [:ix, 4] }       # ADD A,(IX+4)
    assert_equal [0xDD, 0xBE, 0x01], assemble { |z| z.cp_a [:ix, 1] }        # CP (IX+1)
    assert_equal [0xFD, 0x9E, 0xFF], assemble { |z| z.sbc_a [:iy, -1] }      # SBC A,(IY-1)
    assert_equal [0xDD, 0xE9], assemble { |z| z.jump_index :ix }             # JP (IX)
  end

  def test_bit_set_and_res_on_a_register_hl_and_an_index_register
    assert_equal [0xCB, 0x7C], assemble { |z| z.bit 7, :h }                  # BIT 7,H
    assert_equal [0xCB, 0x46], assemble { |z| z.bit 0, [:hl] }               # BIT 0,(HL)
    assert_equal [0xCB, 0xDF], assemble { |z| z.set 3, :a }                  # SET 3,A
    assert_equal [0xCB, 0x88], assemble { |z| z.res 1, :b }                  # RES 1,B
    assert_equal [0xDD, 0xCB, 0x05, 0x56], assemble { |z| z.bit 2, [:ix, 5] } # BIT 2,(IX+5)
    assert_equal [0xFD, 0xCB, 0x01, 0xC6], assemble { |z| z.set 0, [:iy, 1] } # SET 0,(IY+1)
    assert_equal [0xDD, 0xCB, 0xFE, 0xBE], assemble { |z| z.res 7, [:ix, -2] } # RES 7,(IX-2)
  end

  def test_shifts_and_rotates
    assert_equal [0xCB, 0x00], assemble { |z| z.rlc :b }
    assert_equal [0xCB, 0x09], assemble { |z| z.rrc :c }
    assert_equal [0xCB, 0x12], assemble { |z| z.rl :d }
    assert_equal [0xCB, 0x1B], assemble { |z| z.rr :e }
    assert_equal [0xCB, 0x24], assemble { |z| z.sla :h }
    assert_equal [0xCB, 0x2D], assemble { |z| z.sra :l }
    assert_equal [0xCB, 0x3F], assemble { |z| z.srl :a }
    assert_equal [0xCB, 0x3E], assemble { |z| z.srl [:hl] }
    assert_equal [0xDD, 0xCB, 0x02, 0x26], assemble { |z| z.sla [:ix, 2] }
    assert_equal [0x07, 0x17, 0x1F], assemble { |z| z.rlca; z.rla; z.rra } # RLCA; RLA; RRA
  end

  def test_the_block_moves_down_negate_and_the_counted_jump
    assert_equal [0xED, 0xA8, 0xED, 0xB8, 0xED, 0x44], assemble { |z| z.ldd; z.lddr; z.neg } # LDD; LDDR; NEG
    assert_equal [0x10, 0xFE], assemble { |z| z.label :again; z.decrement_jump_not_zero :again }  # DJNZ
    assert_equal [0x08, 0xEB, 0xD9], assemble { |z| z.ex_af; z.ex_de_hl; z.exx }                  # EX AF,AF'; EX DE,HL; EXX
  end

  def test_a_bad_bit_or_offset_is_refused
    assert_raises(Z80::Error) { assemble { |z| z.bit 8, :a } }
    assert_raises(Z80::Error) { assemble { |z| z.load :a, [:ix, 128] } }
    assert_raises(Z80::Error) { assemble { |z| z.load [:ix, 0], [:iy, 0] } }
  end
end
