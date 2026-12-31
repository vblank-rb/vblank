# frozen_string_literal: true

require "ruby_dos_emulator"

# How long a frame is on DOS, in DOSBox's cycles, for a cost test to turn the share of the time a
# routine took into cycles. A frame of the plain screen is a picture of the card's, about seventy a
# second, and the emulated machine is given a fixed number of cycles each second. The dots of the
# card's clock that the console's description counts a frame in are not those cycles.
module DOSFrameCycles
  SCREEN = VBlank::Console.described(:dos)
  PLAIN_SCREEN = (RubyDOSEmulator::Core::CYCLES_A_SECOND * SCREEN.frame_seconds).round
end
