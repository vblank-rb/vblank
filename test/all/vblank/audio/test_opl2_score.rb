# frozen_string_literal: true

require "test_helper"

# A log of writes to the AdLib read as notes rather than played through the chip. The log here is small
# enough to read by hand. On channel nought a note is struck at tick 0 (register 0xB0 = 0x32: key on,
# block 4, the pitch's top bits 2, with 0xA0 = 0x58 below them), its carrier's level goes from 0 to 0x10
# at tick 350, its pitch to 0x280 at tick 490, and it is let go at tick 910. Channel one strikes at tick
# 630 (0xB1 = 0x2D: block 3, pitch 0x130) at carrier level 8, and lets go at 1120.
class TestOPL2Score < Minitest::Test
  # Each write is a register, a value, and the ticks to wait after it.
  WRITES = [
    [0x43, 0x00, 0], [0xA0, 0x58, 0], [0xB0, 0x32, 350],
    [0x43, 0x10, 140], [0xA0, 0x80, 140],
    [0x21, 0x01, 0], [0x44, 0x08, 0], [0xA1, 0x30, 0], [0xB1, 0x2D, 280],
    [0xB0, 0x12, 210], [0xB1, 0x0D, 0]
  ].freeze

  def score = VBlank::Audio::OPL2Score.new(WRITES)

  # The chip's data sheet: a pitch number +fnum+ in octave +block+ sounds at fnum * 49716 / 2^(20 - block).
  def hertz(fnum, block) = fnum * 49_716 * (2.0**(block - 20))

  def test_a_note_lasts_from_its_key_going_down_to_its_key_coming_up
    assert_equal [[0, 0, 910], [1, 630, 490]], score.notes.map { |note| [note.channel, note.at, note.length] }
  end

  def test_a_note_sounds_at_the_pitch_its_registers_name
    first, second = score.notes

    assert_in_delta hertz(0x258, 4), first.hz, 0.01
    assert_in_delta hertz(0x130, 3), second.hz, 0.01
  end

  # The carrier's level is how far below full the chip plays it, three quarters of a decibel a step:
  # nought is full, which is fifteen; eight is six decibels down, about half.
  def test_a_note_is_as_loud_as_its_carriers_level_says
    first, second = score.notes

    assert_equal 15, first.volume
    assert_equal 8, second.volume
  end

  # Neither a new level nor a new pitch on a sounding note strikes it again. Both carry it on from
  # where it has got to.
  def test_a_level_or_pitch_changed_while_a_note_sounds_carries_it_on
    level, pitch = score.notes.first.changes

    assert_equal [350, 4], [level.at, level.volume], "six decibels and more down: four of fifteen"
    assert_equal 490, pitch.at
    assert_in_delta hertz(0x280, 4), pitch.hz, 0.01
  end

  def test_each_channels_operators_are_one_instrument
    assert_equal 2, score.instruments.length
    assert_equal [0, 1], score.notes.map(&:instrument)
  end

  def test_the_notes_are_a_song_with_a_part_for_each_channel
    converted = score
    names = %i[first second]
    song = converted.score(names)

    assert_equal [0, 630], song.parts.map { |part| part.notes.first.at }
    assert_equal names, song.parts.map(&:plays)
  end
end
