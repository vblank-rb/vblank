# frozen_string_literal: true

require "test_helper"

# Lettering that draws one way where it has art and another where it has none, as a game's
# lettering does.
class ArtLettering
  def initialize(build:, art:)
    @b = build
    @art = art
  end

  def figure(value, x, y)
    return @b.draw_number(value, x, y, :white) unless @art

    @b.draw_number value, x, y, font: :numerals
  end
end

# A scoreboard that takes lettering, or makes an art-less one where none is given.
class ScoreBoard
  def initialize(build:, lettering: ArtLettering.new(build: build, art: nil))
    @lettering = lettering
  end

  def show(value, x, y) = @lettering.figure(value, x, y)
end

# A part that makes its lettering the first time a pass asks for it, with art.
class LazyOwner
  def initialize(build:, art:)
    @b = build
    @art = art
  end

  def lettering = @lettering ||= ArtLettering.new(build: @b, art: @art)
end

# Two objects of one class, one with art and one without, never merge what they know.
class TestOneClassTwoObjectsWithAndWithoutArt < Minitest::Test
  private def played(passes, &game)
    built = VBlank.game("TWOART", consoles: [game_console], plain_ruby: :compiled, &game)
    game_player.run(built.program(console: game_console), frames: passes)
  end

  def test_a_lazy_object_with_art_beside_a_default_one_without
    run = played(2) do
      screen :bitmap
      font :numerals, pictures: ("0".."9").to_h { |d|
        image :"num_#{d}", width: 4, height: 3, data: Array.new(12, :red)
        [d, :"num_#{d}"]
      }
      owner = LazyOwner.new(build: self, art: :present)
      board = ScoreBoard.new(build: self, lettering: owner.lettering)
      plain = ScoreBoard.new(build: self)
      shown = 0
      game_loop do
        shown += 1
        board.show(shown, 8, 20)
        owner.lettering.figure(shown, 8, 40)
        plain.show(shown, 8, 60)
      end
    end

    assert_equal 2, run[:shown]
  end

  def test_a_lazy_object_made_in_the_pass
    run = played(2) do
      screen :bitmap
      font :numerals, pictures: ("0".."9").to_h { |d|
        image :"num_#{d}", width: 4, height: 3, data: Array.new(12, :red)
        [d, :"num_#{d}"]
      }
      owner = LazyOwner.new(build: self, art: :present)
      plain = ScoreBoard.new(build: self)
      shown = 0
      game_loop do
        shown += 1
        owner.lettering.figure(shown, 8, 40)
        plain.show(shown, 8, 60)
      end
    end

    assert_equal 2, run[:shown]
  end

  def test_a_lazy_object_with_art_handed_on_inside_the_pass
    run = played(2) do
      screen :bitmap
      font :numerals, pictures: ("0".."9").to_h { |d|
        image :"num_#{d}", width: 4, height: 3, data: Array.new(12, :red)
        [d, :"num_#{d}"]
      }
      owner = LazyOwner.new(build: self, art: :present)
      shown = 0
      game_loop do
        shown += 1
        board = ScoreBoard.new(build: self, lettering: owner.lettering)
        board.show(shown, 8, 20)
        ScoreBoard.new(build: self).show(shown, 8, 40)
      end
    end

    assert_equal 2, run[:shown]
  end
end
