# frozen_string_literal: true

require "test_helper"
require "open3"

# What a checked run on the Genesis allocates for each pass it plays. The screen is 320 x 224 pixels, and
# a run that makes a String of the emulator's picture (143 KB) and lists of its colours (570 KB each) on
# every pass makes megabytes of garbage a second for a run to collect, which a test process with
# several workers holds as memory. A picture that did not change is read as the list it was.
#
# Allocation tracing follows one Ractor, so the count is made in a Ruby of its own. The run's own
# build makes big objects too, so the cost of a pass is the difference between a long run and a short
# one.
class TestGenesisPictureChurn < Minitest::Test
  RUBY = RbConfig.ruby
  LIB = VBlank.root.join("lib").to_s

  SHORT = 10
  LONG = 40

  # Big Strings and Arrays made by a checked run of a still game (+moving+ false) or of one whose box
  # moves a pixel a frame, over +frames+ frames, one number printed.
  COUNT_BIG_OBJECTS = <<~SCRIPT
    require "vblank"
    require "objspace"
    VBlank::Diagnostics::Emulator.load!
    frames, moving = ARGV.map(&:to_i)
    b = VBlank::Builder.new(options: VBlank::Cartridge::Options.new(console: :genesis))
    b.instance_eval do
      screen :bitmap
      # `var`: a script given with -e is not a file the compiler reads, so a plain number here
      # is Ruby's own, worked out once.
      count = var(:count, 0)
      game_loop do
        clear_screen :blue
        fill_rect(moving == 1 ? count % 100 : 30, 40, 20, 20, :red)
        count += 1
      end
    end
    b.finalize_program
    program = b.program
    GC.start
    GC.disable
    ObjectSpace.trace_object_allocations_start
    VBlank::IR::Backends::Genesis::CheckedRun.new.run(program, frames: frames)
    ObjectSpace.trace_object_allocations_stop
    big = 0
    ObjectSpace.each_object do |object|
      next unless object.is_a?(String) || object.is_a?(Array)

      big += 1 if ObjectSpace.allocation_sourcefile(object) && ObjectSpace.memsize_of(object) >= 100_000
    end
    puts big
  SCRIPT

  private def big_objects_made(frames, moving)
    output, status = Open3.capture2e(RUBY, "-I", LIB, "-e", COUNT_BIG_OBJECTS, frames.to_s, moving ? "1" : "0")
    assert_predicate status, :success?, output
    output.lines.last.to_i
  end

  def test_passes_of_a_still_picture_make_no_picture_sized_object
    per_pass = (big_objects_made(LONG, false) - big_objects_made(SHORT, false)).fdiv(LONG - SHORT)
    assert_operator per_pass, :<, 0.1, "a picture that did not change was read into new objects again"
  end

  def test_passes_of_a_moving_picture_make_one_list_each
    per_pass = (big_objects_made(LONG, true) - big_objects_made(SHORT, true)).fdiv(LONG - SHORT)
    assert_operator per_pass, :<=, 1.1, "a changed picture was read into more than the one list"
  end
end
