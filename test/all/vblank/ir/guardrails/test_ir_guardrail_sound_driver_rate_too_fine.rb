# frozen_string_literal: true

require "test_helper"

# A sound driver's wake rate that is not a whole number of the console's cycles can need a unit so
# small that a frame is more of them than the games built as C, JavaScript and Ruby count. Every
# build of the game stops there with the same plain words, not just those.
class TestSoundDriverRateTooFineGuardrail < Minitest::Test
  include VBlank::IR::Build

  Check = VBlank::IR::Guardrails::Checks::SoundDriverRateTooFine

  private def genesis_game(wakes_a_second)
    program(song(:tune, total_frames: 4, events: [[0, 880]], interrupt_rate: wakes_a_second)).copy.tap { |copy| copy.console = :genesis }
  end

  def test_a_rate_that_is_not_whole_cycles_stops_the_build_and_names_the_nearest_whole_one
    findings = Check.new.detect(genesis_game(Rational(54_577, 1000)))

    assert_equal 1, findings.length
    assert findings.first.error?
    assert_match(/wakes 54\.577 times a second/, findings.first.message)
    advised = findings.first.message[%r{`interrupts_per_second:` (\d+ / \d+)r\.}, 1]
    assert_equal Rational(53_693_175, 983_806), Rational(advised.delete(" "))
  end

  def test_a_whole_number_of_wakes_a_second_is_quiet
    assert_empty Check.new.detect(genesis_game(Rational(55)))
  end

  def test_the_nearest_whole_cycle_rate_is_quiet
    assert_empty Check.new.detect(genesis_game(Rational(53_693_175, 983_806)))
  end

  def test_a_game_on_the_blank_clock_is_quiet
    assert_empty Check.new.detect(program(song(:tune, total_frames: 4, events: [[0, 880]])).copy.tap { |copy| copy.console = :genesis })
  end
end
