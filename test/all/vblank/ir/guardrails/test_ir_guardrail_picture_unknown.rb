# frozen_string_literal: true

require "test_helper"
require "stringio"

# A `blit` of a name that is no picture of the game, which is a new author's first typo. The build
# stops at the line that wrote it and offers the name that is near. A picture can be made after
# the line that draws it, so the check reads the whole program.
class TestIRGuardrailPictureUnknown < Minitest::Test
  PICTURE = "########\n" * 8

  # What a build that stops says.
  private def refusal(&game)
    err = StringIO.new
    assert_raises(VBlank::BuildError) { VBlank.build("PICTURE", console: :gba, out: StringIO.new, err: err, &game) }
    err.string
  end

  private def built(&game) = VBlank.build("PICTURE", console: :gba, out: StringIO.new, err: StringIO.new, &game)

  def test_a_name_near_a_picture_is_refused_with_that_name_and_the_line
    said = refusal do
      screen :bitmap
      image(:ship, "#" => :white) { PICTURE }
      game_loop { blit :shp, 8, 8 }
    end

    assert_match(/`blit` names no picture of the game: :shp\. Did you mean :ship\?/, said)
    assert_match(/test_ir_guardrail_picture_unknown\.rb:\d+/, said)
  end

  def test_a_name_near_no_picture_is_refused_with_no_guess
    said = refusal do
      screen :bitmap
      game_loop { blit :rock, 8, 8 }
    end

    assert_match(/names no picture of the game: :rock\. To fix this/, said)
    refute_match(/Did you mean/, said)
  end

  def test_each_wrong_line_in_setup_and_in_a_scene_is_told_once
    said = refusal do
      screen :bitmap
      image(:ship, "#" => :white) { PICTURE }
      blit :shp, 0, 0
      scene(:title) { blit :sip, 8, 8 }
      mode = :title
      game_loop { call mode }
    end

    assert_equal 1, said.scan("game: :shp.").size
    assert_equal 1, said.scan("game: :sip.").size
  end

  def test_a_picture_made_below_the_line_that_draws_it_builds
    built do
      screen :bitmap
      blit :late, 0, 0
      scene(:title) { blit :later, 8, 8 }
      image(:late, "#" => :white) { PICTURE }
      image(:later, "#" => :red) { PICTURE }
      mode = :title
      game_loop { call mode }
    end
  end
end
