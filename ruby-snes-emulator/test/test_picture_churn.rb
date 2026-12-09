# frozen_string_literal: true

require_relative "test_helper"
require "objspace"

# What a Core allocates while it plays frames and is asked for the picture. bsnes draws a picture of
# 512 x 448 pixels at four bytes each, nearly a megabyte, on every frame; a Core that makes a String
# of that size for each frame makes megabytes of garbage a second for a run to collect, which a test
# process with several workers holds as memory. So the check counts the big Strings a run of frames
# makes, which no machine's load changes.
class TestPictureChurn < Minitest::Test
  # Native mode, colour 0 pure red, then round for ever copying the work RAM byte at $0200 to the
  # screen's brightness register ($2100), so a test changes the picture by writing that byte.
  BRIGHTNESS_FROM_RAM = [
    0x78,             # SEI
    0x18,             # CLC
    0xFB,             # XCE          native mode
    0xA9, 0x80,       # LDA #$80
    0x8D, 0x00, 0x21, # STA $2100    INIDISP: screen off
    0x9C, 0x21, 0x21, # STZ $2121    CGADD: colour 0
    0xA9, 0x1F,       # LDA #$1F
    0x8D, 0x22, 0x21, # STA $2122    CGDATA low: red 31
    0x9C, 0x22, 0x21, # STZ $2122    CGDATA high
    0xAD, 0x00, 0x02, # LDA $0200
    0x8D, 0x00, 0x21, # STA $2100    INIDISP: the brightness the test wrote
    0x80, 0xF8        # BRA -8       back to the LDA
  ].freeze

  BIG_STRING_BYTES = 500_000
  FRAMES = 30

  def setup
    @dir = Dir.mktmpdir
    @core = RubySNESEmulator::Core.new(HandMadeCartridge.write(@dir, BRIGHTNESS_FROM_RAM))
    @core.wram_write32(0x0200, 0x0F)
    3.times { @core.run_frame }
  end

  def teardown
    @core&.destroy
    FileUtils.rm_rf(@dir)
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
        @core.wram_write32(0x0200, frame.even? ? 0x0F : 0x07)
        @core.run_frame
        @core.run_frame
        @core.colors
      end
    end
    assert_operator made, :<=, 1, "each changed picture was copied into a String of its own"
  end

  def test_a_changed_picture_is_read_as_what_changed
    bright = @core.colors.uniq
    @core.wram_write32(0x0200, 0x07)
    2.times { @core.run_frame }
    dim = @core.colors.uniq
    @core.wram_write32(0x0200, 0x0F)
    2.times { @core.run_frame }

    assert_equal [0x001F], bright
    assert_equal 1, dim.size
    refute_equal bright, dim, "the dimmer screen reads as the same colour"
    assert_equal bright, @core.colors.uniq, "the picture came back and still reads as the old one"
  end
end
