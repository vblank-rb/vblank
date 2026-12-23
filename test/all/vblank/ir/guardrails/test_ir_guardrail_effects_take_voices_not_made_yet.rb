# frozen_string_literal: true

require "test_helper"

# A sound driver whose sound effects take a voice from the song for good (`sound_driver
# effects_take_voices_from_song: true`) is refused, by name, on a console whose build does not make that
# yet. A game that does not name it is not refused.
class TestEffectsTakeVoicesNotMadeYetGuardrail < Minitest::Test
  include VBlank::IR::Build

  Check = VBlank::IR::Guardrails::Checks::EffectsTakeVoicesNotMadeYet

  private def game(console, takes:)
    tune = song(:tune, total_frames: 8, events: [[0, 440]], effects_take_voices: takes)
    program(tune, play_song(:tune)).tap { |made| made.console = console }
  end

  def test_a_driver_that_takes_voices_is_refused_by_name
    findings = Check.new.detect(game(:gba, takes: true))

    assert_equal 1, findings.length
    assert findings.first.error?
    assert_match(/effects_take_voices_from_song/, findings.first.message)
  end

  def test_a_game_that_does_not_name_it_is_quiet
    assert_empty Check.new.detect(game(:gba, takes: false))
  end

  def test_the_genesis_build_makes_it
    assert_empty Check.new.detect(game(:genesis, takes: true))
  end

  def test_the_dos_build_is_named_as_the_other_refusals_name_it
    message = Check.new.detect(game(:dos, takes: true)).map(&:message).join

    assert_includes message, "built for DOS."
    assert_includes message, "the DOS build"
    refute_includes message, "DOS's"
  end
end
