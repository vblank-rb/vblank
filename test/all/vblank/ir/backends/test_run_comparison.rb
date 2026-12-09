# frozen_string_literal: true

require "test_helper"
require "open3"

# The interpreter's picture as a checked run reads it (RunComparison.pixels_over), which every console's
# checked run asks for after every pass.
class TestRunComparison < Minitest::Test
  Framebuffer = VBlank::IR::Backends::Reference::Framebuffer
  Comparison = VBlank::IR::Backends::RunComparison

  RUBY = RbConfig.ruby
  LIB = VBlank.root.join("lib").to_s

  # Counts the Arrays of 100,000 bytes or more that one call of pixels_over makes, in a Ruby of its own:
  # allocation tracing follows one Ractor, and a test plays in one made for it. A picture is tens of
  # thousands of numbers, so a list that size made for each pass is what a checked run would otherwise
  # collect on every one.
  COUNT_BIG_ARRAYS = <<~RUBY
    require "vblank"
    require "objspace"
    screen = VBlank::IR::Backends::Reference::Framebuffer.new(width: 240, height: 160, fill: 0x1234)
    comparison = VBlank::IR::Backends::RunComparison
    comparison.pixels_over(screen, 240, 160)
    GC.start
    GC.disable
    ObjectSpace.trace_object_allocations_start
    comparison.pixels_over(screen, 240, 160)
    ObjectSpace.trace_object_allocations_stop
    made = 0
    ObjectSpace.each_object(Array) do |array|
      made += 1 if ObjectSpace.allocation_sourcefile(array) && ObjectSpace.memsize_of(array) >= 100_000
    end
    puts made
  RUBY

  def test_a_picture_with_every_pixel_painted_is_handed_over_without_a_copy_of_it
    output, status = Open3.capture2e(RUBY, "-I", LIB, "-e", COUNT_BIG_ARRAYS)

    assert_predicate status, :success?, output
    assert_equal "0", output.lines.last.strip, "a second picture-sized list was made to look for pixels nobody painted"
  end

  def test_a_picture_with_every_pixel_painted_is_handed_over_as_it_is
    screen = Framebuffer.new(width: 240, height: 160, fill: 0x1234)

    assert_equal Array.new(240 * 160, 0x1234), Comparison.pixels_over(screen, 240, 160)
  end

  def test_a_pixel_nobody_painted_reads_as_colour_zero
    screen = Framebuffer.new(width: 4, height: 3, fill: nil)
    screen.set_pixel(1, 1, 0x7FFF)

    expected = Array.new(12, 0)
    expected[(1 * 4) + 1] = 0x7FFF
    assert_equal expected, Comparison.pixels_over(screen, 4, 3)
  end

  def test_a_screen_of_another_size_is_read_pixel_by_pixel_over_the_asked_size
    screen = Framebuffer.new(width: 4, height: 3, fill: 0x0042)

    assert_equal [0x0042, 0x0042, 0x0042, 0x0042, 0x0042, 0x0042], Comparison.pixels_over(screen, 3, 2)
  end
end
