# frozen_string_literal: true

require "song_slides_on_wakes"

# A Genesis cartridge's first square voice as the chip is written it, a frame at a time, for the
# test of slides on each of the Genesis's players (SongSlidesOnWakes).
module GenesisSlidesHeard
  include SongSlidesOnWakes

  private def console = :genesis

  # The length of wave the voice holds as each frame is shown. A tone is two bytes written to the
  # PSG: the voice and its low four bits, then the high six.
  private def tones_by_frame(rom, frames:)
    latch = 0x80 | (VBlank::IR::Backends::Genesis::ChipWrites::SQUARE_VOICES.fetch(1) << 5)
    low = nil
    tone = 0
    VBlank::Playthroughs::Probe.open(rom) do |probe|
      probe.watch_sound
      Array.new(frames) do
        probe.step.sound_writes.each do |write|
          next unless write.chip == :psg

          if write.value.anybits?(0x80)
            low = (write.value & 0xF0) == latch ? write.value & 0x0F : nil
          elsif low
            tone = low | ((write.value & 0x3F) << 4)
            low = nil
          end
        end
        tone
      end
    end
  end
end
