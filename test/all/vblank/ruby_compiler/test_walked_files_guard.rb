# frozen_string_literal: true

require "test_helper"

# A method of a library file the compiler walks is never run by Ruby: Ruby's `a && b && c` answers
# its last test alone, so the build would be wrong with no error. Run by a library file that is not
# walked, it stops the build and names both methods.
class TestWalkedFilesGuard < Minitest::Test
  runs_on_the_main_ractor! # a stand-in for a question of the compiler is process-wide

  # The compiler told that pixel_bounds.rb is not walked, as it was before it moved with bounds.rb.
  module PixelBoundsNotWalked
    class << self
      attr_accessor :on
    end

    def library_game_code?(path) = !(PixelBoundsNotWalked.on && path&.end_with?("dsl/pixel_bounds.rb")) && super
  end
  VBlank::RubyCompiler.singleton_class.prepend(PixelBoundsNotWalked)

  private def two_sprites_asking_overlap
    VBlank.game("HALFMOVED", consoles: %i[gba], plain_ruby: :compiled) do
      screen :bitmap
      image(:dot, "#" => :white) { "####\n" * 4 }
      hit = 0
      a = sprite :dot, at: [10, 10]
      b = sprite :dot, at: [12, 12]
      game_loop { hit = 1 if a.overlaps?(b) }
    end
  end

  def test_a_walked_method_run_by_a_library_file_that_is_not_walked_stops_the_build
    PixelBoundsNotWalked.on = true
    error = assert_raises(VBlank::RubyCompiler::WalkedMethodRunAsRuby) do
      two_sprites_asking_overlap.program(console: :gba)
    end

    assert_match(/Bounds#overlaps\?/, error.message)
    assert_match(/PixelBounds#overlaps\?/, error.message)
  ensure
    PixelBoundsNotWalked.on = false
  end
end
