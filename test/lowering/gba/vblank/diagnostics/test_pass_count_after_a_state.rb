# frozen_string_literal: true

require "test_helper"
require "stringio"
require "tmpdir"

# The Advance's count of passes after a saved state is put back (Verifier#put_passes_back): the
# emulator's own state holds no count, so it is carried beside it, and the count read after the state
# loads and some frames play is the count of a run that played them all from power-on. Asked at each of
# the first frames, the ones before the loop's first pass among them, where the pass in flight is not
# yet one.
class TestPassCountAfterAState < Minitest::Test
  FRAMES_AFTER = 6

  private def counting
    VBlank.build("COUNTING", console: :gba, out: StringIO.new, err: StringIO.new) do
      screen :bitmap
      count = var :count, 0
      game_loop { count += 1 }
    end
  end

  private def counted_reader(rom) = VBlank::Playthroughs::Playthrough.power_on(rom, count_passes: true)

  def test_a_count_read_after_a_state_loads_is_the_count_from_power_on
    rom = counting
    (0..4).each do |before|
      straight = counted_reader(rom)
      straight.step(before + FRAMES_AFTER)
      saved = counted_reader(rom)
      saved.step(before) if before.positive?
      Dir.mktmpdir("vblank-pass-count") do |folder|
        path = File.join(folder, "state")
        saved.save_state(path)
        loaded = counted_reader(rom)
        loaded.load_state(path)
        loaded.put_passes_back(saved.pass_count_to_save)
        loaded.step(FRAMES_AFTER)

        assert_equal straight.passes, loaded.passes, "saved after #{before} frames"
      end
    end
  end
end
