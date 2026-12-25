# frozen_string_literal: true

require "test_helper"
require "stringio"

# Sound cut off at the most a mixer puts out: what counts as standing there, and what does not.
class TestClipping < Minitest::Test
  Clipping = VBlank::Diagnostics::Clipping

  private def limits = Clipping::Limits.new(high: 100, low: -100)

  # The reading of +frames+, each a list of speakers' samples.
  private def reading_of(*frames, under: limits)
    counter = Clipping::Counter.new
    frames.each.with_index(1) do |speakers, number|
      counter.add(number, speakers.map { |samples| Clipping::Speaker.new(samples: samples, limits: under) })
    end
    counter.reading
  end

  def test_three_samples_standing_at_the_limit_are_cut_off
    reading = reading_of([[0, 90, 100, 100, 100, 90]])

    assert_equal 3, reading.samples
    assert_equal [1], reading.frames
  end

  def test_the_low_limit_counts_too_and_so_does_each_sample_after_the_third
    assert_equal 5, reading_of([[-100, -100, -100, -100, -100, 0]]).samples
  end

  def test_two_samples_at_the_limit_only_touch_it
    reading = reading_of([[0, 100, 100, 0, -100, -100, 0]])

    refute_predicate reading, :any?
    assert_empty reading.frames
  end

  def test_a_wave_standing_at_its_own_level_is_not_cut_off
    refute_predicate reading_of([([99] * 40) + ([-99] * 40)]), :any?
  end

  # A resampler rings past a step, so past the limit counts as at it, but only where the samples
  # stand at one level.
  def test_samples_past_the_limit_count_only_where_they_stand_at_one_level
    assert_equal 3, reading_of([[101, 101, 101]]).samples
    refute_predicate reading_of([[101, 103, 102, 101]]), :any?
  end

  def test_a_run_goes_on_from_one_frame_into_the_next
    reading = reading_of([[0, 100, 100]], [[100, 0, 0]])

    assert_equal 3, reading.samples
    assert_equal [2], reading.frames
  end

  def test_each_speaker_is_a_wave_of_its_own
    assert_equal 6, reading_of([[100, 100, 100], [-100, -100, -100]]).samples
    refute_predicate reading_of([[100, 0, 100], [100, 100, 0]]), :any?
  end

  def test_where_one_sample_at_the_limit_is_cut_off_each_is_counted
    every = Clipping::Limits.new(high: 100, low: -100, stand: 1)

    assert_equal 3, reading_of([[100, 0, -100, -100, 99]], under: every).samples
  end

  # A reader that watches the mixer itself hands over how many it held.
  def test_samples_a_reader_counted_are_added_on_their_frames
    counter = Clipping::Counter.new
    [2, 0, 5].each.with_index(1) { |samples, frame| counter.add_cut(frame, samples) }

    assert_equal Clipping::Reading.new(samples: 7, frames: [1, 3], heard: 3), counter.reading
  end

  def test_a_chip_turned_all_the_way_down_cuts_nothing_off
    refute_predicate reading_of([[0] * 20], under: Clipping::NO_LIMITS), :any?
  end

  def test_the_report_says_how_much_and_when_and_says_nothing_of_a_clean_run
    out = StringIO.new
    Clipping.render(reading_of([[0]], [[100, 100, 100]]), out: out)

    assert_match(/cut off/i, out.string)
    assert_match(/frame 2\b/, out.string)

    clean = StringIO.new
    Clipping.render(reading_of([[0, 1, 2]]), out: clean)

    assert_empty clean.string
  end
end
