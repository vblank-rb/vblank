# frozen_string_literal: true

require "test_helper"
require "mixed_sound"
require "music_fade_game"

# The interpreter's place for the mix is the cartridge's, and a wrong one is not. The Advance makes
# each slice of sound at the display's first line, 160 lines before the blank that ends the picture.
# A model that makes it at the blank, or one that makes it a frame late, is held to the same game
# and is heard to differ
# (test/console/gba/vblank/audio/test_music_fade_on_the_timer_on_the_advance.rb plays the game on
# every run that plays games as the Advance). The game's own sample lands a few frames in, so a
# model that is a frame off everywhere is seen against it.
class TestMusicFadeMixModelsOnTheAdvance < Minitest::Test
  include MixedSound

  WAKES = Rational(MusicFadeGame::CLOCK, 131_072)

  # How many of the first slices with sound the interpreter's, with the slice made +lines+ before
  # the blank, makes unlike the cartridge's.
  private def slices_that_differ(lines)
    program = MusicFadeGame.program(WAKES)
    interpreted = VBlank::IR::Backends::Reference.new.mix_lines_before_blank(lines).run(program, frames: 40).mixed_sound
    from_sound = ->(slices) { slices.drop_while { |slice| slice.all?(&:zero?) } }
    from_sound.call(interpreted).zip(from_sound.call(console_mixes(program, 44))).first(20).count { |heard, made| heard != made }
  end

  def test_a_mix_at_the_blank_is_not_the_cartridges
    assert_operator slices_that_differ(0), :>, 0
  end

  def test_a_mix_a_frame_late_is_not_the_cartridges
    assert_operator slices_that_differ(160 - 228), :>, 0
  end

  def test_the_console_names_the_cartridges_place_for_the_mix
    assert_equal 0, slices_that_differ(VBlank::Console.described(:gba).mix_lines_before_blank)
  end
end
