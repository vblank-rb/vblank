# frozen_string_literal: true

require "test_helper"

# The Z80 assembler (Genesis::Z80): each instruction's bytes against the opcodes in Zilog's Z80 CPU
# User
# Manual, labels and jumps, and the recordings driver written on it coming out as the very bytes it
# was
# before it was.
class TestGenesisZ80 < Minitest::Test
  Z80 = VBlank::IR::Backends::Genesis::Z80
  Recordings = VBlank::IR::Backends::Genesis::Runtime::Recordings

  def assemble
    z = Z80.new
    yield z
    z.assembled.code.to_a
  end

  def test_loads_of_eight_bits
    assert_equal [0x78], assemble { |z| z.load :a, :b }       # LD A,B
    assert_equal [0x7D], assemble { |z| z.load :a, :l }       # LD A,L
    assert_equal [0x47], assemble { |z| z.load :b, :a }       # LD B,A
    assert_equal [0x7E], assemble { |z| z.load :a, [:hl] }    # LD A,(HL)
    assert_equal [0x77], assemble { |z| z.load [:hl], :a }    # LD (HL),A
    assert_equal [0x5E], assemble { |z| z.load :e, [:hl] }    # LD E,(HL)
    assert_equal [0x1A], assemble { |z| z.load :a, [:de] }    # LD A,(DE)
    assert_equal [0x12], assemble { |z| z.load [:de], :a }    # LD (DE),A
    assert_equal [0x0A], assemble { |z| z.load :a, [:bc] }    # LD A,(BC)
    assert_equal [0x02], assemble { |z| z.load [:bc], :a }    # LD (BC),A
    assert_equal [0x3E, 0x2A], assemble { |z| z.load :a, 0x2A } # LD A,n
    assert_equal [0x26, 0x1B], assemble { |z| z.load :h, 0x1B } # LD H,n
    assert_equal [0x36, 0x05], assemble { |z| z.load [:hl], 5 } # LD (HL),n
    assert_equal [0x3A, 0x00, 0x40], assemble { |z| z.load :a, [0x4000] } # LD A,(nn)
    assert_equal [0x32, 0x01, 0x40], assemble { |z| z.load [0x4001], :a } # LD (nn),A
  end

  def test_loads_of_sixteen_bits
    assert_equal [0x21, 0x34, 0x12], assemble { |z| z.load :hl, 0x1234 } # LD HL,nn
    assert_equal [0x11, 0x00, 0x40], assemble { |z| z.load :de, 0x4000 } # LD DE,nn
    assert_equal [0x01, 0x00, 0x00], assemble { |z| z.load :bc, 0 }      # LD BC,nn
    assert_equal [0x31, 0xF0, 0x1F], assemble { |z| z.load :sp, 0x1FF0 } # LD SP,nn
    assert_equal [0x2A, 0x20, 0x1F], assemble { |z| z.load :hl, [0x1F20] } # LD HL,(nn)
    assert_equal [0x22, 0x20, 0x1F], assemble { |z| z.load [0x1F20], :hl } # LD (nn),HL
    assert_equal [0xED, 0x5B, 0x20, 0x1F], assemble { |z| z.load :de, [0x1F20] } # LD DE,(nn)
    assert_equal [0xED, 0x43, 0x20, 0x1F], assemble { |z| z.load [0x1F20], :bc } # LD (nn),BC
  end

  def test_the_stack
    assert_equal [0xF5, 0xC5, 0xD5, 0xE5], assemble { |z| %i[af bc de hl].each { |pair| z.push pair } }
    assert_equal [0xF1, 0xC1, 0xD1, 0xE1], assemble { |z| %i[af bc de hl].each { |pair| z.pop pair } }
  end

  def test_sums_on_the_accumulator
    assert_equal [0x81], assemble { |z| z.add_a :c }      # ADD A,C
    assert_equal [0x86], assemble { |z| z.add_a [:hl] }   # ADD A,(HL)
    assert_equal [0x8D], assemble { |z| z.adc_a :l }      # ADC A,L
    assert_equal [0x90], assemble { |z| z.sub_a :b }      # SUB B
    assert_equal [0x98], assemble { |z| z.sbc_a :b }      # SBC A,B
    assert_equal [0xA7], assemble { |z| z.and_a :a }      # AND A
    assert_equal [0xAF], assemble { |z| z.xor_a :a }      # XOR A
    assert_equal [0xB7], assemble { |z| z.or_a :a }       # OR A
    assert_equal [0xBD], assemble { |z| z.cp_a :l }       # CP L
    assert_equal [0xBE], assemble { |z| z.cp_a [:hl] }    # CP (HL)
    assert_equal [0xC6, 0x05], assemble { |z| z.add_a 5 } # ADD A,n
    assert_equal [0xCE, 0x05], assemble { |z| z.adc_a 5 } # ADC A,n
    assert_equal [0xD6, 0x05], assemble { |z| z.sub_a 5 } # SUB n
    assert_equal [0xDE, 0x05], assemble { |z| z.sbc_a 5 } # SBC A,n
    assert_equal [0xE6, 0x03], assemble { |z| z.and_a 3 } # AND n
    assert_equal [0xFE, 0x10], assemble { |z| z.cp_a 16 } # CP n
  end

  def test_counting_and_pair_sums
    assert_equal [0x3C, 0x3D, 0x04, 0x2C, 0x34], assemble { |z| z.inc :a; z.dec :a; z.inc :b; z.inc :l; z.inc [:hl] }
    assert_equal [0x23, 0x2B, 0x03, 0x1B], assemble { |z| z.inc :hl; z.dec :hl; z.inc :bc; z.dec :de }
    assert_equal [0x19, 0x09], assemble { |z| z.add_hl :de; z.add_hl :bc }
    assert_equal [0xED, 0x52, 0xED, 0x42], assemble { |z| z.sbc_hl :de; z.sbc_hl :bc }
    assert_equal [0xED, 0x4A], assemble { |z| z.adc_hl :bc }
  end

  def test_instructions_with_no_operand
    assert_equal [0xF3, 0x00, 0x0F, 0x37, 0xD9, 0x08, 0xEB, 0xE3],
                 assemble { |z| z.di; z.nop; z.rrca; z.scf; z.exx; z.ex_af; z.ex_de_hl; z.ex_sp_hl }
    assert_equal [0xED, 0xA0, 0xED, 0xB0], assemble { |z| z.ldi; z.ldir }
    assert_equal [0x2F], assemble(&:cpl)
  end

  def test_jumps_calls_and_returns_take_a_label_or_an_address
    assert_equal [0xC3, 0x34, 0x12], assemble { |z| z.jump 0x1234 }
    assert_equal [0xCD, 0x08, 0x00], assemble { |z| z.call 8 }
    assert_equal [0xC9], assemble { |z| z.ret }
    assert_equal [0xC2, 0, 0, 0xCA, 0, 0, 0xD2, 0, 0, 0xDA, 0, 0, 0xE2, 0, 0, 0xEA, 0, 0, 0xF2, 0, 0, 0xFA, 0, 0],
                 assemble { |z| %i[nz z nc c po pe p m].each { |c| z.jump c, 0 } }
    assert_equal [0xC4, 0, 0, 0xDC, 0, 0, 0xF4, 0, 0], assemble { |z| %i[nz c p].each { |c| z.call c, 0 } }
    assert_equal [0xC0, 0xC8, 0xD8, 0xF8], assemble { |z| %i[nz z c m].each { |c| z.ret c } }
  end

  def test_a_label_is_filled_in_ahead_and_behind
    bytes = assemble do |z|
      z.label :top
      z.jump :ahead
      z.call :nz, :top
      z.label :ahead
      z.load :hl, :top
      z.load [:ahead], :a
      z.load :a, [:top]
    end
    assert_equal [0xC3, 0x06, 0x00, 0xC4, 0x00, 0x00, 0x21, 0x00, 0x00, 0x32, 0x06, 0x00, 0x3A, 0x00, 0x00], bytes
  end

  def test_relative_jumps_are_a_signed_distance_from_the_next_instruction
    bytes = assemble do |z|
      z.label :back
      z.jump_relative :back             # JR e: 18 FE, itself
      z.jump_relative :nz, :ahead       # JR NZ,e: 20, over the next instruction
      z.nop
      z.label :ahead
      z.decrement_jump_not_zero :back   # DJNZ e
    end
    assert_equal [0x18, 0xFE, 0x20, 0x01, 0x00, 0x10, 0xF9], bytes
  end

  def test_a_relative_jump_too_far_is_refused
    error = assert_raises(Z80::Error) do
      assemble { |z| z.jump_relative :far; z.data_bytes(Array.new(200, 0)); z.label :far }
    end
    assert_match(/past what JR reaches/, error.message)
  end

  def test_at_names_where_a_number_in_an_instruction_is
    z = Z80.new
    z.load :a, 0, at: :patched_load
    z.add_a 0, at: :patched_add
    z.jump :x, at: :patched_jump
    z.label :x
    z.assembled
    assert_equal [1, 3, 5], %i[patched_load patched_add patched_jump].map { |name| z.address_of(name) }
  end

  def test_a_mistake_in_the_program_is_refused
    assert_raises(Z80::Error) { assemble { |z| z.load [:hl], [:hl] } }
    assert_raises(Z80::Error) { assemble { |z| z.jump :nowhere } }
    assert_raises(Z80::Error) { assemble { |z| z.label :twice; z.label :twice } }
    assert_raises(Z80::Error) { assemble { |z| z.load :a, 300 } }
  end

  # The recordings driver as it was assembled before the assembler named its instructions, byte for
  # byte (a game with no glides, then one whose notes glide).
  PLAIN_DRIVER = (
    "f331f01fc37e0000c313000000000000c34a02f5e5af320a0232e5032a141f3a001fbdca6100261c7eb7fa64001a87da" \
    "2d005e247e12247e1c121e003e2a122c7d32141f3a001fbdca53003ecf320a0232e503e13afe01814f3a02028d6f04f1" \
    "c9e1f1c92c7d32141f3a001fbdca78003ecf320a0232e50331f01fc3b70021ff24cd7502210025cd750221c026cd7502" \
    "1100403e2a3200403e80320140af32121f3e02322f1f3a141f473a001fb8caa600cd1300c3a6003a011fb7ca93002130" \
    "27cd750221061f11201f010b00edb03a2a1fb7cae9002a261fed5b221fb7ed523e01cae6003c322a1f2a201fed5b241f" \
    "b7ed5222301f3a0e1f32fe013213043a0f1f320202321704af322d1f32321f320e023a0f1ffe02d2a103af322f1fd92a" \
    "041fcd8a022a021f11001bd91100400604213a0122a201c35f0105c25f0121530122a201210f27cd750221001b010000" \
    "c353011a0fdae801d97bd995fae301d93e0132121f3a111fb7c2a4013a00400fdcb801eda0eda0eda03a00400fdcb801" \
    "eda0eda0eda03a00400fdcb801eda0eda07dd6007cde00f4df02161baf32121fd9c35301af32121fd91a0fdae8013a11" \
    "1fb7c2a901c35f010fdadd013e273200403e1f3201403e2a320040d97e1c121d043afe01814f3a02028d6fd9c9d9cd18" \
    "02d9c91a0fd2e3010fda12023e27121c3e1f121d3e2a127e1c121d0479c6004f7dce006fd97bd995fe8000da5f0100c3" \
    "e301cd1802c304023e27121c3e3f121d3e2a127e1c121d043afe01814f3a02028d6faf900600c8f8e5212d1f86d24202" \
    "3eff77e13ed7320e02c9f578e603c27302d97bd995fe08da6e023afe01814f3a02028d6f3a2d1f3d322d1fc273023e00" \
    "320e02f1c93a004087da75027c3200407d3201403e2a320040c9cd9002c3b902222b1f7d3200600f3200600f3200600f" \
    "3200600f3200600f3200600f3200600f3200600f7c320060c93a221fbdc2cd023a231fbcc2cd022a201fc3d002210000" \
    "7d329301322d047c329601323004c9161b3a00400fdcb8013a9301477d904f7b915f3a9601b7c210032a2b1f23cd9002" \
    "3a00400fdcb801cdb902210080c336033a2a1f3dca2e03fa6a033dc285032a261fcd90023a00400fdcb801cdb9023e01" \
    "32321f2a241f3a00400fdcb80179b7ca5a030600eda0e25803eda0e258033a00400fdcb801c34403161b3a9301477d90" \
    "3a9601477c98f2df02c921a1037d329301322d047c3296013230043e03322a1f3e12322e1f2199033a2e1f3d322e1fc2" \
    "360331f01fd9c3930080808080808080803eff32121f3a111fb7c2a6033e01322f1f2a041fcd8a02210f27cd75022a02" \
    "1f1100400100007e081a0fd2c9030fdae9033e27121c3e1f121d3e2a12081c121d04cd110400c3c7033e27121c3e3f12" \
    "1d3e2a12081c121d04cd1104af900600cac703fac70347cd110405c20704c3c70379c6004f7dce006fd22b0424c22b04" \
    "2680e52a2b1f23cd8a02e17dd6007cde00f83a2a1f3dfa5204c24804d5ed5b301fb7ed52d1c32b042a261fcd8a022a24" \
    "1fc931f01fc39300"
  ).freeze

  GLIDING_DRIVER = (
    "f331f01fc37e0000c313000000000000c34a02f5e5af320a0232e5032a141f3a001fbdca6100261c7eb7fa58041a87da" \
    "2d005e247e12247e1c121e003e2a122c7d32141f3a001fbdca53003ecf320a0232e503e13afe01814f3a02028d6f04f1" \
    "c9e1f1c92c7d32141f3a001fbdca78003ecf320a0232e50331f01fc3b70021ff24cd7502210025cd750221c026cd7502" \
    "1100403e2a3200403e80320140af32121f3e02322f1f3a141f473a001fb8caa600cd1300c3a6003a011fb7ca93002130" \
    "27cd750221061f11201f010b00edb03a2a1fb7cae9002a261fed5b221fb7ed523e01cae6003c322a1f2a201fed5b241f" \
    "b7ed5222301f3a0e1f32fe013213043a0f1f320202321704af322d1f32321f320e023a0f1ffe02d2a103af322f1fd92a" \
    "041fcd8a022a021f11001bd91100400604213a0122a201c35f0105c25f0121530122a201210f27cd750221001b010000" \
    "c353011a0fdae801d97bd995fae301d93e0132121f3a111fb7c2a4013a00400fdcb801eda0eda0eda03a00400fdcb801" \
    "eda0eda0eda03a00400fdcb801eda0eda07dd6007cde00f4df02161baf32121fd9c35301af32121fd91a0fdae8013a11" \
    "1fb7c2a901c35f010fdadd013e273200403e1f3201403e2a320040d97e1c121d043afe01814f3a02028d6fd9c9d9cd18" \
    "02d9c91a0fd2e3010fda12023e27121c3e1f121d3e2a127e1c121d0479c6004f7dce006fd97bd995fe8000da5f0100c3" \
    "e301cd1802c304023e27121c3e3f121d3e2a127e1c121d043afe01814f3a02028d6faf900600c8f8e5212d1f86d24202" \
    "3eff77e13ed7320e02c9f578e603c27302d97bd995fe08da6e023afe01814f3a02028d6f3a2d1f3d322d1fc273023e00" \
    "320e02f1c93a004087da75027c3200407d3201403e2a320040c9cd9002c3b902222b1f7d3200600f3200600f3200600f" \
    "3200600f3200600f3200600f3200600f3200600f7c320060c93a221fbdc2cd023a231fbcc2cd022a201fc3d002210000" \
    "7d329301322d047c329601323004c9161b3a00400fdcb8013a9301477d904f7b915f3a9601b7c210032a2b1f23cd9002" \
    "3a00400fdcb801cdb902210080c336033a2a1f3dca2e03fa6a033dc285032a261fcd90023a00400fdcb801cdb9023e01" \
    "32321f2a241f3a00400fdcb80179b7ca5a030600eda0e25803eda0e258033a00400fdcb801c34403161b3a9301477d90" \
    "3a9601477c98f2df02c921a1037d329301322d047c3296013230043e03322a1f3e12322e1f2199033a2e1f3d322e1fc2" \
    "360331f01fd9c3930080808080808080803eff32121f3a111fb7c2a6033e01322f1f2a041fcd8a02210f27cd75022a02" \
    "1f1100400100007e081a0fd2c9030fdae9033e27121c3e1f121d3e2a12081c121d04cd110400c3c7033e27121c3e3f12" \
    "1d3e2a12081c121d04cd1104af900600cac703fac70347cd110405c20704c3c70379c6004f7dce006fd22b0424c22b04" \
    "2680e52a2b1f23cd8a02e17dd6007cde00f83a2a1f3dfa5204c24804d5ed5b301fb7ed52d1c32b042a261fcd8a022a24" \
    "1fc931f01fc39300fe81c264002c7d32141f3a001fbdca71043ecf320a0232e5033a0e1f32fe013213043a0f1f320202" \
    "3217043a0f1ffe02da61003a2f1fb7c261003a2a1ffe03ca6100e1f13eff32121f3a111fb7c2a1043e01322f1fd97bd9" \
    "95d94f0600b7ed427cb7faca0411008019e52a2b1f2b222b1fe13a321fb7ca3905e52a2b1fed5b261fb7ed52e1daf504" \
    "c23905ed5b241febb7ed52daf104c30105ebc33905ed5b241febb7ed52110080193a2a1f3dc21a05ed5b301fe537ed52" \
    "da190523e3e1c30805e1eb2a221f222b1f2a201fb7ed527cb7fa390511008019e52a2b1f2b222b1fe1e52a2b1fcd8a02" \
    "e1e5d9e131f01fc3c703"
  ).freeze

  def test_the_driver_is_the_bytes_it_was
    assert_equal PLAIN_DRIVER, Recordings.driver.code.pack("C*").unpack1("H*")
  end

  def test_the_driver_with_glides_is_the_bytes_it_was
    assert_equal GLIDING_DRIVER, Recordings.driver(glides: true).code.pack("C*").unpack1("H*")
  end
end
