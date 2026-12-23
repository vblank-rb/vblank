# frozen_string_literal: true

require "test_helper"

# A song whose parts each loop on their own (`length:` on a Score's part) is refused, by name, on a console
# whose build does not make that yet. A song with no such part is quiet everywhere.
class TestPartLoopNotMadeYetGuardrail < Minitest::Test
  include VBlank::IR::Build

  Check = VBlank::IR::Guardrails::Checks::PartLoopNotMadeYet

  private def game(console, loops:)
    own_loop = VBlank::Audio::Music::PartLoop.new(end_frame: 8, from_frame: 0) if loops
    voice = VBlank::Audio::Music::Part.new(events: [[0, 440]], own_loop: own_loop)
    tune = song(:tune, total_frames: 8, voices: [voice])
    program(tune, play_song(:tune)).tap { |made| made.console = console }
  end

  def test_a_part_that_loops_on_its_own_is_refused_by_name
    findings = Check.new.detect(game(:gba, loops: true))

    assert_equal 1, findings.length
    assert findings.first.error?
    assert_match(/length:/, findings.first.message)
  end

  def test_a_song_with_no_part_loop_is_quiet
    assert_empty Check.new.detect(game(:gba, loops: false))
  end

  def test_the_genesis_build_makes_it
    assert_empty Check.new.detect(game(:genesis, loops: true))
  end

  def test_the_dos_build_is_named_as_the_other_refusals_name_it
    message = Check.new.detect(game(:dos, loops: true)).map(&:message).join

    assert_includes message, "built for DOS."
    assert_includes message, "the DOS build"
    refute_includes message, "DOS's"
  end
end
