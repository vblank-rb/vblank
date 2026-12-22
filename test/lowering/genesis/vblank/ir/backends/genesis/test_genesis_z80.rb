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

  # --- relaxing: conditional JP made JR where it reaches ---

  def test_a_conditional_jump_in_relaxing_is_a_relative_jump_where_it_reaches_and_a_jump_where_it_does_not
    bytes = assemble do |z|
      z.relaxing do
        z.label :back
        z.jump :nz, :near       # JR NZ,e over the next two instructions
        z.nop
        z.jump :z, :far         # too far: stays JP Z,nn
        z.label :near
        z.nop
        z.jump :nc, :back       # JR NC,e backwards
        z.data_bytes(Array.new(200, 0))
        z.label :far
      end
    end

    assert_equal [0x20, 0x04, 0x00], bytes.first(3)
    assert_equal 0xCA, bytes[3]
    far = bytes[4] | (bytes[5] << 8)
    assert_equal bytes.size, far
    assert_equal [0x00, 0x30, 0xF7], bytes[6, 3] # NOP, JR NC,-9
  end

  def test_an_unconditional_jump_and_a_jump_outside_relaxing_stay_as_written
    bytes = assemble do |z|
      z.label :start
      z.jump :start
      z.relaxing { z.jump :start }
      z.jump :nz, :start
    end

    assert_equal [0xC3, 0, 0, 0xC3, 0, 0, 0xC2, 0, 0], bytes
  end

  def test_labels_after_a_shortened_jump_move_with_it
    z = Z80.new
    z.relaxing do
      z.jump :nz, :there
      z.nop
      z.label :there
      z.load :hl, :there
    end
    z.assembled

    assert_equal 3, z.address_of(:there)
    assert_equal [0x20, 0x01, 0x00, 0x21, 0x03, 0x00], z.code.to_a
  end

  def test_a_jump_with_a_named_operand_is_not_relaxed
    z = Z80.new
    z.relaxing { z.jump :nz, :here, at: :operand }
    z.label :here
    z.assembled

    assert_equal [0xC2, 0x03, 0x00], z.code.to_a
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

  # The recordings driver byte for byte (a game with no glides, then one whose notes glide), so a
  # change to it is a decision: it was assembled the same before the assembler named its
  # instructions, and last changed to leave the second timer's first round uncounted
  # (Recordings#emit_first_round_not_counted).
  PLAIN_DRIVER = (
    "f331f01fc37e0000c313000000000000c37402f5e5af3226023234042a141f3a001fbdca6100261c7eb7fa64001a87da2d00" \
    "5e247e12247e1c121e003e2a122c7d32141f3a001fbdca53003ecf322602323404e13a1a02814f3a1e028d6f04f1c9e1f1c9" \
    "2c7d32141f3a001fbdca78003ecf32260232340431f01fc3b70021ff24cd9f02210025cd9f0221c026cd9f021100403e2a32" \
    "00403e80320140af32121f3e02322f1f3a141f473a001fb8caa600cd1300c3a6003a011fb7ca9300213027cd9f0221061f11" \
    "201f010b00edb03a2a1fb7cae9002a261fed5b221fb7ed523e01cae6003c322a1f2a201fed5b241fb7ed5222301f3a0e1f32" \
    "1a023262043a0f1f321e023266043e0132331faf322d1f32321f322a023a0f1ffe02d2f003af322f1fd92a041fcdb4022a02" \
    "1f11001bd91100400604213f0122a701c3640105c2640121580122a701210f27cd9f0221001b010000c358011a0fda0402d9" \
    "7bd995faff01d93e0132121f3a111fb7c2a9013a00400fdcd401eda0eda0eda03a00400fdcd401eda0eda0eda03a00400fdc" \
    "d401eda0eda07dd6007cde00f40903161baf32121fd9c35801af32121fd9e521c201222802e11a0fda04023a111fb7c2b601" \
    "3a111fb7c2b601e5216401222802e1c364010fdaf9013e273200403e1f3201403e2a320040d97e1c121d043a1a02814f3a1e" \
    "028d6fd9c9d9cd3402d9c91a0fd2ff010fda2e023e27121c3e1f121d3e2a127e1c121d0479c6004f7dce006fd97bd995fe80" \
    "00da640100c3ff01cd3402c320023e27121c3e3f121d3e2a127e1c121d043a1a02814f3a1e028d6f3a331fb7ca5c02af3233" \
    "1f0600c9af900600c8f8e5212d1f86d26c023eff77e13ed7322a02c9f578e603c29d02d97bd995fe08da98023a1a02814f3a" \
    "1e028d6f3a2d1f3d322d1fc29d023e00322a02f1c93a004087da9f027c3200407d3201403e2a320040c9cdba02c3e302222b" \
    "1f7d3200600f3200600f3200600f3200600f3200600f3200600f3200600f3200600f7c320060c93a221fbdc2f7023a231fbc" \
    "c2f7022a201fc3fa022100007d329801327c047c329b01327f04c9161bcdd1033a00400fdcd4013a9801477d904f7b915f3a" \
    "9b01b7c23d032a2b1f23cdba023a00400fdcd401cde302210080c363033a2a1f3dca5b03fa9a033dc2b5032a261fcdba023a" \
    "00400fdcd401cde3023e0132321f2a241fcdd1033a00400fdcd40179b7ca8a030600eda0e28803eda0e288033a00400fdcd4" \
    "01c37403161b3a9801477d903a9b01477c98f20903c921d1037d329801327c047c329b01327f043e03322a1f3e12322e1f21" \
    "c9033a2e1f3d322e1fc2630331f01fd9c3930080808080808080803a111fb7c8af32121f3a00400fdcd4013a111fb7c2da03" \
    "3e0132121fc3d1033eff32121f3a111fb7c2f5033e01322f1f2a041fcdb402210f27cd9f022a021f1100400100007e081a0f" \
    "d218040fda38043e27121c3e1f121d3e2a12081c121d04cd600400c316043e27121c3e3f121d3e2a12081c121d04cd6004af" \
    "900600ca1604fa160447cd600405c25604c3160479c6004f7dce006fd27a0424c27a042680e52a2b1f23cdb402e17dd6007c" \
    "de00f83a2a1f3dfaa104c29704d5ed5b301fb7ed52d1c37a042a261fcdb4022a241fc931f01fc39300"
  )

  GLIDING_DRIVER = (
    "f331f01fc37e0000c313000000000000c37402f5e5af3226023234042a141f3a001fbdca6100261c7eb7faa7041a87da2d00" \
    "5e247e12247e1c121e003e2a122c7d32141f3a001fbdca53003ecf322602323404e13a1a02814f3a1e028d6f04f1c9e1f1c9" \
    "2c7d32141f3a001fbdca78003ecf32260232340431f01fc3b70021ff24cd9f02210025cd9f0221c026cd9f021100403e2a32" \
    "00403e80320140af32121f3e02322f1f3a141f473a001fb8caa600cd1300c3a6003a011fb7ca9300213027cd9f0221061f11" \
    "201f010b00edb03a2a1fb7cae9002a261fed5b221fb7ed523e01cae6003c322a1f2a201fed5b241fb7ed5222301f3a0e1f32" \
    "1a023262043a0f1f321e023266043e0132331faf322d1f32321f322a023a0f1ffe02d2f003af322f1fd92a041fcdb4022a02" \
    "1f11001bd91100400604213f0122a701c3640105c2640121580122a701210f27cd9f0221001b010000c358011a0fda0402d9" \
    "7bd995faff01d93e0132121f3a111fb7c2a9013a00400fdcd401eda0eda0eda03a00400fdcd401eda0eda0eda03a00400fdc" \
    "d401eda0eda07dd6007cde00f40903161baf32121fd9c35801af32121fd9e521c201222802e11a0fda04023a111fb7c2b601" \
    "3a111fb7c2b601e5216401222802e1c364010fdaf9013e273200403e1f3201403e2a320040d97e1c121d043a1a02814f3a1e" \
    "028d6fd9c9d9cd3402d9c91a0fd2ff010fda2e023e27121c3e1f121d3e2a127e1c121d0479c6004f7dce006fd97bd995fe80" \
    "00da640100c3ff01cd3402c320023e27121c3e3f121d3e2a127e1c121d043a1a02814f3a1e028d6f3a331fb7ca5c02af3233" \
    "1f0600c9af900600c8f8e5212d1f86d26c023eff77e13ed7322a02c9f578e603c29d02d97bd995fe08da98023a1a02814f3a" \
    "1e028d6f3a2d1f3d322d1fc29d023e00322a02f1c93a004087da9f027c3200407d3201403e2a320040c9cdba02c3e302222b" \
    "1f7d3200600f3200600f3200600f3200600f3200600f3200600f3200600f3200600f7c320060c93a221fbdc2f7023a231fbc" \
    "c2f7022a201fc3fa022100007d329801327c047c329b01327f04c9161bcdd1033a00400fdcd4013a9801477d904f7b915f3a" \
    "9b01b7c23d032a2b1f23cdba023a00400fdcd401cde302210080c363033a2a1f3dca5b03fa9a033dc2b5032a261fcdba023a" \
    "00400fdcd401cde3023e0132321f2a241fcdd1033a00400fdcd40179b7ca8a030600eda0e28803eda0e288033a00400fdcd4" \
    "01c37403161b3a9801477d903a9b01477c98f20903c921d1037d329801327c047c329b01327f043e03322a1f3e12322e1f21" \
    "c9033a2e1f3d322e1fc2630331f01fd9c3930080808080808080803a111fb7c8af32121f3a00400fdcd4013a111fb7c2da03" \
    "3e0132121fc3d1033eff32121f3a111fb7c2f5033e01322f1f2a041fcdb402210f27cd9f022a021f1100400100007e081a0f" \
    "d218040fda38043e27121c3e1f121d3e2a12081c121d04cd600400c316043e27121c3e3f121d3e2a12081c121d04cd6004af" \
    "900600ca1604fa160447cd600405c25604c3160479c6004f7dce006fd27a0424c27a042680e52a2b1f23cdb402e17dd6007c" \
    "de00f83a2a1f3dfaa104c29704d5ed5b301fb7ed52d1c37a042a261fcdb4022a241fc931f01fc39300fe81c264002c7d3214" \
    "1f3a001fbdcac0043ecf3226023234043a0e1f321a023262043a0f1f321e023266043a0f1ffe02da61003a2f1fb7c261003a" \
    "2a1ffe03ca6100e1f13eff32121f3a111fb7c2f0043e01322f1fd97bd995d94f0600b7ed427cb7fa190511008019e52a2b1f" \
    "2b222b1fe13a321fb7ca8805e52a2b1fed5b261fb7ed52e1da4405c28805ed5b241febb7ed52da4005c35005ebc38805ed5b" \
    "241febb7ed52110080193a2a1f3dc26905ed5b301fe537ed52da680523e3e1c35705e1eb2a221f222b1f2a201fb7ed527cb7" \
    "fa880511008019e52a2b1f2b222b1fe1e52a2b1fcdb402e1e5d9e131f01fc31604"
  )

  def test_the_driver_is_the_bytes_it_was
    assert_equal PLAIN_DRIVER, Recordings.driver.code.pack("C*").unpack1("H*")
  end

  def test_the_driver_with_glides_is_the_bytes_it_was
    assert_equal GLIDING_DRIVER, Recordings.driver(glides: true).code.pack("C*").unpack1("H*")
  end
end
