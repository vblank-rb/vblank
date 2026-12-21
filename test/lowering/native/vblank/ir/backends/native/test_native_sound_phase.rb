# frozen_string_literal: true

require "test_helper"
require "sound_comparison"

# Where the volume steps of a note fall depends on how long the cartridge takes to turn its sound
# on: the console's frame sequencer counts from power-on, so a longer setup moves every step.
# The desktop build is handed the console's phase by the helper, and so a note lasts as long on
# both whatever the setup (see SoundComparison#assert_native_sounds_like_the_console).
class TestNativeSoundPhase < Minitest::Test
  include SoundComparison

  SETUP_SPINS = [0, 2500, 5000, 7500, 12_000].freeze

  SETUP_SPINS.each do |spins|
    define_method(:"test_a_beep_fades_in_step_with_the_console_after_#{spins}_turns_of_setup") do
      program = program_of do
        count = var :count, 0
        repeat(spins) { count += 1 } if spins.positive?
        enable_sound
        game_loop do
          count += 1
          beep 440, duty: :quarter, decay: :medium, volume: 15 if count == 4 + spins
        end
      end

      assert_native_sounds_like_the_console program, frames: 70, voices: [:square2]
    end
  end
end
