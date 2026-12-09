# frozen_string_literal: true

require_relative "test_helper"
require "objspace"

# What a Core allocates while it plays frames and is asked for the picture. The video chip draws a
# picture of 320 x 224 pixels at two bytes each, 143 KB, on every frame; a Core that makes a String
# of that size for each frame makes megabytes of garbage a second for a run to collect, which a test
# process with several workers holds as memory. So the check counts the big Strings a run of frames
# makes, which no machine's load changes.
class TestPictureChurn < Minitest::Test
  include HandMadeCartridge
  extend HandMadeCartridge

  RAM_WORD = 0xFF0100
  FIRST_COLOR = 0x0C84
  SECOND_COLOR = 0x0EEE

  # Mode 5 with the screen on and 320 pixels across, colour 0 and colour 1 of the first list of colours
  # set, then round for ever copying the word at $FF0100 to the video chip's control port. The word
  # is register 7 (the backdrop is the colour numbered by its low bits), so a test changes the whole
  # picture by writing that word.
  CODE = [
    *move_word(0x8004, VDP_CONTROL),
    *move_word(0x8144, VDP_CONTROL),
    *move_word(0x8C81, VDP_CONTROL),
    *move_word(0x8F02, VDP_CONTROL),
    *move_long(0xC0000000, VDP_CONTROL),
    *move_word(FIRST_COLOR, VDP_DATA),
    *move_word(SECOND_COLOR, VDP_DATA),
    *move_word(0x8700, RAM_WORD),
    0x33, 0xF9, *long(RAM_WORD), *long(VDP_CONTROL), # MOVE.W (RAM_WORD).L,(VDP_CONTROL).L
    0x60, 0xF4                                       # BRA.S back to that move
  ].freeze

  BIG_STRING_BYTES = 100_000
  FRAMES = 30

  def setup
    @dir = Dir.mktmpdir
    @core = RubyGenesisEmulator::Core.new(HandMadeCartridge.write(@dir, CODE))
    backdrop(0)
    3.times { @core.run_frame }
  end

  def teardown
    @core&.destroy
    FileUtils.rm_rf(@dir)
  end

  private def backdrop(colour)
    @core.wram_write8(0x0100, 0x87)
    @core.wram_write8(0x0101, colour)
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

  def test_frames_of_one_picture_make_no_picture_sized_string
    @core.colors
    made = big_strings_made do
      FRAMES.times do
        @core.run_frame
        @core.colors
      end
    end
    assert_equal 0, made, "a picture that did not change was copied again"
  end

  def test_frames_of_a_changing_picture_reuse_one_picture_string
    made = big_strings_made do
      FRAMES.times do |frame|
        backdrop(frame.even? ? 1 : 0)
        2.times { @core.run_frame }
        @core.colors
      end
    end
    assert_operator made, :<=, 1, "each changed picture was copied into a String of its own"
  end

  def test_a_changed_picture_is_read_as_what_changed
    first = @core.colors.uniq
    backdrop(1)
    2.times { @core.run_frame }
    second = @core.colors.uniq
    backdrop(0)
    2.times { @core.run_frame }

    assert_equal [0b110_100_010], first
    assert_equal [0b111_111_111], second
    assert_equal first, @core.colors.uniq, "the picture came back and still reads as the old one"
  end

  def test_the_picture_a_caller_keeps_is_not_written_over_by_the_next_frame
    kept = @core.video_buffer
    before = kept.dup
    backdrop(1)
    2.times { @core.run_frame }

    assert_equal before, kept
    refute_equal before, @core.video_buffer
  end

  # The same picture read through a table of its own (a colour of the console's raw pixel to what the
  # reader wants): one list for a changed picture, and the same list again for one that did not change.
  WIDENED = Array.new(0x10000) { |pixel| RubyGenesisEmulator::Core::PIXEL_COLORS.fetch(pixel) * 3 }.freeze
  BIG_LIST_BYTES = 200_000

  private def big_lists_made
    GC.start
    GC.disable
    ObjectSpace.trace_object_allocations_start
    yield
    ObjectSpace.trace_object_allocations_stop
    made = 0
    ObjectSpace.each_object(Array) { |list| made += 1 if ObjectSpace.allocation_sourcefile(list) && ObjectSpace.memsize_of(list) >= BIG_LIST_BYTES }
    ObjectSpace.trace_object_allocations_clear
    made
  ensure
    GC.enable
  end

  def test_a_changed_picture_read_through_a_table_makes_one_list
    @core.colors_as(WIDENED)
    made = big_lists_made do
      FRAMES.times do |frame|
        backdrop(frame.even? ? 1 : 0)
        2.times { @core.run_frame }
        @core.colors_as(WIDENED)
      end
    end
    assert_operator made, :<=, FRAMES, "a changed picture was read into more than the one list"
  end

  def test_a_picture_that_did_not_change_read_through_a_table_is_the_same_list
    first = @core.colors_as(WIDENED)
    FRAMES.times { @core.run_frame }
    assert_same first, @core.colors_as(WIDENED)
  end

  def test_the_table_reads_each_pixel_as_the_9_bit_colour_the_table_maps
    assert_equal @core.colors.map { |colour| colour * 3 }, @core.colors_as(WIDENED)
    backdrop(1)
    2.times { @core.run_frame }
    assert_equal @core.colors.map { |colour| colour * 3 }, @core.colors_as(WIDENED)
  end
end
