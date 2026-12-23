# frozen_string_literal: true

require "test_helper"
require "song_slides_on_wakes"

# A slide on the Super Nintendo's sound driver timer takes the time its setting names. The sound
# chip has no slide of its own, so the sound program steps it, read here off the voice's pitch
# registers.
class TestSNESSongSlidesOnWakes < Minitest::Test
  include SongSlidesOnWakes

  SNES = VBlank::IR::Backends::SNES

  private def console = :snes

  # The sound unit's timer counts 8000 a second, so a rate divides that, and 40 is the slow one:
  # a frame and a half each wake.
  private def rates = [40, 80, 125, 250]

  private def pitch_by_frame(program, frames:)
    rom = SNES.new.build(program, title: "SLIDES")
    voice = SNES::DSPWrites::CHANNEL_VOICES.fetch(1) << 4
    registers = [voice + SNES::DSPWrites::PITCH_LOW, voice + SNES::DSPWrites::PITCH_HIGH]
    held = registers.to_h { |register| [register, 0] }
    VBlank::Playthroughs::Probe.open(rom) do |probe|
      probe.watch_sound
      Array.new(frames) do
        probe.step.sound_writes.each { |write| held[write.address] = write.value if write.chip == :dsp && held.key?(write.address) }
        held.values_at(*registers).then { |low, high| low | (high << 8) }
      end
    end
  end
end
