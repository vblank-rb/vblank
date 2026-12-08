# frozen_string_literal: true

require "test_helper"

# A voiced pack note that falls (Original::PackNote's bytes 27 to 31), as a Score::Note's `fall:`. A record that
# names no fall reads as it always did.
class TestPackNoteFall < Minitest::Test
  PackNote = VBlank::Original::PackNote

  private def read(settings)
    bytes = PackNote.bytes_of([[0, 4, 60, 255, 15, nil, nil, nil, settings]], count: 2, voiced: true)
    PackNote.list_in(bytes, voiced: true).first
  end

  def test_a_record_that_names_a_fall_reads_it_as_a_score_note_gives_it
    note = read(fall: { steps: 4, every: 16, after: 16 })

    assert_equal({ steps: 4, every: 16, after: 16 }, note.score_settings[:fall])
  end

  def test_a_record_that_names_none_has_none
    assert_nil read({}).fall
    refute read({}).score_settings.key?(:fall)
  end

  def test_the_records_stay_thirty_two_bytes
    assert_equal 32, PackNote.bytes_of([[0, 4, 60, 255, 15, nil, nil, nil, { fall: { steps: 4, every: 16, after: 16 } }]],
                                       count: 1, voiced: true).bytesize
  end

  def test_a_fall_of_no_steps_is_out_of_range
    assert_includes read(fall: { steps: 0, every: 16, after: 16 }).settings_out_of_range, :fall
    assert_includes read(fall: { steps: 16, every: 16, after: 16 }).settings_out_of_range, :fall
    assert_includes read(fall: { steps: 4, every: 0, after: 16 }).settings_out_of_range, :fall
    assert_empty read(fall: { steps: 4, every: 16, after: 0 }).settings_out_of_range
  end
end
