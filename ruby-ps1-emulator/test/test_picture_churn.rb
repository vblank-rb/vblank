# frozen_string_literal: true

require "test_helper"
require "objspace"

# What a Core allocates when it is asked for the picture. A picture of 320 × 240 pixels is a list of
# 76800 numbers, 600 KB, and a checked run asks for one on every pass; a Core that builds a String,
# a list of rows and a flattened list each time makes several times that in garbage on each pass,
# which a test process with several workers holds as memory. So the check adds up the bytes of what
# is made, which no machine's load changes.
class TestPictureChurn < Minitest::Test
  include HandMadeProgram

  RED = 0x001F
  WIDTH = 320
  HEIGHT = 240
  LIST_BYTES = WIDTH * HEIGHT * 8 # a list of that many numbers, 8 bytes each
  ASKS = 10

  # Shows a 320 × 240 picture and fills it red, then loops.
  private def red_screen
    words = ports +
            gp1(0x0000_0000) +
            gp1(0x0800_0001) +
            gp1(0x0600_0000 | 0x260 | (0xC60 << 12)) +
            gp1(0x0700_0000 | 0x10 | (0x100 << 10)) +
            gp1(0x0500_0000) +
            gp1(0x0300_0000) +
            gp0(0x0200_00F8) + gp0(0) + gp0((HEIGHT << 16) | WIDTH)
    words + forever(LOAD_AT + (words.size * 4))
  end

  def setup
    @dir = Dir.mktmpdir
    @core = RubyPS1Emulator::Core.new(write(@dir, red_screen))
    120.times { @core.run_frame }
    @core.colors
  end

  def teardown
    @core&.destroy
    FileUtils.rm_rf(@dir)
  end

  # The bytes of every Array and String the block made, while the collector was off.
  private def bytes_made
    GC.start
    GC.disable
    ObjectSpace.trace_object_allocations_start
    yield
    ObjectSpace.trace_object_allocations_stop
    made = 0
    ObjectSpace.each_object do |object|
      made += ObjectSpace.memsize_of(object) if (object.is_a?(Array) || object.is_a?(String)) && ObjectSpace.allocation_sourcefile(object)
    end
    ObjectSpace.trace_object_allocations_clear
    made
  ensure
    GC.enable
  end

  def test_a_picture_that_did_not_change_makes_almost_nothing
    made = bytes_made { ASKS.times { @core.colors } }
    assert_operator made / ASKS, :<, LIST_BYTES / 10, "the same picture was read into new lists again"
  end

  def test_a_changed_picture_makes_one_list
    made = bytes_made do
      ASKS.times do |ask|
        @core.colors_at(0, 0, WIDTH - (ask % 2), HEIGHT)
      end
    end
    assert_operator made / ASKS, :<, LIST_BYTES * 1.2, "a changed picture was made into more than the one list"
  end

  def test_the_colours_are_the_same_whether_or_not_the_picture_was_asked_for_before
    first = @core.colors
    assert_equal [RED], first.uniq
    assert_equal first, @core.colors_at(0, 0, WIDTH, HEIGHT)
    assert_equal [RED] * 6, @core.colors_at(318, 0, 2, 3)
    assert_equal first, @core.colors, "the picture came back and no longer reads the same"
  end
end
