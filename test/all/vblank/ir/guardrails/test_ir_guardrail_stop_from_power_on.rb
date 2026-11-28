# frozen_string_literal: true

require "test_helper"

# An error a game on the plain Ruby compiler raises as it plays (Checks::StopFromPowerOn): on
# every path from power-on it stops the build, and anywhere else it is a warning.
class TestIRGuardrailStopFromPowerOn < Minitest::Test
  def test_an_error_on_every_path_from_power_on_stops_the_build
    err = StringIO.new
    assert_raises(VBlank::BuildError) do
      VBlank.build("STOPS", console: :gba, plain_ruby: :compiled, out: StringIO.new, err: err) do
        n = 0
        game_loop do
          n += 1
          raise "never ready"
        end
      end
    end
    assert_match(/test_ir_guardrail_stop_from_power_on\.rb:\d+: never ready \(RuntimeError\)/, err.string)
    assert_match(/every time it plays/, err.string)
  end

  def test_an_error_on_some_paths_is_a_warning
    err = StringIO.new
    VBlank.build("STOPS", console: :gba, plain_ruby: :compiled, out: StringIO.new, err: err) do
      n = 0
      game_loop do
        n += 1
        raise "too far" if n > 100
      end
    end
    assert_match(/can stop as it plays/, err.string)
    assert_match(/too far \(RuntimeError\)/, err.string)
  end
end
