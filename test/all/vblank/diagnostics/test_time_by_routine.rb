# frozen_string_literal: true

require "test_helper"

class TestTimeByRoutine < Minitest::Test
  CODE = { "rt_a" => 0, "rt_probe" => 10, "rt_b" => 20 }.freeze

  private def share_of(routines, name) = routines.find { |spent| spent.routine == name }&.share

  def test_time_after_a_probe_label_is_its_routines_own
    report = VBlank::Diagnostics::TimeByRoutine.new(code: CODE, waits: /\Anever\z/, line: 1, probes: ["rt_probe"]).report([{ 4 => 3, 12 => 1 }])

    assert_in_delta 1.0, share_of(report.runtime, "rt_a")
    assert_nil share_of(report.runtime, "rt_probe")
  end

  def test_time_after_a_label_that_is_not_a_probe_is_that_labels
    report = VBlank::Diagnostics::TimeByRoutine.new(code: CODE, waits: /\Anever\z/, line: 1).report([{ 4 => 3, 12 => 1 }])

    assert_in_delta 0.25, share_of(report.runtime, "rt_probe")
  end
end
