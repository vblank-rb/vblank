# frozen_string_literal: true

require "test_helper"

# A game on the blank clock publishes its pass's requests at its wait (rt_timer_publish), stamping
# them with the blank that ends the pass: the frame count and one. The vertical-blank interrupt
# raises the two bytes of that count one after the other, with interrupts on while the game waits,
# so a blank between the publish's two reads gives a low byte from before the blank and a high byte
# from after it: where the low byte wraps from 0xFF, a stamp 256 frames ahead, and otherwise a
# stamp one blank late. The count is therefore read once, with interrupts held off for the
# instructions that read it.
#
# No run reaches the blank in those few instructions on purpose, so this reads the instructions
# the cartridge holds: the SM83's DI (0xF3), EI (0xFB) and LD A,(nn) (0xFA).
class TestGBCTimerPublishFrameCount < Minitest::Test
  GBC = VBlank::IR::Backends::GBC
  DI = 0xF3
  EI = 0xFB
  LD_A_FROM_ADDRESS = 0xFA

  # The longest the window that reads the count may be, in bytes of code: the four instructions
  # that read it (twelve bytes with the loads between) and the DI and EI that bracket them.
  MOST_WINDOW_BYTES = 16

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

  private def publish_bytes
    cartridge = GBC.new.build(blank_clock_program)
    places = cartridge.built
    start = places.code.fetch("rt_timer_publish")
    count = places.runtime.fetch(GBC::Runtime::Frame::FRAMES)
    offset = start.bank.zero? ? start.address : (start.bank * 0x4000) + (start.address - 0x4000)
    [cartridge.bytes.byteslice(offset, 80).bytes, count]
  end

  def test_the_two_bytes_of_the_frame_count_are_read_once_with_interrupts_held_off
    bytes, count = publish_bytes
    reads = ->(address) { (0...bytes.size - 2).select { |at| bytes[at, 3] == [LD_A_FROM_ADDRESS, address & 0xFF, address >> 8] } }
    low = reads.(count)
    high = reads.(count + 1)

    assert_equal 1, low.size, "the low byte is read once"
    assert_equal 1, high.size, "the high byte is read once"
    held_from = bytes[0...low.first].rindex(DI)
    held_to = bytes.index(EI)

    refute_nil held_from, "interrupts are held off before the count is read"
    assert_operator held_to, :>, high.first, "and let back in after it"
    assert_operator held_to - held_from, :<=, MOST_WINDOW_BYTES
  end
end
