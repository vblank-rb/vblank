# frozen_string_literal: true

require "test_helper"
require "play_sprite_game"

# `assert_shown` and `refute_shown` in a play: a sprite by its name, where it is and which picture
# it shows.
class TestPlaySprites < Minitest::Test
  include VBlank::Testing::Play

  def teardown
    FileUtils.rm_rf(Dir.glob(File.join("build", "test", "TestPlaySprites-#{name}*")))
  end

  def test_a_shown_sprite_is_found_by_name_place_and_picture
    play PlaySpriteGame::WALK do
      wait frames: 2
      assert_shown :hero
      assert_shown :hero, at: [100, 40], picture: :hero_right
      refute_shown :hero, at: [101, 40]
      refute_shown :hero, picture: :hero_left
      hold :left, frames: 3
      wait frames: 1
      assert_shown :hero, at: [97, 40], picture: :hero_left
    end
  end

  def test_a_wrong_place_or_picture_says_where_it_is_and_what_it_shows
    play PlaySpriteGame::WALK do
      wait frames: 2
      assert_match(/The sprite :hero is not at \(101, 40\)\. It is at \(100, 40\)\./,
                   failure_of { assert_shown :hero, at: [101, 40] })
      assert_match(/shows the picture :hero_right, not :hero_left.*\(100, 40\)/,
                   failure_of { assert_shown :hero, picture: :hero_left })
      assert_match(/:hero is shown at \(100, 40\).*:hero_right, and it must not be/, failure_of { refute_shown :hero })
    end
  end

  def test_a_hidden_sprite_is_not_shown
    play PlaySpriteGame::WALK do
      wait frames: 2
      refute_shown :mark
      message = failure_of { assert_shown :mark }
      refute_match(/\.\./, message)
      assert_match(/The sprite :mark is not drawn now/, message)
      assert_match(/on the screen now: :hero, :spare\./, message)
      press :a
      wait frames: 1
      assert_shown :mark, at: [20, 60]

      hold :select, frames: 3
      refute_shown :mark
      refute_shown :hero
      assert_match(/No sprite is on the screen/, failure_of { assert_shown :hero })
    end
  end

  def test_a_sprite_one_pixel_past_an_edge_is_not_shown
    play PlaySpriteGame::WALK do
      press :b
      wait frames: 1
      refute_shown :hero
      assert_match(/:hero is drawn at \(240, 40\), and no pixel of it can be seen/, failure_of { assert_shown :hero })
      press :start
      wait frames: 1
      assert_shown :hero, at: [239, 40]
      press :l
      wait frames: 1
      refute_shown :hero
      press :r
      wait frames: 1
      assert_shown :hero, at: [-7, 40]
    end
  end

  def test_only_the_clear_part_of_a_picture_on_the_screen_shows_nothing
    play PlaySpriteGame::WALK do
      press :a
      press :up
      wait frames: 1
      refute_shown :mark
      assert_match(/:mark is drawn at \(236, 60\), and no pixel of it can be seen/, failure_of { assert_shown :mark })
      press :down
      wait frames: 1
      assert_shown :mark, at: [-4, 60]
    end
  end

  def test_a_name_the_game_does_not_have_is_refused_even_by_refute
    play PlaySpriteGame::WALK do
      wait frames: 1
      error = assert_raises(ArgumentError) { refute_shown :mrak }
      assert_match(/This game has no sprite :mrak\. The closest name is :mark\./, error.message)
      assert_match(/no sprite :villain\..*Its sprites are :hero, :mark, :spare\./m,
                   assert_raises(ArgumentError) { assert_shown :villain }.message)
      assert_match(/takes a sprite's name, a Symbol/, assert_raises(ArgumentError) { assert_shown "hero" }.message)
      assert_match(/`at:` is a place on the screen/, assert_raises(ArgumentError) { assert_shown :hero, at: 100 }.message)
      assert_match(/:hero has no picture :spare\. Its pictures are :hero_right, :hero_left\./,
                   assert_raises(ArgumentError) { refute_shown :hero, picture: :spare }.message)
    end
  end

  def test_sprites_an_array_draws_are_found_at_any_of_their_places
    play PlaySpriteGame::DROPS do
      wait frames: 2
      assert_shown :drops, at: [10, 10]
      assert_shown :drops, at: [60, 20]
      assert_match(/:drops is not at \(61, 20\)\. It is at \(10, 10\) and \(60, 20\)\.$/,
                   failure_of { assert_shown :drops, at: [61, 20] })
    end
  end

  def test_a_sprite_under_a_layer_that_hides_sprites_is_not_shown
    play PlaySpriteGame::ROOF do
      wait frames: 2
      refute_shown :lamp
    end
    play PlaySpriteGame::BAR do
      wait frames: 2
      assert_shown :ball, at: [40, 150]
      press :a
      wait frames: 2
      refute_shown :ball
      assert_shown :rock, at: [70, 140]
      error = assert_raises(Minitest::Assertion) { assert_shown :ball }
      assert_includes error.message, "The sprite :ball is drawn at (40, 150), and no pixel of it can be seen"
      assert_includes error.message, "Something hides it: a shut iris or the dark of a light, a status bar " \
                                     "with `covers_sprites`, or a background with `alone: :without_sprites`."
      assert_includes error.message, "The sprites on the screen now: :rock."
    end
  end

  def test_a_sprite_given_its_picture_by_image_is_asked_by_its_own_name
    play PlaySpriteGame::TWINS do
      wait frames: 2
      assert_shown :walker2, at: [50, 10], picture: :walker
      press :a
      wait frames: 2
      refute_shown :walker
      assert_shown :walker2
      error = assert_raises(Minitest::Assertion) { assert_shown :walker }
      assert_includes error.message, "The sprite :walker is not drawn now"
      assert_includes error.message, "The sprites on the screen now: :walker2."
    end
  end

  def test_a_sprite_outside_a_closing_iris_is_not_shown
    play PlaySpriteGame::IRIS do
      wait frames: 2
      assert_shown :far
      press :a
      wait frames: 6
      refute_shown :far
      assert_shown :near
      wait frames: 20
      refute_shown :near
      error = assert_raises(Minitest::Assertion) { assert_shown :near }
      assert_includes error.message, "Something hides it"
    end
  end

  def test_a_sprite_in_the_dim_outside_a_light_is_shown
    play PlaySpriteGame::LANTERN do
      wait frames: 2
      assert_shown :far
    end
  end

  def test_sprites_in_layers_and_in_other_colors_are_shown
    play PlaySpriteGame::DRESSED do
      wait frames: 2
      assert_shown :hero, at: [10, 10], picture: :coin
      assert_shown :shadow, at: [12, 12]
      press :a
      wait frames: 2
      assert_shown :hero, at: [10, 10], picture: :coin
    end
  end

  def test_a_painted_screen_beside_tiles_shows_no_sprite
    play PlaySpriteGame::MIXED do
      wait frames: 2
      assert_shown :coin, at: [10, 10]
      press :a
      wait frames: 2
      refute_shown :coin
      assert_match(/A painted screen is up, which shows no sprites\./, failure_of { assert_shown :coin })
    end
  end

  def test_a_place_is_on_the_screen_and_a_mirrored_picture_has_a_name_of_its_own
    play PlaySpriteGame::CAMERA do
      wait frames: 2
      assert_shown :guy, at: [90, 40]
      assert_match(/shows the picture :guy_mirrored, not :guy\./, failure_of { assert_shown :guy, picture: :guy })
    end
  end

  def test_a_sprite_over_a_painted_picture_is_found
    play PlaySpriteGame::OVER do
      wait frames: 2
      assert_shown :aim, at: [30, 30]
    end
  end

  def test_a_painted_sprite_is_refused
    play PlaySpriteGame::PAINTED do
      wait frames: 2
      [-> { assert_shown :ball }, -> { refute_shown :ball }].each do |ask|
        assert_match(/:ball is painted into the picture/, assert_raises(ArgumentError) { ask.call }.message)
      end
    end
  end

  def test_the_failure_has_the_play_report
    error = assert_raises(Minitest::Assertion) do
      play PlaySpriteGame::WALK do
        wait frames: 2
        assert_shown :mark
      end
    end

    assert_match(/:mark is not drawn now.*after step 1, frame 2.*Replay/m, error.message)
  end

  private def failure_of
    yield
    flunk "nothing failed"
  rescue Minitest::Assertion => e
    e.message
  end
end
