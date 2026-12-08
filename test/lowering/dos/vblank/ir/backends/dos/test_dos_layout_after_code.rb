# frozen_string_literal: true

require "test_helper"

# Where the segments after a DOS program's code lie (DOS.layout_after_code), for a build whose art is in the image and one
# whose art is the file's tail above the first megabyte. The sound region is loaded in both: it is read by the program's
# own code, so the numbers' segment must not lie over bytes the loader did not read.
class TestDOSLayoutAfterCode < Minitest::Test
  DOS = VBlank::IR::Backends::DOS

  def test_the_art_in_the_image_comes_before_the_sounds
    layout = DOS.layout_after_code(art_segment: 100, art_bytes: 4096, sound_bytes: 2048, art_in_file_tail: false)

    assert_equal 100 + 256, layout.sounds_segment
    assert_equal 100 + 256 + 128, layout.data_segment
    assert_equal (100 * 16) + 4096 + 2048, layout.image_bytes
  end

  def test_the_sounds_follow_the_code_where_the_art_is_the_files_tail
    layout = DOS.layout_after_code(art_segment: 100, art_bytes: 4096, sound_bytes: 2048, art_in_file_tail: true)

    assert_equal 100, layout.sounds_segment
    assert_equal 100 + 128, layout.data_segment
    assert_equal (100 * 16) + 2048, layout.image_bytes, "the sound region is loaded, the art is not"
  end
end
