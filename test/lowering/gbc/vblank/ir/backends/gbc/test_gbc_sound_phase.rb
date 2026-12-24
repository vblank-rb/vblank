# frozen_string_literal: true

require "test_helper"
require "compiled_program"
require "sound_comparison"

# Where the volume steps of a note fall depends on how long the cartridge takes to turn its sound
# on: the Color's frame sequencer is stepped from the divider, which counts from power-on. The
# desktop build is handed the console's phase by the helper (Diagnostics::SoundPhase), and so a
# note lasts as long on both whatever the setup.
class TestGBCSoundPhase < Minitest::Test
  include CompiledProgram
  include SoundComparison

  private def beep_after_setup(spins)
    compiled_program(options: VBlank::Cartridge::Options.new(console: :gbc)) do
      count = 0
      repeat(spins) { count += 1 } if spins.positive?
      enable_sound
      game_loop do
        count += 1
        beep 440, duty: :quarter, decay: :medium, volume: 15 if count == 4 + spins
      end
    end
  end

  [150, 300, 450, 750, 900, 1050, 1500, 1800, 2000].each do |spins|
    define_method(:"test_a_beep_fades_in_step_with_the_console_after_#{spins}_turns_of_setup") do
      assert_native_sounds_like_the_console beep_after_setup(spins), frames: 70, voices: [:square2]
    end
  end
end
