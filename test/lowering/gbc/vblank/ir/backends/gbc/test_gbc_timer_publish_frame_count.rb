# frozen_string_literal: true

require "test_helper"
require "sm83_instructions"

# A game on the blank clock publishes its pass's requests at its wait (rt_timer_publish), stamping
# them with the blank that ends the pass: the frame count and one. The vertical-blank interrupt
# raises the two bytes of that count one after the other, with interrupts on while the game waits,
# so a blank between the publish's two reads gives a low byte from before the blank and a high byte
# from after it: where the low byte wraps from 0xFF, a stamp 256 frames ahead, and otherwise a
# stamp one blank late. The count is therefore read once, with interrupts held off for the
# instructions that read it.
#
# No run reaches the blank in those few instructions on purpose, so this reads the instructions the
# cartridge holds, the whole routine, decoded one instruction at a time (an operand byte that looks
# like a DI is not one): the SM83's DI, EI and LD A,(nn).
class TestGBCTimerPublishFrameCount < Minitest::Test
  GBC = VBlank::IR::Backends::GBC
  DI = SM83Instructions::DI
  EI = SM83Instructions::EI
  LD_A_FROM_ADDRESS = SM83Instructions::LD_A_FROM_ADDRESS

  # The most instructions the window that reads the count may hold: DI, the two loads of the count
  # with the add and the add with carry between them and the two moves into DE, and the EI.
  MOST_WINDOW_INSTRUCTIONS = 8

  private def blank_clock_program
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
    builder.program
  end

  # Every instruction of rt_timer_publish, from its first to its RET, and where the frame count is.
  private def publish_instructions
    cartridge = GBC.new.build(blank_clock_program)
    places = cartridge.built
    count = places.runtime.fetch(GBC::Runtime::Frame::FRAMES)
    [SM83Instructions.decode(SM83Instructions.bytes_at(cartridge, "rt_timer_publish")), count]
  end

  def test_the_two_bytes_of_the_frame_count_are_read_once_with_interrupts_held_off
    instructions, count = publish_instructions
    reads = lambda do |address|
      instructions.each_index.select { |at| instructions[at].opcode == LD_A_FROM_ADDRESS && instructions[at].operands == [address & 0xFF, address >> 8] }
    end
    low = reads.(count)
    high = reads.(count + 1)

    assert_equal 1, low.size, "the low byte is read once"
    assert_equal 1, high.size, "the high byte is read once"
    held_from = (0...low.first).to_a.reverse.find { |at| instructions[at].opcode == DI }
    held_to = (high.first...instructions.size).find { |at| instructions[at].opcode == EI }

    refute_nil held_from, "interrupts are held off before the count is read"
    refute_nil held_to, "and let back in after it"
    assert_operator held_to - held_from + 1, :<=, MOST_WINDOW_INSTRUCTIONS
  end
end
