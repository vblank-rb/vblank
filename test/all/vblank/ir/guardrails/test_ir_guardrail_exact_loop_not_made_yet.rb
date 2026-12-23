# frozen_string_literal: true

require "test_helper"

# A song that keeps the fraction of a frame its loop has (`exact_loop: true`) is refused, by name, on a
# console whose build does not make that yet. A loop of whole frames plays the same either way, so it is
# not refused.
class TestExactLoopNotMadeYetGuardrail < Minitest::Test
  include VBlank::IR::Build

  Check = VBlank::IR::Guardrails::Checks::ExactLoopNotMadeYet

  private def game(console, loop_length:)
    tune = song(:tune, total_frames: 8, events: [[0, 440]], loop_start: 0r, loop_length: loop_length)
    program(tune, play_song(:tune)).tap { |made| made.console = console }
  end

  def test_a_loop_with_a_fraction_is_refused_by_name
    findings = Check.new.detect(game(:gba, loop_length: Rational(15, 2)))

    assert_equal 1, findings.length
    assert findings.first.error?
    assert_match(/exact_loop/, findings.first.message)
  end

  def test_a_loop_of_whole_frames_is_quiet
    assert_empty Check.new.detect(game(:gba, loop_length: 8r))
  end

  def test_the_genesis_build_makes_it
    assert_empty Check.new.detect(game(:genesis, loop_length: Rational(15, 2)))
  end

  def test_the_dos_build_is_named_as_the_other_refusals_name_it
    message = Check.new.detect(game(:dos, loop_length: Rational(15, 2))).map(&:message).join

    assert_includes message, "built for DOS."
    assert_includes message, "the DOS build"
    refute_includes message, "DOS's"
  end
end
