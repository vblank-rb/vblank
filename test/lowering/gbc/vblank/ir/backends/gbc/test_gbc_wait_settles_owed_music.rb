# frozen_string_literal: true

require "test_helper"
require "sm83_instructions"

# A game on the blank clock with music ends its wait by playing the frames it owes (rt_music_owed,
# which lets interrupts back in as it returns). A blank taken after that, while the game is still
# marked as waiting, is owed again and nothing plays it until the next pass's wait: its wake is a
# pass late. So the wait looks at what is owed again with interrupts held off, and clears the mark
# before the EI that follows, so that a blank after it plays its own wake.
#
# No run can put a blank between those few instructions on purpose (the core has no
# instruction-level interrupt injection), so this reads the instructions the cartridge holds,
# decoded one at a time, and pins their order.
class TestGBCWaitSettlesOwedMusic < Minitest::Test
  GBC = VBlank::IR::Backends::GBC
  Frame = GBC::Runtime::Frame
  Instructions = SM83Instructions

  private def blank_clock_cartridge
    builder = VBlank::Builder.new(options: VBlank::Cartridge::Options.new(console: :gbc))
    builder.instance_eval do
      enable_sound
      song(:tune) do
        tempo 600
        8.times { note :C4, :eighth }
      end
      passes = 0
      game_loop do
        play_song :tune if passes == 1
        passes += 1
      end
    end
    builder.finalize_program
    GBC.new.build(builder.program)
  end

  # Interrupts are off, then the owed count is read, before the wait takes a step to end.
  def test_the_wait_reads_what_is_owed_with_interrupts_held_off
    cartridge = blank_clock_cartridge
    owed = cartridge.built.runtime.fetch(Frame::MUSIC_OWED)
    settle = Instructions.decode(Instructions.bytes_at(cartridge, "rt_wait_vblank_settle"), stops: [0x28]) # JR Z

    assert_equal Instructions::DI, settle.first.opcode
    assert_equal [Instructions::LD_A_FROM_ADDRESS, [owed & 0xFF, owed >> 8]], [settle[1].opcode, settle[1].operands]
    assert_equal 0x28, settle.last.opcode
  end

  # The mark that says the game is waiting is cleared before interrupts come back in.
  def test_the_waiting_mark_is_cleared_before_interrupts_come_back_in
    cartridge = blank_clock_cartridge
    waiting = cartridge.built.runtime.fetch(Frame::WAITING)
    from_buttons = Instructions.decode(Instructions.bytes_at(cartridge, "rt_wait_vblank_buttons"), stops: [Instructions::EI])
    cleared = Instructions.positions_addressing(from_buttons, Instructions::LD_ADDRESS_FROM_A, waiting)

    assert_equal 1, cleared.size, "the mark is cleared once before the EI"
    assert_operator cleared.first, :<, from_buttons.size - 1
  end
end
