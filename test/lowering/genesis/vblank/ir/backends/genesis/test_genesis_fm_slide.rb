# frozen_string_literal: true

require "test_helper"
require "fm_part_tests"

# A song part that plays an FM instrument and slides its notes (`slide_up:` and `slide_down:` on a note). The
# interpreter's answer is the same count of pitch steps a square part slides by (Audio::PitchSlide#counts_until_still),
# and the cartridge writes each frame's step to the FM voice's frequency registers, as the PSG's tone register is written
# for a square. The checked run leaves a sliding voice's pitch out of what it compares, so the registers are read here.
class TestGenesisFMSlide < Minitest::Test
  include FMPartTests

  Genesis = VBlank::IR::Backends::Genesis
  ChipWrites = Genesis::ChipWrites
  PitchSlide = VBlank::Audio::PitchSlide

  private def checked(frames:, &parts) = Genesis::CheckedRun.new.run(song_game(&parts).tap { |game| game.console = :genesis }, frames: frames)

  # The pitch the FM voice +voice+ is set to after each pass, as [block, number], not counting the passes before it sounds.
  private def pitches(run, voice)
    high = ChipWrites.fm_register(ChipWrites::FREQUENCY_HIGH, voice)
    low = ChipWrites.fm_register(ChipWrites::FREQUENCY_LOW, voice)
    heard = run.chip_reads.map do |_, (_, fm)|
      [fm.getbyte(high) >> 3, ((fm.getbyte(high) & 7) << 8) | fm.getbyte(low)]
    end
    heard.drop_while { |pitch| pitch == [0, 0] }
  end

  private def hertz_of(pitch) = pitch.last * ChipWrites::FM_RATE / (1 << (21 - pitch.first))

  def test_a_note_that_slides_down_lowers_the_voices_pitch_frame_by_frame
    bell = bell_instrument
    run = checked(frames: 40) { voice(:lead, plays: bell) { |v| v.note :A4, :whole, slide_down: :slow } }
    heard = pitches(run, 0).map { |pitch| hertz_of(pitch) }

    assert_in_delta 440, heard.first, 6
    assert_operator heard.last, :<, heard.first * 0.8, "a slide down falls"
    assert_equal heard.sort.reverse, heard, "and never rises"
  end

  def test_a_note_that_slides_up_climbs
    bell = bell_instrument
    run = checked(frames: 12) { voice(:lead, plays: bell) { |v| v.note :A3, :whole, slide_up: :slow } }
    heard = pitches(run, 0).map { |pitch| hertz_of(pitch) }

    assert_operator heard.last, :>, heard.first * 1.2
  end

  def test_each_step_is_a_pitch_the_squares_slide_counts_reach
    bell = bell_instrument
    run = checked(frames: 30) { voice(:lead, plays: bell) { |v| v.note :A4, :whole, slide_down: :slow } }
    count = ChipWrites.slide_count(440.0)
    counts = PitchSlide.downward(every: PitchSlide::SLOWEST, shift: PitchSlide::SHIFT).counts_until_still(count)
    wanted = [ChipWrites.fm_pitch(440.0), *[count, *counts.compact].map { |step| ChipWrites.fm_pitch(ChipWrites.slide_frequency(step)) }]

    assert_empty pitches(run, 0).uniq - wanted
  end

  def test_two_fm_parts_slide_at_once_each_on_its_own_voice
    bell = bell_instrument
    organ = organ_instrument
    run = checked(frames: 30) do
      voice(:one, plays: bell) { |v| v.note :A4, :whole, slide_down: :slow }
      voice(:two, plays: organ) { |v| v.note :A3, :whole, slide_up: :slow }
    end
    first = pitches(run, 0).map { |pitch| hertz_of(pitch) }
    second = pitches(run, 1).map { |pitch| hertz_of(pitch) }

    assert_operator first.last, :<, first.first
    assert_operator second.last, :>, second.first
  end

  def test_a_square_part_still_slides_beside_an_fm_part_that_slides
    bell = bell_instrument
    run = checked(frames: 30) do
      voice(:square) { |v| v.note :A4, :whole, slide_down: :slow }
      voice(:fm, plays: bell) { |v| v.note :A4, :whole, slide_down: :slow }
    end
    tones = run.chip_reads.map { |_, (psg, _)| psg.fetch(ChipWrites.psg_tone_register(0)) }

    assert_operator tones.last, :>, tones.first, "the PSG's tone is a length, which grows as the pitch falls"
    assert_operator hertz_of(pitches(run, 0).last), :<, hertz_of(pitches(run, 0).first)
  end
end
