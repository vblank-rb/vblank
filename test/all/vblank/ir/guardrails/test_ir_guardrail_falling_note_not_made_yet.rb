# frozen_string_literal: true

require "test_helper"

# A song with a note that falls by a set number of steps every tick (`fall:`) is refused, by name, on a console
# whose build does not make that yet. A song with no such note is not.
class TestFallingNoteNotMadeYetGuardrail < Minitest::Test
  include VBlank::IR::Build

  Check = VBlank::IR::Guardrails::Checks::FallingNoteNotMadeYet
  NoteFall = VBlank::Audio::NoteFall

  private def game(console, fall:)
    event = [0, 440.0, nil, nil, nil, nil, nil, nil, nil, nil, nil, nil, nil, nil, nil, fall].then { |e| fall ? e : e.first(2) }
    tune = song(:tune, total_frames: 8, events: [event])
    program(tune, play_song(:tune)).tap { |made| made.console = console }
  end

  def test_a_falling_note_is_refused_by_name
    findings = Check.new.detect(game(:gba, fall: NoteFall.new(steps: 4, after: 284, every: 284)))

    assert_equal 1, findings.length
    assert findings.first.error?
    assert_match(/fall:/, findings.first.message)
  end

  def test_a_song_with_no_fall_is_quiet
    assert_empty Check.new.detect(game(:gba, fall: nil))
  end

  def test_the_genesis_build_makes_it
    assert_empty Check.new.detect(game(:genesis, fall: NoteFall.new(steps: 4, after: 284, every: 284)))
  end

  def test_the_dos_build_is_named_as_the_other_refusals_name_it
    message = Check.new.detect(game(:dos, fall: NoteFall.new(steps: 4, after: 284, every: 284))).map(&:message).join

    assert_includes message, "built for DOS."
    assert_includes message, "the DOS build"
    refute_includes message, "DOS's"
  end
end
