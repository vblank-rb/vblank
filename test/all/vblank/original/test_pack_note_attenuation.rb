# frozen_string_literal: true

require "test_helper"

# A voiced pack note that names the chip's own attenuation (Original::PackNote's byte 11 and the names bit 4096), as a
# Score::Note's `attenuation:`. A record that names none reads as it always did.
class TestPackNoteAttenuation < Minitest::Test
  PackNote = VBlank::Original::PackNote

  private def read(settings)
    bytes = PackNote.bytes_of([[0, 4, 60, 255, 15, nil, nil, nil, settings]], count: 2, voiced: true)
    PackNote.list_in(bytes, voiced: true).first
  end

  def test_a_record_that_names_an_attenuation_reads_it_as_a_score_note_gives_it
    note = read(attenuation: 8)

    assert_equal 8, note.attenuation
    assert_equal 8, note.score_settings[:attenuation]
  end

  def test_an_attenuation_of_nought_is_the_loudest_and_is_named
    assert_equal 0, read(attenuation: 0).attenuation
  end

  def test_a_record_that_names_none_has_none
    assert_nil read({}).attenuation
    refute read({}).score_settings.key?(:attenuation)
  end

  def test_the_records_stay_thirty_two_bytes
    assert_equal 32, PackNote.bytes_of([[0, 4, 60, 255, 15, nil, nil, nil, { attenuation: 8 }]], count: 1, voiced: true).bytesize
  end

  def test_an_attenuation_past_the_chips_is_out_of_range
    assert_includes read(attenuation: 16).settings_out_of_range, :attenuation
    assert_empty read(attenuation: 15).settings_out_of_range
  end

  def test_a_record_names_a_fall_and_an_attenuation_together
    note = read(attenuation: 5, fall: { steps: 2, every: 3, after: 4 })

    assert_equal [5, { steps: 2, every: 3, after: 4 }], [note.attenuation, note.fall]
  end
end
