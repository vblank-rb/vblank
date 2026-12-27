# frozen_string_literal: true

require "test_helper"

VBlank::IR::Backends.console_build(:PS1, title: "PS1") # loads the PlayStation's own files

# The Ruby model of the PlayStation's maths chip (PS1::GTE), held to the chip's documentation
# (psx-spx, "Geometry Transformation Engine (GTE)",
# https://psx-spx.consoledev.net/geometrytransformationenginegte/). Every number here is worked by
# hand from that page's formulas, never taken from the model. A test of something the page does
# not say says it rests on Beetle PSX, the emulator's chip.
class TestPS1GTE < Minitest::Test
  GTE = VBlank::IR::Backends::PS1::GTE
  ONE = 4096 # one whole, as the chip's matrices keep it (12 bits of fraction)

  # FLAG, by what each bit marks (psx-spx, "cop2r63 (cnt31) - FLAG"). Bit 31 is set with any of
  # bits 30 to 23 and 18 to 13.
  ERROR = 1 << 31
  MAC1_OVER = 1 << 30
  MAC3_UNDER = 1 << 25
  IR1_SATURATED = 1 << 24
  IR2_SATURATED = 1 << 23
  IR3_SATURATED = 1 << 22
  SZ_SATURATED = 1 << 18
  DIVIDE_OVERFLOW = 1 << 17
  MAC0_OVER = 1 << 16
  MAC0_UNDER = 1 << 15
  SX_SATURATED = 1 << 14
  SY_SATURATED = 1 << 13
  IR0_SATURATED = 1 << 12

  # A chip looking straight ahead: no turning, no moving, the screen's middle at (160, 120) and a
  # focal length of 200.
  def straight_ahead(h: 200)
    chip = GTE.new
    chip.write(:rt11_12, ONE)
    chip.write(:rt22_23, ONE)
    chip.write(:rt33, ONE)
    chip.write(:ofx, 160 << 16)
    chip.write(:ofy, 120 << 16)
    chip.write(:h, h)
    chip
  end

  def point(chip, number, x, y, z)
    chip.write(:"vxy#{number}", (x & 0xFFFF) | ((y & 0xFFFF) << 16))
    chip.write(:"vz#{number}", z & 0xFFFF)
  end

  # A screen point register read back as [x, y].
  def screen(chip, name)
    word = chip.read(name)
    [signed16(word), signed16(word >> 16)]
  end

  def signed16(bits) = ((bits & 0xFFFF) ^ 0x8000) - 0x8000
  def signed32(bits) = ((bits & 0xFFFF_FFFF) ^ 0x8000_0000) - 0x8000_0000
  def read_all(chip, *names) = names.map { |name| signed32(chip.read(name)) }

  # H over SZ with 16 bits of fraction, by the chip's own steps: for 1000 over 1000 the table's
  # entry 244 is 5, the two steps of the reciprocal give 65,572 and 67,109, and the product rounds
  # to 65,536, one whole.
  def test_the_divide_takes_the_chips_own_steps
    assert_equal 0x10000, GTE.new.divide(1000, 1000)
    assert_equal 0x10000, GTE.new.divide(1, 1)
    assert_equal 0x18000, GTE.new.divide(3, 2)
    assert_equal 13_107, GTE.new.divide(200, 1000) # a fifth of 65,536 is 13,107.2
    assert_equal 0x1FFFE, GTE.new.divide(0xFFFF, 0x8000)
  end

  # The page's own pair, whose sum comes to 20000h and is held to 1FFFFh with no flag
  # ("GTE Division Inaccuracy").
  def test_the_divide_holds_its_quotient_to_its_most_without_a_flag
    chip = GTE.new

    assert_equal 0x1FFFF, chip.divide(0xFE3F, 0x7F20)
    assert_equal 0, chip.read(:flag)
  end

  # 100 over 65: the table's entry 4 is F7h, the first step gives 65,552 and the second's product
  # ends in 80h, so the 80h added before the shift takes it up to 129,056, and 51,200 times that
  # comes to 100,825. Adding 7Fh would give 100,824.
  def test_the_divide_rounds_its_reciprocal_up_from_a_half
    assert_equal 100_825, GTE.new.divide(100, 65)
  end

  def test_the_divide_overflows_from_h_twice_sz_up
    [[2, 1], [3, 1], [200, 100], [200, 0], [0, 0]].each do |h, sz|
      chip = GTE.new

      assert_equal 0x1FFFF, chip.divide(h, sz), "#{h} over #{sz}"
      assert_equal ERROR | DIVIDE_OVERFLOW, chip.read(:flag), "#{h} over #{sz}"
    end
    chip = GTE.new
    chip.divide(199, 100)

    assert_equal 0, chip.read(:flag)
  end

  def test_rtps_lands_a_point
    chip = straight_ahead
    point(chip, 0, 100, 50, 1000)
    chip.rtps

    assert_equal [100, 50, 1000], read_all(chip, :mac1, :mac2, :mac3)
    assert_equal [100, 50, 1000], read_all(chip, :ir1, :ir2, :ir3)
    assert_equal 1000, chip.read(:sz3)
    # A fifth of 100 is 20 exactly, but the chip's 13,107 is a hair under a fifth and it rounds
    # down.
    assert_equal [179, 129], screen(chip, :sxy2)
    assert_equal 0, chip.read(:flag)
  end

  def test_rtps_rounds_a_point_left_of_and_above_the_middle_down_too
    chip = straight_ahead
    point(chip, 0, -100, -50, 1000)
    chip.rtps

    assert_equal [140, 110], screen(chip, :sxy2) # 140.0001 and 110.0002
  end

  def test_a_product_with_a_fraction_rounds_down_below_zero
    chip = straight_ahead
    chip.write(:rt11_12, ONE / 2)
    point(chip, 0, -1, 0, 1000)
    chip.rtps

    assert_equal(-1, signed32(chip.read(:mac1))) # minus a half, down
  end

  def test_the_screen_and_depth_queues_keep_the_last_points
    chip = straight_ahead
    [[10, 0, 1000], [20, 0, 2000], [30, 0, 500]].each_with_index { |xyz, number| point(chip, number, *xyz) }
    chip.rtpt

    assert_equal [[161, 120], [162, 120], [171, 120]], %i[sxy0 sxy1 sxy2].map { |name| screen(chip, name) }
    assert_equal [0, 1000, 2000, 500], %i[sz0 sz1 sz2 sz3].map { |name| chip.read(name) }

    point(chip, 0, 100, 50, 1000) # the fourth corner of a face pushes the first off the queue
    chip.rtps

    assert_equal [[162, 120], [171, 120], [179, 129]], %i[sxy0 sxy1 sxy2].map { |name| screen(chip, name) }
    assert_equal [1000, 2000, 500, 1000], %i[sz0 sz1 sz2 sz3].map { |name| chip.read(name) }
    assert_equal screen(chip, :sxy2), screen(chip, :sxyp)
  end

  def test_a_point_at_no_depth_overflows_the_divide
    chip = straight_ahead
    point(chip, 0, 100, 0, 0)
    chip.rtps

    assert_equal 0, chip.read(:sz3)
    assert_equal [359, 120], screen(chip, :sxy2) # 160 + 100 times 1FFFFh, over 10000h
    assert_equal ERROR | DIVIDE_OVERFLOW, chip.read(:flag)
  end

  def test_a_point_behind_holds_its_depth_at_nought
    chip = straight_ahead
    point(chip, 0, 0, 0, -5)
    chip.rtps

    assert_equal 0, chip.read(:sz3)
    assert_equal(-5, signed32(chip.read(:ir3)))
    assert_equal ERROR | SZ_SATURATED | DIVIDE_OVERFLOW, chip.read(:flag)
  end

  def test_h_at_twice_the_depth_and_either_side
    [[399, false], [400, true], [401, true]].each do |h, overflows|
      chip = straight_ahead(h: h)
      point(chip, 0, 0, 0, 200)
      chip.rtps

      assert_equal overflows ? ERROR | DIVIDE_OVERFLOW : 0, chip.read(:flag), "h #{h}"
    end
  end

  # IR1 to IR3 hold -8000h to 7FFFh, or nought to 7FFFh where lm is set. IR3's flag is not one of
  # those that set bit 31.
  def test_the_vector_saturates_at_each_limit
    [[:trx, 0x7FFF, false, 0x7FFF, 0], [:trx, 0x8000, false, 0x7FFF, ERROR | IR1_SATURATED],
     [:trx, -0x8000, false, -0x8000, 0], [:trx, -0x8001, false, -0x8000, ERROR | IR1_SATURATED],
     [:trx, -1, true, 0, ERROR | IR1_SATURATED], [:try, 0x8000, false, 0x7FFF, ERROR | IR2_SATURATED],
     [:trz, 0x8000, false, 0x7FFF, IR3_SATURATED], [:trz, -1, true, 0, IR3_SATURATED]].each do |register, moved, lm, held, flags|
      chip = GTE.new
      chip.write(register, moved & 0xFFFF_FFFF)
      chip.mvmva(matrix: :rotation, vector: :v0, translation: :translation, lm: lm)
      vector = { trx: :ir1, try: :ir2, trz: :ir3 }.fetch(register)

      assert_equal held, signed32(chip.read(vector)), "#{register} #{moved} lm #{lm}"
      assert_equal flags, chip.read(:flag), "#{register} #{moved} lm #{lm}"
    end
  end

  # RTPS tells IR3's flag by -8000h to 7FFFh whether lm is set or not, though lm still holds IR3.
  def test_rtps_tells_the_third_flag_as_if_lm_were_clear
    chip = straight_ahead
    point(chip, 0, 0, 0, -5)
    chip.rtps(lm: true)

    assert_equal 0, chip.read(:ir3)
    assert_equal ERROR | SZ_SATURATED | DIVIDE_OVERFLOW, chip.read(:flag)
  end

  def test_depth_and_screen_saturate_at_each_limit
    # A point so far that its depth passes FFFFh, with H low enough not to overflow.
    chip = straight_ahead
    chip.write(:trz, 0x1_0000)
    chip.rtps

    assert_equal 0xFFFF, chip.read(:sz3)
    assert_equal ERROR | SZ_SATURATED, chip.read(:flag) & ~IR3_SATURATED

    # 2,000 across at a depth of 200 lands 2,000 pixels from the middle: the screen stops at -400h
    # and 3FFh.
    [[2000, 2000, [1023, 1023]], [-2000, -2000, [-1024, -1024]]].each do |x, y, landed|
      chip = straight_ahead
      point(chip, 0, x, y, 200)
      chip.rtps

      assert_equal landed, screen(chip, :sxy2)
      assert_equal ERROR | SX_SATURATED | SY_SATURATED, chip.read(:flag)
    end
  end

  # IR0 is DQA times the quotient plus DQB, over 1000h, held to 0..1000h; MAC0 is that sum.
  def test_the_depth_cue_saturates_and_its_flag_is_no_error
    chip = straight_ahead
    chip.write(:dqb, 0x100_1000)
    point(chip, 0, 0, 0, 1000)
    chip.rtps

    assert_equal 0x1000, chip.read(:ir0)
    assert_equal IR0_SATURATED, chip.read(:flag)

    chip = straight_ahead
    chip.write(:dqa, -1 & 0xFFFF)
    point(chip, 0, 0, 0, 1000)
    chip.rtps

    assert_equal(-13_107, signed32(chip.read(:mac0)))
    assert_equal 0, chip.read(:ir0)
    assert_equal IR0_SATURATED, chip.read(:flag)
  end

  def test_the_sums_flag_their_overflows
    # MAC0 past 32 bits, both ways.
    [[0x7FFF_FFFF, 1, MAC0_OVER], [-0x8000_0000, -1, MAC0_UNDER]].each do |dqb, dqa, flag|
      chip = straight_ahead
      chip.write(:dqb, dqb & 0xFFFF_FFFF)
      chip.write(:dqa, dqa & 0xFFFF)
      point(chip, 0, 0, 0, 1000)
      chip.rtps

      assert_equal ERROR | flag, chip.read(:flag) & ~IR0_SATURATED
    end

    # MAC1..3 past 44 bits: the largest translation is just under, and any product over it passes.
    chip = straight_ahead
    chip.write(:trx, 0x7FFF_FFFF)
    point(chip, 0, 1, 0, 0)
    chip.mvmva(matrix: :rotation, vector: :v0, translation: :translation, sf: false)

    assert_equal MAC1_OVER, chip.read(:flag) & MAC1_OVER

    chip = straight_ahead
    chip.write(:trz, 0x8000_0000)
    point(chip, 0, 0, 0, -1)
    chip.mvmva(matrix: :rotation, vector: :v0, translation: :translation)

    assert_equal MAC3_UNDER, chip.read(:flag) & MAC3_UNDER
  end

  def test_mvmva_multiplies_the_chosen_matrix_and_vector
    chip = GTE.new
    # A quarter turn about the depth axis: across becomes down, down becomes back across.
    chip.write(:rt11_12, -ONE << 16 & 0xFFFF_0000)
    chip.write(:rt13_21, ONE << 16)
    chip.write(:rt33, ONE)
    [[:trx, 10], [:try, 20], [:trz, 30]].each { |register, moved| chip.write(register, moved) }
    point(chip, 1, 1, 2, 3)
    chip.mvmva(matrix: :rotation, vector: :v1, translation: :translation)

    assert_equal [8, 21, 33], read_all(chip, :mac1, :mac2, :mac3)
    assert_equal [8, 21, 33], read_all(chip, :ir1, :ir2, :ir3)

    chip.mvmva(matrix: :rotation, vector: :ir, translation: :none)

    assert_equal [-21, 8, 33], read_all(chip, :mac1, :mac2, :mac3)
  end

  # With the far colour chosen as the translation, the chip leaves only the last two products of
  # each row (psx-spx, "MVMVA Selectors").
  def test_mvmva_with_the_far_colour_keeps_two_products_of_each_row
    chip = straight_ahead
    [[:rfc, 1000], [:gfc, 2000], [:bfc, 3000]].each { |register, colour| chip.write(register, colour) }
    point(chip, 0, 5, 6, 7)
    chip.mvmva(matrix: :rotation, vector: :v0, translation: :far_color)

    assert_equal [0, 6, 7], read_all(chip, :mac1, :mac2, :mac3)
  end

  # The far colour's own sum is cut to 32 bits before it is held to IR1's limits: 100000h with
  # the 12 bits of fraction left on is 2 to the 32nd, which cuts to nought and sets no flag. This
  # rests on Beetle PSX.
  def test_the_far_colour_is_cut_to_32_bits_before_it_is_flagged
    chip = straight_ahead
    chip.write(:rfc, 0x10_0000)
    point(chip, 0, 0, 0, 0)
    chip.mvmva(matrix: :rotation, vector: :v0, translation: :far_color, sf: false)

    assert_equal 0, chip.read(:flag)
  end

  def test_nclip_says_which_way_the_three_screen_points_go_round
    [[[[0, 0], [10, 0], [0, 10]], 100], [[[0, 0], [0, 10], [10, 0]], -100], [[[0, 0], [5, 5], [10, 10]], 0],
     [[[-3, -2], [7, -2], [-3, 8]], 100]].each do |corners, area|
      chip = GTE.new
      corners.each { |x, y| chip.write(:sxyp, (x & 0xFFFF) | ((y & 0xFFFF) << 16)) }
      chip.nclip

      assert_equal area, signed32(chip.read(:mac0)), corners.inspect
      assert_equal 0, chip.read(:flag)
    end
  end

  def test_the_average_depth_of_three_and_of_four
    chip = GTE.new
    [[:sz0, 100], [:sz1, 300], [:sz2, 600], [:sz3, 900]].each { |register, depth| chip.write(register, depth) }
    chip.write(:zsf3, 1365) # about a third
    chip.write(:zsf4, 1024) # a quarter
    chip.avsz3

    assert_equal 2_457_000, chip.read(:mac0) # 1,800 times 1,365
    assert_equal 599, chip.read(:otz)        # over 1000h, down

    chip.avsz4

    assert_equal 475, chip.read(:otz) # 1,900 times 1,024, over 1000h
    assert_equal 0, chip.read(:flag)

    chip.write(:zsf3, ONE)
    %i[sz1 sz2 sz3].each { |register| chip.write(register, 0xFFFF) }
    chip.avsz3

    assert_equal 0xFFFF, chip.read(:otz)
    assert_equal ERROR | SZ_SATURATED, chip.read(:flag)

    chip.write(:zsf3, -1 & 0xFFFF)
    chip.avsz3

    assert_equal 0, chip.read(:otz)
    assert_equal ERROR | SZ_SATURATED, chip.read(:flag)
  end

  # What MFC2 and CFC2 give back: narrow registers sign-extended or not as psx-spx lists them, H
  # sign-extended though it is used unsigned.
  def test_registers_read_back_as_the_chip_extends_them
    chip = GTE.new
    { vz0: [0xFFFF, 0xFFFF_FFFF], ir1: [0x8000, 0xFFFF_8000], sz1: [0xFFFF_FFFF, 0xFFFF], otz: [0x1_8000, 0x8000],
      h: [0x8000, 0xFFFF_8000], rt33: [0x8000, 0xFFFF_8000], zsf3: [0xFFFF, 0xFFFF_FFFF], dqa: [0x8000, 0xFFFF_8000],
      vxy2: [0x8000_7FFF, 0x8000_7FFF], rt11_12: [0x8000_7FFF, 0x8000_7FFF], trx: [0x8000_0001, 0x8000_0001],
      flag: [0xFFFF_FFFF, 0xFFFF_F000] }.each do |register, (written, read)|
      chip.write(register, written)

      assert_equal read, chip.read(register), register
    end
  end

  def test_each_command_starts_with_no_flags
    chip = straight_ahead
    point(chip, 0, 0, 0, -5)
    chip.rtps
    point(chip, 0, 0, 0, 1000)
    chip.rtps

    assert_equal 0, chip.read(:flag)
  end

  # RTPT's flags are those of all three points.
  def test_rtpt_keeps_the_flags_of_every_point
    chip = straight_ahead
    point(chip, 0, 0, 0, -5)
    point(chip, 1, 0, 0, 1000)
    point(chip, 2, 0, 0, 1000)
    chip.rtpt

    assert_equal ERROR | SZ_SATURATED | DIVIDE_OVERFLOW, chip.read(:flag)
  end

  # A command is a word whose fields pick what it works on (psx-spx, "GTE Coordinate Calculation
  # Commands"): the opcode in bits 0-5, lm in bit 10, sf in bit 19, and MVMVA's matrix, vector and
  # translation in bits 17-18, 15-16 and 13-14.
  def test_a_command_word_is_run_as_the_command_it_names
    assert_equal 0x4A080001, GTE.command_word(:rtps)
    assert_equal 0x4A080030, GTE.command_word(:rtpt)
    assert_equal 0x4A000006, GTE.command_word(:nclip)
    assert_equal 0x4A00002D, GTE.command_word(:avsz3)
    assert_equal 0x4A00002E, GTE.command_word(:avsz4)
    assert_equal 0x4A080012, GTE.command_word(:mvmva)
    assert_equal 0x4A0F6412, GTE.command_word(:mvmva, matrix: :garbage, vector: :v2, translation: :none, lm: true)

    chip = straight_ahead
    point(chip, 0, 100, 50, 1000)
    chip.execute(GTE.command_word(:rtps))

    assert_equal [179, 129], screen(chip, :sxy2)
  end
end
