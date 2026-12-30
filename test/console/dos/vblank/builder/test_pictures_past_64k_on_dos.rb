# frozen_string_literal: true

require "test_helper"

# A game whose pictures are more than 64K, on DOS: some before that line and some past it. Every
# verb that draws a picture reaches it: `blit` (by name and picked by a number), `draw_number`,
# `draw_text`, `draw_column_at`, `overlaps?`, sprites (over a painted picture, turned, in other
# colours, over a screen of tiles, in blocks, and painted by a game's own tiles). The interpreter is
# the answer key: it keeps each picture as it is, so a picture read from the wrong place shows as a
# difference.
class TestPicturesPast64kOnDOS < Minitest::Test
  VBlank::Testing::InRactors.share_constants(self)

  COLORS = %i[red green blue yellow white magenta cyan].freeze

  # A square picture of side +side+: bands of colour that change with +number+, with see-through
  # dots, so no two pictures of a game are alike.
  def self.picture(number, side = 64)
    Array.new(side * side) do |at|
      y, x = at.divmod(side)
      next :transparent if ((x * 3) + y + number) % 11 == 0

      COLORS[((x / 8) + (y / 8) + number) % COLORS.size]
    end
  end

  # 30 pictures of 4K each, 120K: the first 15 lie before the 64K line, the rest past it.
  WALL_COUNT = 30
  WALLS = Array.new(WALL_COUNT) { |number| picture(number) }.freeze
  WALL_NAMES = Array.new(WALL_COUNT) { |number| :"wall#{number}" }.freeze

  # A picture of 320 by 240 is 76800 pixels: more than 64K in itself, and its last rows are past
  # that.
  HUGE_PICTURE = Array.new(320 * 240) { |at| COLORS[((at % 320) / 40 + (at / 320) / 10) % COLORS.size] }.freeze

  # The plain 32-bit program whatever variant the run plays, since a 16-bit one refuses these games.
  private def program_of(&game)
    VBlank.game("DOSGAME", consoles: %i[dos], &game).program(console: :dos, variant: :none)
  end

  private def color(name) = VBlank::Graphics::Color.resolve(name)

  private def played(frames:, &game) = game_player.run(program_of(&game), frames: frames)

  # A pose table that reaches across the line, a picture past it by name, digits, a picked text and
  # a column of a late picture.
  def test_pictures_past_64k_are_drawn_by_every_drawing_verb
    run = played(frames: 8) do
      screen :bitmap
      WALL_COUNT.times { |number| image WALL_NAMES[number], width: 64, height: 64, data: WALLS[number] }
      clear_screen :gray
      picked = 0
      passes = 0
      game_loop do
        picked = (picked + 7) % WALL_COUNT
        blit WALL_NAMES, 10, 10, showing: picked
        blit WALL_NAMES[WALL_COUNT - 1], 100, 10
        blit WALL_NAMES[0], 180, 10
        blit WALL_NAMES[WALL_COUNT - 2], 300, 170
        draw_number picked, 10, 100, :white
        draw_text "WALL", 10, 120, [:white, :yellow], showing: picked > 15
        draw_column_at WALL_NAMES[WALL_COUNT - 3], slice: picked, x: 200 + passes, top: 60, height: 120, width: 2
        passes += 1
      end
    end

    assert_equal color(WALLS[WALL_COUNT - 1].fetch(1)), run.screen.pixel(101, 10)
  end

  def test_two_sprites_of_late_pictures_overlap_where_their_drawn_pixels_do
    run = played(frames: 8) do
      screen :bitmap
      WALL_COUNT.times { |number| image WALL_NAMES[number], width: 64, height: 64, data: WALLS[number] }
      clear_screen :blue
      one = sprite WALL_NAMES[WALL_COUNT - 1], at: [10, 40], over_picture: true
      other = sprite :walker, at: [150, 40], facing: { left: WALL_NAMES[WALL_COUNT - 4], right: WALL_NAMES[2] }, over_picture: true
      touched = 0
      game_loop do
        one.x += 20
        touched += 1 if one.overlaps?(other)
      end
    end

    assert_operator run[:touched], :>, 0
  end

  # Sprites of late pictures, one of them turned and one drawn in another list of colours, over a
  # picture painted again on some passes.
  def test_sprites_of_late_pictures_turned_and_recoloured
    played(frames: 8) do
      screen :bitmap
      WALL_COUNT.times { |number| image WALL_NAMES[number], width: 64, height: 64, data: WALLS[number] }
      colors :warm, %i[transparent yellow green]
      image :crest, width: 32, height: 32, colors: %i[transparent red green], data: ([:red] * 16 + [:green] * 16) * 32
      clear_screen :blue
      turned = sprite WALL_NAMES[WALL_COUNT - 2], at: [20, 60], over_picture: true
      crest = sprite :crest, at: [200, 100], over_picture: true
      walker = sprite :walker, at: [100, 120], facing: { right: WALL_NAMES[WALL_COUNT - 5], left: WALL_NAMES[1] }, over_picture: true
      turn = 0
      game_loop do
        turn += 1
        turned.angle = turn * 20
        crest.draw_with :warm if turn > 3
        walker.x += 5 if turn < 5
        walker.move :left, by: 5 if turn >= 5
        fill_rect 0, 0, 30, 30, :red if turn == 5
      end
    end
  end

  # On a screen of tiles: sprites of late pictures in blocks, and a ball painted from the game's own
  # tiles, whose picture lies past the line.
  def test_sprites_of_late_pictures_in_blocks_and_painted_tiles_on_a_screen_of_tiles
    kinds = (Array.new(16) { [1, 2] * 4 } + Array.new(16) { [3, 1] * 4 }).flatten
    played(frames: 10) do
      screen :tiled, backdrop: :black
      image(:ground, "#" => :gray) { (["#" * 8] * 8).join("\n") }
      tiles :plain, "#" => :ground
      background :field, tiles: :plain, map: Array.new(4) { "#" * 8 }
      WALL_COUNT.times { |number| image WALL_NAMES[number], width: 64, height: 64, data: WALLS[number] }
      colors :ball, %i[transparent red green white]
      colors :hurt, %i[transparent blue yellow magenta]
      image :kinds, width: 8, height: 32, colors: :ball, places: kinds
      set = sprite_tiles :ball_tiles, count: 4, colors: :ball
      image :a, tiles_from: :ball_tiles, pieces: [[0, 0, 0], [8, 0, 1]]
      walkers = Array.new(3) { |i| sprite :"walker#{i}", at: [10 + (i * 70), 10], facing: { right: WALL_NAMES[WALL_COUNT - 1 - (i * 6)] } }
      ball = sprite :ball, at: [40, 150], facing: { a: :a }
      frame = 0
      game_loop do
        frame += 1
        walkers.each { |walker| walker.x += 2 }
        ball.draw_with :hurt if frame > 3
        set.copy_from :kinds, at: 0, count: 2, to: 0 if frame == 2
        pixelate((frame / 3) + 1)
      end
    end
  end

  # A game that moves between a screen of tiles and a painted one, whose sprites of late pictures
  # are off while the painted screen is up and shown again after.
  def test_sprites_of_late_pictures_are_off_over_a_painted_screen_and_back
    played(frames: 14) do
      screen :tiled
      image(:ground, "#" => :gray) { (["#" * 8] * 8).join("\n") }
      tiles :plain, "#" => :ground
      WALL_COUNT.times { |number| image WALL_NAMES[number], width: 64, height: 64, data: WALLS[number] }
      walkers = Array.new(3) { |i| sprite :"walker#{i}", at: [10 + (i * 70), 40], facing: { right: WALL_NAMES[WALL_COUNT - 1 - (i * 6)] } }
      func(:raise_field) { background :field, tiles: :plain, map: ["########"] * 4 }
      state = 0
      tick = 0
      scene(:room) { screen :tiled }
      scene(:menu) { screen :bitmap }
      game_loop do
        tick += 1
        state = 1 if tick == 4
        state = 0 if tick == 8
        walkers.each { |walker| walker.x += 3 }
        call({ 0 => :room, 1 => :menu }, number: state)
        call :raise_field if tick == 9
      end
    end
  end

  def test_one_picture_of_more_than_64k_is_drawn_whole
    run = played(frames: 6) do
      screen :bitmap
      image :huge, width: 320, height: 240, data: HUGE_PICTURE
      image :dot, width: 8, height: 8, data: [:white] * 64
      clear_screen :gray
      huge = sprite :huge, at: [0, 0], over_picture: true
      dot = sprite :dot, at: [318, 230], over_picture: true
      touched = 0
      passes = 0
      game_loop do
        passes += 1
        blit :huge, 0, -40
        draw_column_at :huge, slice: 319, x: 10, top: 0, height: 240, width: 4
        huge.y = 0 - (passes * 10)
        touched += 1 if dot.overlaps?(huge)
      end
    end

    # The picture's last row, drawn 40 rows up, is the screen's last.
    assert_equal color(HUGE_PICTURE.fetch(239 * 320)), run.screen.pixel(30, 199)
  end

  # More pictures than the memory below the first megabyte holds: they are kept above it.
  def test_pictures_past_what_fits_below_the_first_megabyte
    huge = Array.new(12) { |number| self.class.picture(number, 240) }
    names = Array.new(12) { |number| :"big#{number}" }
    run = played(frames: 5) do
      screen :bitmap
      12.times { |number| image names[number], width: 240, height: 240, data: huge[number] }
      clear_screen :gray
      picked = 0
      game_loop do
        picked = (picked + 1) % 12
        blit names, 0, 0, showing: picked
        blit names[11], 100, 30
      end
    end

    assert_equal color(huge[11].fetch(1)), run.screen.pixel(101, 30)
  end
end
