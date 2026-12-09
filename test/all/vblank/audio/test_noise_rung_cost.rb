# frozen_string_literal: true

require "test_helper"
require "open3"

# Sound.noise_rung picks the rung of the noise voice's ladder nearest a pitch. A song of noise notes
# asks it for every note of every pass in the interpreter and in a checked run, so it must not make
# the ladder's 112 pairs again on each ask.
class TestNoiseRungCost < Minitest::Test
  Sound = VBlank::Audio::Sound

  RUBY = RbConfig.ruby
  LIB = VBlank.root.join("lib").to_s

  # Objects made by 200 asks, counted in a Ruby of its own where nothing else allocates.
  COUNT_OBJECTS_MADE = <<~SCRIPT
    require "vblank"
    sound = VBlank::Audio::Sound
    sound.noise_rung(1000.0)
    GC.start
    GC.disable
    before = GC.stat(:total_allocated_objects)
    200.times { |at| sound.noise_rung(100.0 + (at * 90)) }
    puts GC.stat(:total_allocated_objects) - before
  SCRIPT

  def test_asking_for_a_rung_does_not_make_the_ladder_again
    output, status = Open3.capture2e(RUBY, "-I", LIB, "-e", COUNT_OBJECTS_MADE)

    assert_predicate status, :success?, output
    # The ladder made again was about 116 objects an ask; a rung found in the one table makes 2.
    assert_operator output.lines.last.to_i, :<, 1000, "the ladder of rungs was made again for an ask"
  end

  def test_the_rung_is_the_nearest_to_the_pitch
    [100.0, 440.0, 1000.0, 4096.0, 65_536.0, 262_144.0, 1_000_000.0].each do |hz|
      nearest = Sound::NOISE_DIVIDERS.flat_map { |divider| Sound::NOISE_HALVINGS.map { |halvings| [divider, halvings] } }
                                     .min_by { |divider, halvings| (Sound.noise_rung_hz(divider, halvings) - hz).abs }

      assert_equal nearest, Sound.noise_rung(hz), "the rung for #{hz} Hz"
    end
  end
end
