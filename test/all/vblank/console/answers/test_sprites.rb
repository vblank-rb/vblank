# frozen_string_literal: true

require "test_helper"
require "tmpdir"
require "all/vblank/console/answer_cases"
require "pack_cells_in_front_tests"
require "pack_pose_bank_color_games"

# The verbs of the reference's sprites page (.claude/dsl/sprites.md), one case each, and one for
# each part of a verb that a console answers on its own (AnswerCases says what a case is held to).
class TestSpriteAnswers < Minitest::Test
  include AnswerCases
  include PackCellsInFrontGames
  include PackPoseBankColorGames

  # What each console's build says of a part its own checks refuse, where the words differ.
  PAINTED_FROM_A_LIST = { genesis: "is painted from a list", ps1: "paints a picture from a list",
                          dos: "paints a sprite's picture from a list" }.freeze
  FIFTEEN_COLORS = { gbc: "holds 3 colours and see-through", snes: "15 colours and see-through",
                     genesis: "15 colours and see-through" }.freeze

  def test_image
    empty = proc do
      screen :tiled, backdrop: :blue
      game_loop {}
    end
    assert_answer :image, shows: { [41, 44] => :red, [46, 44] => :yellow, [60, 44] => :blue }, without: empty do
      screen :tiled, backdrop: :blue
      image :flag, "r" => :red, "y" => :yellow do
        "rrrryyyy\n" * 8
      end
      sprite :flag, at: [40, 40]
      game_loop {}
    end
  end

  def test_an_image_of_sixteen_colors
    sixteen = (0...16).map { |at| Color.rgb((at % 4) * 8, (at / 4) * 8, 16) }
    wanted = sixteen.each_with_index.to_h { |color, x| [[40 + x, 44], color] }
    one_color = proc do
      screen :tiled, backdrop: :black
      image :band, data: Array.new(8) { [sixteen.first] * 16 }
      sprite :band, at: [40, 40]
      game_loop {}
    end
    assert_answer :image, limit: :many_colors, shows: wanted, says: FIFTEEN_COLORS, without: one_color do
      screen :tiled, backdrop: :black
      image :band, data: Array.new(8) { sixteen }
      sprite :band, at: [40, 40]
      game_loop {}
    end
  end

  # A tile of two rows of eight colours, over and over: sixteen colours in one tile.
  def test_a_background_tile_of_sixteen_colors
    sixteen = (0...16).map { |at| Color.rgb((at % 4) * 8, (at / 4) * 8, 16) }
    wanted = (0...16).to_h { |at| [[at % 8, at / 8], sixteen[at]] }
    one_color = proc do
      screen :tiled, backdrop: :black
      image :band, data: Array.new(8) { [sixteen.first] * 8 }
      tiles :ground, "#" => :band
      background :field, tiles: :ground, map: ["##"]
      game_loop {}
    end
    assert_answer :image, limit: :many_colors_background, shows: wanted, without: one_color,
                          says: { gbc: "tile holds 3 and the backdrop", snes: "shows 15 colours and see-through",
                                  genesis: "shows 15 colours and see-through" } do
      screen :tiled, backdrop: :black
      image :band, data: Array.new(8) { |row| sixteen[(row % 2) * 8, 8] }
      tiles :ground, "#" => :band
      background :field, tiles: :ground, map: ["##"]
      game_loop {}
    end
  end

  def test_an_image_the_game_paints
    unpainted = proc do
      screen :tiled, backdrop: :blue
      colors :ink, %i[transparent white red]
      image :tag, width: 8, height: 8, colors: :ink, places: Array.new(64, 0)
      sprite :label, image: :tag, at: [40, 40]
      game_loop {}
    end
    assert_answer :image, limit: :painted_array, says: PAINTED_FROM_A_LIST, without: unpainted,
                      shows: { [40, 40] => :white, [41, 40] => :red } do
      screen :tiled, backdrop: :blue
      colors :ink, %i[transparent white red]
      pixels = Array.new(32, 0, width: :byte)
      tag = image :tag, from: pixels, width: 8, height: 8, colors: :ink
      sprite :label, image: :tag, at: [40, 40]
      game_loop do
        pixels[0] = 0x21
        tag.changed
      end
    end
  end

  def test_an_image_of_pieces_of_several_banks_of_colors
    wanted = tile_pixels(BANKS[1], 0, 40, 40).merge(tile_pixels(BANKS[3], 1, 48, 40))
    Dir.mktmpdir do |folder|
      program = -> { several_banks_game(folder) }
      one_bank = -> { several_banks_game(folder, bank: 1) }
      assert_answer :image, limit: :pose_banks, shows: wanted, says: "drawn from several banks of colors",
                            program: program, without: one_bank
    end
  end

  # A square of red that the game moves six pixels a pass, until it is at 40.
  def test_sprite
    empty = proc do
      screen :tiled, backdrop: :blue
      game_loop {}
    end
    assert_answer :sprite, shows: { [40, 44] => :red, [47, 44] => :red, [12, 44] => :blue }, frames: 10, without: empty do
      screen :tiled, backdrop: :blue
      image :ship, "#" => :red do
        "########\n" * 8
      end
      ship = sprite :ship, at: [10, 40]
      game_loop do
        ship.x += 6 if ship.x < 40
      end
    end
  end

  # Turned a quarter, a picture red on its left and yellow on its right has one on top of the other.
  def test_a_sprite_that_turns
    unturned = proc do
      screen :tiled, backdrop: :blue
      image :flag, "r" => :red, "y" => :yellow do
        "rrrryyyy\n" * 8
      end
      sprite :flag, at: [40, 40]
      game_loop {}
    end
    assert_answer :sprite, limit: :turning, says: { ps1: "turns or resizes" }, without: unturned,
                      shows: { [41, 41] => :red, [41, 46] => :yellow } do
      screen :tiled, backdrop: :blue
      image :flag, "r" => :red, "y" => :yellow do
        "rrrryyyy\n" * 8
      end
      flag = sprite :flag, at: [40, 40]
      game_loop do
        flag.face_angle 90
      end
    end
  end

  # A picture the game paints, drawn with another list of colours. A build that makes no painted
  # picture at all answers for the picture.
  def test_a_painted_picture_drawn_with_other_colors
    assert_answer :sprite, limit: :painted_draw_with,
                           says: { snes: "painted from a list and drawn with other colours", **PAINTED_FROM_A_LIST },
                           stops: { snes: "the picture :tag is drawn and never declared", **PAINTED_FROM_A_LIST },
                           shows: { [40, 40] => :yellow, [41, 40] => :green }, without: tag_in_own_colors do
      screen :tiled, backdrop: :blue
      colors :ink, %i[transparent white red]
      colors :gold, %i[transparent yellow green]
      pixels = Array.new(32, 0, width: :byte)
      tag = image :tag, from: pixels, width: 8, height: 8, colors: :ink
      label = sprite :label, image: :tag, at: [40, 40]
      label.draw_with :gold
      game_loop do
        pixels[0] = 0x21
        tag.changed
      end
    end
  end

  # The same label in the colours it was made with. A console that paints no picture is given one
  # drawn when the game is built, so that the game without the part is one it can make.
  private def tag_in_own_colors
    paints = console_answers.part_answer(:image, :painted_array).shown == :yes
    proc do
      screen :tiled, backdrop: :blue
      colors :ink, %i[transparent white red]
      if paints
        pixels = Array.new(32, 0, width: :byte)
        tag = image :tag, from: pixels, width: 8, height: 8, colors: :ink
        sprite :label, image: :tag, at: [40, 40]
        game_loop do
          pixels[0] = 0x21
          tag.changed
        end
      else
        image :tag, width: 8, height: 8, colors: :ink, places: [1, 2, *Array.new(62, 0)]
        sprite :label, image: :tag, at: [40, 40]
        game_loop {}
      end
    end
  end

  # A made-up original's map marks some of its cells in front of the sprites. The sprite told
  # `in_front: true` is over those cells too. A console that draws no cell in front has nothing
  # for it to be over, so there the background's answer for such cells covers it.
  def test_a_sprite_in_front_of_cells
    Dir.mktmpdir do |folder|
      program = -> { front_game(folder, pointer: true) }
      without = lambda do
        next front_game(folder, pointer: true, cells_in_front: false) if %i[gba dos].include?(game_console)

        front_game(folder)
      end
      assert_answer :sprite, limit: :in_front, shows: wanted_pixels(pointer: true), frames: 3, program: program,
                            without: without
    end
  end

  def test_a_sprite_with_poses_of_two_lists
    assert_answer :sprite, limit: :pose_lists, says: { gba: "draws all the pictures of one sprite from one list" },
                           stops: { gba: "drawn from different lists of colors" },
                      shows: { [44, 44] => :green }, without: warm_poses do
      screen :tiled, backdrop: :blue
      colors :warm, %i[transparent red]
      colors :cool, %i[transparent green]
      image :one, width: 8, height: 8, colors: :warm, places: Array.new(64, 1)
      image :two, width: 8, height: 8, colors: :cool, places: Array.new(64, 1)
      hero = sprite :hero, at: [40, 40], facing: { one: :one, two: :two }
      game_loop do
        hero.face :two
      end
    end
  end

  # Two poses, both drawn from the warm list.
  private def warm_poses
    proc do
      screen :tiled, backdrop: :blue
      colors :warm, %i[transparent red]
      image :one, width: 8, height: 8, colors: :warm, places: Array.new(64, 1)
      image :two, width: 8, height: 8, colors: :warm, places: Array.new(64, 1)
      hero = sprite :hero, at: [40, 40], facing: { one: :one, two: :two }
      game_loop do
        hero.face :two
      end
    end
  end

  # The Advance draws the poses of one sprite from one list, so following the list of each pose
  # meets the same wall there as their different lists.
  def test_a_sprite_that_follows_the_list_of_each_pose
    not_following = proc do
      screen :tiled, backdrop: :blue
      colors :warm, %i[transparent red]
      colors :cool, %i[transparent green]
      image :one, width: 8, height: 8, colors: :warm, places: Array.new(64, 1)
      image :two, width: 8, height: 8, colors: :cool, places: Array.new(64, 1)
      hero = sprite :hero, at: [40, 40], facing: { one: :one, two: :two }
      game_loop do
        hero.face :two
      end
    end
    assert_answer :sprite, limit: :followed_lists,
                           says: { gba: "draws all the pictures of one sprite from one list", gbc: "different `colors:` lists",
                                   snes: "different `colors:` lists", dos: "different `colors:` lists" },
                           stops: { gba: "drawn from different lists of colors" },
                           shows: { [44, 44] => :yellow }, without: game_console == :gba ? warm_poses : not_following do
      screen :tiled, backdrop: :blue
      colors :warm, %i[transparent red]
      colors :cool, %i[transparent green]
      colors :sun, %i[transparent yellow]
      image :one, width: 8, height: 8, colors: :warm, places: Array.new(64, 1)
      image :two, width: 8, height: 8, colors: :cool, places: Array.new(64, 1)
      hero = sprite :hero, at: [40, 40], facing: { one: :one, two: :two }
      hero.draw_with({ warm: :warm, cool: :cool })
      game_loop do
        hero.face :two
        recolor :cool, :sun
      end
    end
  end

  def test_blit
    picture = proc do
      screen :bitmap
      image :flag, "r" => :red, "y" => :yellow do
        "rrrryyyy\n" * 8
      end
      clear_screen :blue
      game_loop {}
    end
    assert_answer :blit, shows: { [41, 44] => :red, [46, 44] => :yellow, [60, 44] => :blue }, without: picture do
      screen :bitmap
      image :flag, "r" => :red, "y" => :yellow do
        "rrrryyyy\n" * 8
      end
      clear_screen :blue
      x = 40
      game_loop do
        blit :flag, x, 40
      end
    end
  end

  def test_mirror
    unmirrored = proc do
      screen :tiled, backdrop: :blue
      image :half, "r" => :red, "y" => :yellow do
        "rrrryyyy\n" * 8
      end
      sprite :turned, image: :half, at: [40, 40]
      sprite :plain, image: :half, at: [60, 40]
      game_loop {}
    end
    assert_answer :mirror, shows: { [41, 44] => :yellow, [46, 44] => :red, [61, 44] => :red }, without: unmirrored do
      screen :tiled, backdrop: :blue
      image :half, "r" => :red, "y" => :yellow do
        "rrrryyyy\n" * 8
      end
      sprite :turned, image: mirror(:half), at: [40, 40]
      sprite :plain, image: :half, at: [60, 40]
      game_loop {}
    end
  end

  def test_upside_down
    upright = proc do
      screen :tiled, backdrop: :blue
      image :half, "r" => :red, "y" => :yellow do
        ("rrrrrrrr\n" * 4) + ("yyyyyyyy\n" * 4)
      end
      sprite :turned, image: :half, at: [40, 40]
      sprite :plain, image: :half, at: [60, 40]
      game_loop {}
    end
    assert_answer :upside_down, shows: { [44, 41] => :yellow, [44, 46] => :red, [64, 41] => :red }, without: upright do
      screen :tiled, backdrop: :blue
      image :half, "r" => :red, "y" => :yellow do
        ("rrrrrrrr\n" * 4) + ("yyyyyyyy\n" * 4)
      end
      sprite :turned, image: upside_down(:half), at: [40, 40]
      sprite :plain, image: :half, at: [60, 40]
      game_loop {}
    end
  end

  def test_colors
    all_red = proc do
      screen :tiled, backdrop: :blue
      image :flame, width: 8, height: 8, data: Array.new(64, :red)
      sprite :flame, at: [40, 40]
      game_loop {}
    end
    assert_answer :colors, shows: { [41, 44] => :red, [46, 44] => :yellow }, without: all_red do
      screen :tiled, backdrop: :blue
      colors :ember, %i[transparent red yellow]
      image :flame, width: 8, height: 8, colors: :ember, places: ([1, 1, 1, 1, 2, 2, 2, 2] * 8)
      sprite :flame, at: [40, 40]
      game_loop {}
    end
  end

  # Fifteen colours and see-through, each in a column of its own.
  def test_a_list_of_sixteen_places
    fifteen = (1..15).map { |at| Color.rgb((at % 4) * 8, (at / 4) * 8, 16) }
    wanted = fifteen.each_with_index.to_h { |color, x| [[40 + x, 44], color] }
    short_list = proc do
      screen :tiled, backdrop: :black
      colors :wide, [:transparent, *fifteen.first(3)]
      image :band, width: 16, height: 8, colors: :wide, places: Array.new(8) { Array.new(16) { |x| (x % 3) + 1 } }.flatten
      sprite :band, at: [40, 40]
      game_loop {}
    end
    assert_answer :colors, limit: :long_list, shows: wanted, says: FIFTEEN_COLORS, without: short_list do
      screen :tiled, backdrop: :black
      colors :wide, [:transparent, *fifteen]
      image :band, width: 16, height: 8, colors: :wide, places: Array.new(8) { [*1..15, 0] }.flatten
      sprite :band, at: [40, 40]
      game_loop {}
    end
  end

  # A red figure in the list it was told to draw with, which the game never changes.
  private def red_hero
    proc do
      screen :tiled, backdrop: :blue
      colors :suit, %i[transparent red]
      image :hero, width: 8, height: 8, colors: :suit, places: Array.new(64, 1)
      hero = sprite :hero, at: [40, 40]
      hero.draw_with :suit
      game_loop {}
    end
  end

  def test_recolor
    assert_answer :recolor, shows: { [44, 44] => :yellow }, without: red_hero do
      screen :tiled, backdrop: :blue
      colors :suit, %i[transparent red]
      colors :gold, %i[transparent yellow]
      image :hero, width: 8, height: 8, colors: :suit, places: Array.new(64, 1)
      hero = sprite :hero, at: [40, 40]
      hero.draw_with :suit
      game_loop do
        recolor :suit, :gold
      end
    end
  end

  def test_recolor_of_a_list_on_a_painted_screen
    unchanged = proc do
      screen :bitmap
      colors :suit, %i[transparent red]
      image :hero, width: 8, height: 8, colors: :suit, places: Array.new(64, 1)
      clear_screen :blue
      hero = sprite :hero, at: [40, 40], over_picture: true
      hero.draw_with :suit
      game_loop {}
    end
    assert_answer :recolor, limit: :painted_changing_list, says: "changes a list of colours on a painted",
                        shows: { [44, 44] => :yellow }, without: unchanged do
      screen :bitmap
      colors :suit, %i[transparent red]
      colors :gold, %i[transparent yellow]
      image :hero, width: 8, height: 8, colors: :suit, places: Array.new(64, 1)
      clear_screen :blue
      hero = sprite :hero, at: [40, 40], over_picture: true
      hero.draw_with :suit
      game_loop do
        recolor :suit, :gold
      end
    end
  end

  def test_colors_name_of
    assert_answer :colors_name_of, shows: { [44, 44] => :yellow }, without: red_hero do
      screen :tiled, backdrop: :blue
      colors :suit, %i[transparent red]
      colors :gold, %i[transparent yellow]
      image :hero, width: 8, height: 8, colors: :suit, places: Array.new(64, 1)
      hero = sprite :hero, at: [40, 40]
      hero.draw_with colors_name_of(:hero)
      game_loop do
        recolor colors_name_of(:hero), :gold
      end
    end
  end

  # A walk from black to the list's own colours in two steps of 16: one sprite at its start, one
  # at its end.
  def test_color_walk
    both_lit = proc do
      screen :tiled, backdrop: :blue
      colors :suit, %i[transparent yellow]
      image :hero, width: 8, height: 8, colors: :suit, places: Array.new(64, 1)
      sprite :hero, at: [40, 40]
      sprite :hero, at: [60, 40]
      game_loop {}
    end
    assert_answer :color_walk, shows: { [44, 44] => :black, [64, 44] => :yellow }, without: both_lit do
      screen :tiled, backdrop: :blue
      colors :suit, %i[transparent yellow]
      image :hero, width: 8, height: 8, colors: :suit, places: Array.new(64, 1)
      walk = color_walk :suit, from: :black, step: 16, count: 32
      dark = sprite :hero, at: [40, 40]
      lit = sprite :hero, at: [60, 40]
      dark.draw_with walk, showing: 0
      lit.draw_with walk, showing: 2
      game_loop {}
    end
  end

  # A game that never shows the group its sprite's picture is in: the picture is not up, so the
  # interpreter cannot play it.
  def test_picture_groups
    ungrouped = proc do
      screen :tiled, backdrop: :blue
      image :red_box, "#" => :red do
        "########\n" * 8
      end
      sprite :boat, at: [40, 40], image: :red_box
      game_loop {}
    end
    assert_answer :picture_groups, shows: { [44, 44] => :green }, without: ungrouped,
                                   stops: { snes: "This game uses :show_picture_group",
                                            ps1: "This game uses :show_picture_group" } do
      screen :tiled, backdrop: :blue
      image :red_box, "#" => :red do
        "########\n" * 8
      end
      image :green_box, "#" => :green do
        "########\n" * 8
      end
      rooms = picture_groups :rooms, { 0 => %i[red_box], 1 => %i[green_box] }
      boat = sprite :boat, at: [40, 40], facing: { red: :red_box, green: :green_box }
      rooms.show 1
      boat.face :green
      game_loop do
        rooms.show 1
        boat.face :green
      end
    end
  end

  # A pose made of one tile of a set, and the game copies the green tile of a picture into it.
  def test_sprite_tiles
    ordinary = proc do
      screen :tiled, backdrop: :blue
      colors :ink, %i[transparent red green]
      image :pose, width: 8, height: 8, colors: :ink, places: Array.new(64, 1)
      sprite :pose, at: [40, 40]
      game_loop {}
    end
    assert_answer :sprite_tiles, shows: { [44, 44] => :green }, without: ordinary, stops: "This game uses :load_sprite_tiles" do
      screen :tiled, backdrop: :blue
      colors :ink, %i[transparent red green]
      image :kinds, width: 8, height: 16, colors: :ink, places: Array.new(64, 1) + Array.new(64, 2)
      set = sprite_tiles :tiles, count: 1, colors: :ink
      image :pose, tiles_from: :tiles, pieces: [[0, 0, 0]]
      sprite :pose, at: [40, 40]
      game_loop do
        set.copy_from :kinds, at: 1, count: 1, to: 0
      end
    end
  end

  # Where the sprite was, the background behind it shows.
  def test_hide_sprites
    shown = proc do
      screen :tiled, backdrop: :blue
      image :ship, "#" => :red do
        "########\n" * 8
      end
      image :grass, "g" => :green do
        "gggggggg\n" * 8
      end
      tiles :ground, "g" => :grass
      background :field, tiles: :ground, map: Array.new(8, "gggggggg")
      sprite :ship, at: [40, 40]
      game_loop {}
    end
    assert_answer :hide_sprites, shows: { [44, 44] => :green }, without: shown do
      screen :tiled, backdrop: :blue
      image :ship, "#" => :red do
        "########\n" * 8
      end
      image :grass, "g" => :green do
        "gggggggg\n" * 8
      end
      tiles :ground, "g" => :grass
      background :field, tiles: :ground, map: Array.new(8, "gggggggg")
      sprite :ship, at: [40, 40]
      t = 0
      game_loop do
        t += 1
        hide_sprites if t > 2
      end
    end
  end

  def test_rgb
    assert_answer :rgb, shows: { [80, 72] => 0x03FF }, without: cleared_blue do
      screen :bitmap
      clear_screen rgb(31, 31, 0)
      game_loop {}
    end
  end

  def test_rgb8
    assert_answer :rgb8, shows: { [80, 72] => 0x03FF }, without: cleared_blue do
      screen :bitmap
      clear_screen rgb8(255, 255, 0)
      game_loop {}
    end
  end

  def test_color
    assert_answer :color, shows: { [80, 72] => 0x03FF }, without: cleared_blue do
      screen :bitmap
      clear_screen color(0x03FF)
      game_loop {}
    end
  end

  private def cleared_blue
    proc do
      screen :bitmap
      clear_screen :blue
      game_loop {}
    end
  end

  # Where each place of tile +tile+ of the banks' games shows, at (+left+, +top+), in +bank+'s
  # colour.
  private def tile_pixels(bank, tile, left, top)
    TILES.fetch(tile).each_with_index.to_h { |place, at| [[left + (at % 8), top + (at / 8)], bank.fetch(place)] }
  end

  # A sprite of the made-up original's frame whose two pieces name banks 1 and 3, or of the one
  # bank +bank+ for both.
  private def several_banks_game(folder, bank: nil)
    colored = bank ? { bank: bank } : { banks: [1, 3] }
    game_of(folder) do |pack|
      image :mix, tiles: pack[:video], frame: pack[:frames].frame(IN_TWO_BANKS, layout: FRAME), origin: ORIGIN,
                  colors: pack[:palette], **colored
      sprite :mix, at: [40, 40]
    end
  end
end
