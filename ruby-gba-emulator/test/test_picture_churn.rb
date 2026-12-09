# frozen_string_literal: true

require "test_helper"
require "objspace"

# What a Probe allocates while it steps a frame at a time. The picture is 240 x 160 pixels at four
# bytes each, 150 KB, and a reader that plays a game a frame at a time asks for it after every step;
# a Probe that makes a String of that size for each step makes megabytes of garbage a second for a
# run to collect, which a test process with several workers holds as memory. So the check counts the
# big Strings a run of steps makes, which no machine's load changes.
class TestPictureChurn < Minitest::Test
  include RubyGBAEmulatorTestSupport

  BIG_STRING_BYTES = 100_000
  STEPS = 30

  # A box that moves a pixel a frame on blue, so the picture changes on every frame.
  def moving_box
    build_rom("CHURN", code: "TCHN") do
      screen :bitmap
      count = var(:count, 0)
      game_loop do
        clear_screen :blue
        fill_rect count % 200, 40, 20, 20, :red
        count.store! count + 1
      end
    end
  end

  # How many Strings of at least BIG_STRING_BYTES were made while the block ran.
  private def big_strings_made
    GC.start
    GC.disable
    ObjectSpace.trace_object_allocations_start
    yield
    ObjectSpace.trace_object_allocations_stop
    made = 0
    ObjectSpace.each_object(String) { |string| made += 1 if ObjectSpace.allocation_sourcefile(string) && string.bytesize >= BIG_STRING_BYTES }
    ObjectSpace.trace_object_allocations_clear
    made
  ensure
    GC.enable
  end

  def test_stepping_a_frame_at_a_time_makes_no_picture_sized_string
    with_probe(moving_box) do |probe|
      2.times { probe.step(1) } # each of the two Strings is made by its first step
      made = big_strings_made { STEPS.times { probe.step(1) } }
      assert_equal 0, made, "each step copied the picture into a String of its own"
    end
  end

  def test_a_picture_kept_is_not_written_over_by_the_next_step
    with_probe(moving_box) do |probe|
      kept = probe.step(5).frame_buffer
      before = kept.dup
      probe.step(1)

      assert_equal before, kept
      refute_equal before, probe.frame_buffer, "the box did not move"
    end
  end

  # The box moves a pixel a frame, so two frames in a row differ by the pixels its edge crossed, and
  # a frame that is a copy of the last one differs by none.
  def test_the_frame_before_still_tells_how_many_pixels_changed
    with_probe(moving_box) do |probe|
      probe.step(5)
      probe.step(1)
      moved = probe.changed_pixels
      assert_operator moved, :>, 0, "the box moved and no pixel changed"
      assert_operator moved, :<, 2000, "more than the box's two edges changed"
    end
  end
end
