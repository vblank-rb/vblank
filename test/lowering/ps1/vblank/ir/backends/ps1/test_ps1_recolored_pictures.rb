# frozen_string_literal: true

require "test_helper"

# A sprite drawn in several lists of colours is one picture in video memory and a colour table for
# each list, since the graphics chip reads a texture's numbers through whichever table the drawing
# names. The game here has more pictures than fit if each list takes a copy of its own.
class TestPS1RecoloredPictures < Minitest::Test
  PS1 = VBlank::IR::Backends::PS1

  # Fifteen colours and see-through, black among them: the colours the poses are drawn in.
  OWN = Ractor.make_shareable([:transparent, :black, *(1..14).map { |n| VBlank::Graphics::Color.rgb(n * 2, 31 - n, 8) }])
  # The same list turned round by a colour, and another of other hues.
  TURNED = Ractor.make_shareable([:transparent, *OWN.drop(2), :black])
  OTHER = Ractor.make_shareable([:transparent, *(1..15).map { |n| VBlank::Graphics::Color.rgb(31 - n, 4, n * 2) }])
  # Two of its colours are one colour, so a pose in this list is not the same picture as in the
  # others: read through the others' numbers, one of the two would show the wrong colour.
  MERGED = Ractor.make_shareable([:transparent, OWN[3], OWN[3], *(3..15).map { |n| VBlank::Graphics::Color.rgb(8, n * 2, 31 - n) }])

  # Nine poses of 128 x 128, each a pattern of its own in blocks of 8, see-through along diagonals.
  SIDE = 128
  POSES = Ractor.make_shareable(Array.new(9) do |pose|
    Array.new(SIDE * SIDE) do |at|
      y, x = at.divmod(SIDE)
      (x + y) % 32 < 4 ? :transparent : OWN[1 + ((((x / 8) * (pose + 1)) + ((y / 8) * 3)) % 15)]
    end
  end)

  # Beside a board of 64 x 64 cells and a sky of 64 x 32 the screen has room for about forty such
  # pictures. Nine poses in five lists are forty-five.
  def test_a_sprite_in_several_lists_takes_the_room_of_one_picture
    test = self.class
    game = VBlank.game("FIVE COATS", consoles: %i[ps1]) do
      screen :tiled
      colors :coat, test::OWN
      colors :turned, test::TURNED
      colors :other, test::OTHER
      colors :merged, test::MERGED
      image(:red, "#" => :red) { (["#" * 8] * 8).join("\n") }
      image(:blue, "#" => :blue) { (["########"] * 8).join("\n") }
      tiles :flat, "r" => :red, "b" => :blue
      sky = background :sky, tiles: :flat, map: Array.new(32) { |row| Array.new(64) { |column| " rb"[((column * 5) + row) % 3] }.join }
      board = background :board, tiles: :flat, map: Array.new(64) { |row| Array.new(64) { |column| " rb"[((column * 7) + row) % 3] }.join }
      poses = test::POSES.each_with_index.map do |data, number|
        image :"pose#{number}", width: test::SIDE, height: test::SIDE, data: data, colors: :coat
        sprite :"walker#{number}", at: [-200, 0], image: :"pose#{number}"
      end
      passes = 0
      game_loop do
        passes += 1
        board.scroll_by 3, 2
        sky.scroll_by(-2, -1)
        pair = (passes / 3) % 5
        poses.each_with_index do |walker, number|
          walker.x = number / 2 == pair ? 16 + ((number % 2) * 160) : -200
          walker.y = (number % 2) * 100
          walker.draw_with %i[turned other merged coat], showing: (passes + number) % 4
          walker.draw_with :own if passes % 5 == 0
        end
      end
    end

    run = PS1::CheckedRun.new.run(game.program(console: :ps1), frames: 36)

    assert_operator run[:passes], :>=, 16
  end
end
