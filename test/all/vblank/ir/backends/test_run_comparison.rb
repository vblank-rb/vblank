# frozen_string_literal: true

require "test_helper"
require "open3"

# The interpreter's picture as a checked run reads it (RunComparison.pixels_over), which every console's
# checked run asks for after every pass.
class TestRunComparison < Minitest::Test
  Framebuffer = VBlank::IR::Backends::Reference::Framebuffer
  Comparison = VBlank::IR::Backends::RunComparison

  # The framework keeps numbers of its own beside the game's, and a difference is read from the
  # front: what the game named comes first.
  def test_the_games_own_names_come_before_the_frameworks
    zeros = { vars: { __obj1_x: 1, score: 1 }, lists: {}, pools: {} }
    twos = { vars: { __obj1_x: 2, score: 2 }, lists: {}, pools: {} }

    words = Object.new.extend(Comparison).game_state_difference(zeros, twos)

    assert_match(/\Ascore: C has 2, Reference 1; __obj1_x: /, words)
  end

  RUBY = RbConfig.ruby
  LIB = VBlank.root.join("lib").to_s

  # The script of a Ruby of its own that makes one call twice, the second with allocation tracing on,
  # and prints how many objects of +klass+ of 100,000 bytes or more that second call made. Tracing
  # follows one Ractor and a test plays in one made for it, hence the other Ruby. A picture is tens of
  # thousands of numbers, so a list or a String that size made for each pass is what a checked run would
  # otherwise collect on every one.
  private def count_big_objects_script(klass, call)
    <<~SCRIPT
      require "vblank"
      require "objspace"
      screen = VBlank::IR::Backends::Reference::Framebuffer.new(width: 240, height: 160, fill: 0x1234)
      comparison = VBlank::IR::Backends::RunComparison
      #{call}
      GC.start
      GC.disable
      ObjectSpace.trace_object_allocations_start
      #{call}
      ObjectSpace.trace_object_allocations_stop
      made = 0
      ObjectSpace.each_object(#{klass}) do |object|
        made += 1 if ObjectSpace.allocation_sourcefile(object) && ObjectSpace.memsize_of(object) >= 100_000
      end
      puts made
    SCRIPT
  end

  private def big_objects_made(klass, call)
    output, status = Open3.capture2e(RUBY, "-I", LIB, "-e", count_big_objects_script(klass, call))
    assert_predicate status, :success?, output
    output.lines.last.strip.to_i
  end

  def test_a_picture_with_every_pixel_painted_is_handed_over_without_a_copy_of_it
    made = big_objects_made("Array", "comparison.pixels_over(screen, 240, 160)")

    assert_equal 0, made, "a second picture-sized list was made to look for pixels nobody painted"
  end

  def test_a_picture_is_summed_up_without_a_String_of_its_pixels
    made = big_objects_made("String", "comparison.picture_check(comparison.pixels_over(screen, 240, 160))")

    assert_equal 0, made, "a String of the whole picture was made to work out its check number"
  end

  def test_the_check_number_of_a_picture_is_the_crc_of_its_pixels_two_bytes_each
    shown = Array.new(240 * 160) { |at| (at * 37) & 0x7FFF }

    assert_equal Zlib.crc32(shown.pack("v*")), Comparison.picture_check(shown)
    assert_equal Zlib.crc32(shown.pack("v*")), Comparison.picture_check(shown), "the second ask holds nothing over from the first"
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
