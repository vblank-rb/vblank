# frozen_string_literal: true

require "digest"
require "tmpdir"
require "made_up_original_layouts"
require "pack_background_tests"

# Cells of a background from the data pack drawn in front of the sprites (`cells_in_front: true`,
# Builder::PackBackgrounds#mark_tiles_in_front). A Genesis original marks a cell of its map for in
# front with the cell's top bit, its priority, and a sprite passing under such a cell is hidden by
# the cell's drawn pixels and shows through its see-through ones, as the console draws it. A port
# that writes map cells of VBlank's own marks one with `write_cell(..., in_front:)`.
#
# The answer key is the made-up map itself: each cell names its tile and whether it is in front,
# written here from the Genesis's hardware, and a sprite of one colour is placed over four cells
# at once, so every pixel under it is the tile's colour or the sprite's by that rule alone.
module PackCellsInFrontGames
  include PackBackgroundGames

  # A cell of the Genesis's map: the tile in bits 0 to 10, and its priority in bit 15.
  GENESIS_FRONT_CELL = ->(tile, front) { tile | (front ? 1 << 15 : 0) }

  # Two rows of four cells, each [tile, in front]. Tile 0 draws nothing, and tiles 1 to 3 have
  # see-through places among their drawn ones (places).
  CELLS = [[1, true], [1, false], [3, true], [2, false],
           [0, true], [2, true], [1, false], [3, false]].freeze
  ACROSS = 4
  # The bytes the map-cell game's unpacking reads: each cell's tile, and its mark, a byte each.
  CELL_TILES_AT = 0x80
  CELL_MARKS_AT = 0x90

  # The cell the game writes on its second pass when told to: the second cell, behind, becomes tile 3
  # in front, as an original writes a cell whole, its priority with it.
  WRITTEN_AT = 1
  WRITTEN = [3, true].freeze
  WRITTEN_PASS = 2

  # The sprite: one colour all over, 8x8, placed over the corner the first four cells share.
  SPRITE_COLOR = MadeUpOriginalLayouts::PALETTE[9]
  SPRITE_AT = [4, 4].freeze
  SPRITE_SIDE = 8

  # A sprite in front (`in_front: true`), declared before the walker so only its mark puts it in
  # front: a checkerboard of its own colour and see-through places, over the same cells as the walker.
  POINTER_COLOR = MadeUpOriginalLayouts::PALETTE[12]
  POINTER_PLACES = Array.new(SPRITE_SIDE * SPRITE_SIDE) { |at| ((at % 8) + (at / 8)).even? }.freeze

  # A second sprite in front, of one colour all over, over the same cells: the pointer and it take
  # turns in front of each other a frame each (`draw_in_order ..., take_turns: true`), and whichever
  # is in front is over the cells in front as well.
  HAND_COLOR = MadeUpOriginalLayouts::PALETTE[14]

  # The frames a game waits before it puts up a second background, and the row of cells the second
  # one of #front_game's `patch_after:` is on, well below the sprite.
  LATE_PASS = 4
  PATCH_ROW = 10

  # A second area, for a background walking between areas: the same cells, each mark the other way.
  FAR_CELLS = CELLS.map { |tile, front| [tile, !front] }.freeze
  # The passes the walking game (#front_areas_game_and_file) writes WRITTEN in the first area on,
  # walks to the second on, and writes WRITTEN there on.
  NEAR_WRITTEN_PASS = 4
  FAR_WALK_PASS = 7
  FAR_WRITTEN_PASS = 10

  VBlank::Testing::InRactors.share_constants(self)

  # The game walking between two areas (`map:` a Hash by area) marking cells in front: :near is
  # CELLS and :far FAR_CELLS, each a slot of map cells the unpacking writes, both over the one slot
  # of tiles, or with +own_tiles+ each area over a slot of its own holding the same tiles. Told
  # WRITTEN by a slot of one place (`set_cells: pack[:changes]`), it writes it at WRITTEN_AT in each
  # area, on NEAR_WRITTEN_PASS and FAR_WRITTEN_PASS, and walks to :far on FAR_WALK_PASS. The walker
  # is under the cells, at SPRITE_AT. Hands back the program and the pack file the build made.
  private def front_areas_game_and_file(folder, own_tiles: false, options: VBlank::Cartridge::Options.new)
    from = front_original(folder)
    b = VBlank::Builder.new(options: options)
    b.instance_eval do
      screen :tiled
      pack = data_pack from: from, version: "1" do |slots|
        slots.tiles :video, at: TILES_AT, count: PLACES.length, colors: 16
        slots.tiles :far_video, at: TILES_AT, count: PLACES.length, colors: 16 if own_tiles
        slots.colors :palette, at: COLORS_AT, count: 32
        slots.map_cells :near_map, count: CELLS.length
        slots.map_cells :far_map, count: CELLS.length
        slots.map_cells :changes, count: 1
        slots.fill_from_copy do |_copy, filled|
          { near_map: CELLS, far_map: FAR_CELLS, changes: [WRITTEN] }.each do |slot, cells|
            cells.each_with_index { |(tile, front), at| filled[slot].write_cell(at, tile: tile, in_front: front) }
          end
        end
      end
      machine = background :machine, tiles: { near: pack[:video], far: pack[own_tiles ? :far_video : :video] },
                                     map: { near: pack[:near_map], far: pack[:far_map] }, colors: pack[:palette],
                                     across: ACROSS, cells_in_front: true, set_cells: pack[:changes]
      image :walker, width: SPRITE_SIDE, height: SPRITE_SIDE, data: Array.new(SPRITE_SIDE * SPRITE_SIDE, SPRITE_COLOR)
      sprite :walker, at: SPRITE_AT
      passes = var :passes, 0
      game_loop do
        passes += 1
        machine.set_cell WRITTEN_AT % ACROSS, WRITTEN_AT / ACROSS, 0 if passes == NEAR_WRITTEN_PASS
        machine.show_map :far if passes == FAR_WALK_PASS
        machine.set_cell WRITTEN_AT % ACROSS, WRITTEN_AT / ACROSS, 0 if passes == FAR_WRITTEN_PASS
        wait_vblank
      end
    end
    b.finalize_program
    [b.program, b.made_data_pack_file]
  end

  # +cells+ with WRITTEN at WRITTEN_AT.
  private def with_written(cells) = cells.dup.tap { |written| written[WRITTEN_AT] = WRITTEN }

  # The game of two sprites in front taking turns: the pointer and the hand, each of one colour all
  # over and both in front, at SPRITE_AT over the original's map with its cells in front, put in
  # order with `take_turns:` given +take_turns+.
  private def turns_game(folder, take_turns: true)
    from = front_original(folder)
    b = VBlank::Builder.new
    b.instance_eval do
      screen :tiled
      pack = data_pack from: from, version: "1" do |slots|
        slots.tiles :video, at: TILES_AT, count: PLACES.length, colors: 16
        slots.colors :palette, at: COLORS_AT, count: 32
        slots.numbers :map, at: MAP_AT, count: CELLS.length, width: :half, signed: false
      end
      background :machine, tiles: pack[:video], map: pack[:map], colors: pack[:palette], across: ACROSS,
                           cells_in_front: true
      image :pointer, width: SPRITE_SIDE, height: SPRITE_SIDE, data: Array.new(SPRITE_SIDE * SPRITE_SIDE, POINTER_COLOR)
      image :hand, width: SPRITE_SIDE, height: SPRITE_SIDE, data: Array.new(SPRITE_SIDE * SPRITE_SIDE, HAND_COLOR)
      pointer = sprite :pointer, at: SPRITE_AT, in_front: true
      hand = sprite :hand, at: SPRITE_AT, in_front: true
      draw_in_order pointer, hand, take_turns: take_turns
      game_loop { wait_vblank }
    end
    b.finalize_program
    b.program
  end

  # Every pixel under the sprites at SPRITE_AT, as [x, y].
  private def spots_under_sprites
    left, top = SPRITE_AT
    (top...(top + SPRITE_SIDE)).flat_map { |y| (left...(left + SPRITE_SIDE)).map { |x| [x, y] } }
  end

  # The made-up Genesis original: CELLS as its map at MAP_AT, its two banks at COLORS_AT, PLACES as
  # its tiles at TILES_AT, and each cell's tile and mark as bytes, for a port that writes map cells.
  private def front_original(folder)
    tiles = PLACES.map(&MadeUpOriginalLayouts::HIGH_HALF_FIRST).join
    copy = "\0".b * (TILES_AT + tiles.bytesize)
    levels = MadeUpOriginalLayouts::LEVELS
    copy[COLORS_AT, 64] = GENESIS_COLORS.(levels + levels.rotate(7))
    copy[MAP_AT, CELLS.length * 2] = CELLS.map { |tile, front| GENESIS_FRONT_CELL.(tile, front) }.pack("n*")
    copy[CELL_TILES_AT, CELLS.length] = CELLS.map(&:first).pack("C*")
    copy[CELL_MARKS_AT, CELLS.length] = CELLS.map { |_, front| front ? 1 : 0 }.pack("C*")
    copy[TILES_AT, tiles.bytesize] = tiles
    path = File.join(folder, "made_up_front.bin")
    File.binwrite(path, copy)
    VBlank::Original::Game.new(title: "Made Up", setting: "MADE_UP_ROM", env: { "MADE_UP_ROM" => path }, platform: :genesis,
                               settings_file: File.join(folder, "made_up.yml"),
                               releases: { "Test" => { "sha1" => Digest::SHA1.hexdigest(copy), "size" => copy.bytesize } })
  end

  # The game: the original's map as a background that reads its cells' marks, and the sprite over
  # it. +map+ is :console for the Genesis's own cells, or :map_cells for map cells the unpacking
  # writes. +cells_in_front+ is what the background is given. With +written+, the background is
  # told WRITTEN and writes it at WRITTEN_AT on pass WRITTEN_PASS. With +pointer+ a sprite in front
  # (POINTER_PLACES) is over the walker. Hands back the program and the pack file the build made
  # (nil with the pack left out).
  private def front_game_and_file(folder, map: :console, cells_in_front: true, written: false, pointer: false,
                                  patch_after: nil, options: VBlank::Cartridge::Options.new)
    from = front_original(folder)
    tile, front = WRITTEN
    word = map == :console ? GENESIS_FRONT_CELL.(tile, front) : VBlank::Original::MapCell.number(tile: tile, in_front: front)
    told = written ? { set_cells: [word] } : {}
    b = VBlank::Builder.new(options: options)
    b.instance_eval do
      screen :tiled
      pack = data_pack from: from, version: "1" do |slots|
        slots.tiles :video, at: TILES_AT, count: PLACES.length, colors: 16
        slots.colors :palette, at: COLORS_AT, count: 32
        if map == :console
          slots.numbers :map, at: MAP_AT, count: CELLS.length, width: :half, signed: false
        else
          slots.map_cells :map, count: CELLS.length
          slots.fill_from_copy do |copy, filled|
            repeat(CELLS.length) do |at|
              filled[:map].write_cell(at, tile: copy.byte(CELL_TILES_AT + at), in_front: copy.byte(CELL_MARKS_AT + at))
            end
          end
        end
      end
      machine = background :machine, tiles: pack[:video], map: pack[:map], colors: pack[:palette], across: ACROSS,
                                     cells_in_front: cells_in_front, **told
      if pointer
        image(:pointer, "#" => POINTER_COLOR, "." => :transparent) do
          POINTER_PLACES.each_slice(SPRITE_SIDE).map { |row| row.map { |drawn| drawn ? "#" : "." }.join }.join("\n")
        end
        sprite :pointer, at: SPRITE_AT, in_front: true
      end
      image :walker, width: SPRITE_SIDE, height: SPRITE_SIDE, data: Array.new(SPRITE_SIDE * SPRITE_SIDE, SPRITE_COLOR)
      sprite :walker, at: SPRITE_AT
      if patch_after
        image(:brick, "#" => :red) { "########\n" * 8 }
        tiles :bricks, "#" => :brick
        patch_after.times { wait_vblank }
        background :patch, tiles: :bricks, map: Array.new(PATCH_ROW, "  ") + ["##"]
      end
      passes = var :passes, 0
      game_loop do
        machine.set_cell WRITTEN_AT % ACROSS, WRITTEN_AT / ACROSS, word if written && passes == WRITTEN_PASS
        passes += 1
        wait_vblank
      end
    end
    b.finalize_program
    [b.program, b.made_data_pack_file]
  end

  private def front_game(folder, **) = front_game_and_file(folder, **).first

  # The answer key for the pixel at (+x+, +y+), inside the first two rows of cells: a cell's drawn
  # place in bank 0's colour where the cell is in front or no sprite is over it, the sprite's colour
  # where it is over a see-through place or a cell behind it, and nil (whatever is behind) where
  # neither draws.
  private def wanted_pixel(x, y, fronts: true, cells: CELLS, pointer: false)
    tile, front = cells.fetch(((y / 8) * ACROSS) + (x / 8))
    place = PLACES.fetch(tile).fetch(((y % 8) * 8) + (x % 8))
    left, top = SPRITE_AT
    under = x.between?(left, left + SPRITE_SIDE - 1) && y.between?(top, top + SPRITE_SIDE - 1)
    drawn = BANKS.fetch(0).fetch(place) unless place.zero?
    return drawn unless under
    return POINTER_COLOR if pointer && POINTER_PLACES.fetch(((y - top) * SPRITE_SIDE) + (x - left))
    return drawn if drawn && front && fronts

    SPRITE_COLOR
  end

  # Every pixel of the cells the sprite is over, and the cells beside them, as [x, y] => wanted.
  private def wanted_pixels(fronts: true, cells: CELLS, pointer: false)
    (0...16).flat_map do |y|
      (0...24).map { |x| [[x, y], wanted_pixel(x, y, fronts: fronts, cells: cells, pointer: pointer)] }
    end.to_h.compact
  end

  # CELLS with WRITTEN at WRITTEN_AT.
  private def cells_written = CELLS.dup.tap { |cells| cells[WRITTEN_AT] = WRITTEN }

  private def shown_pixels(screen, wanted) = wanted.keys.to_h { |x, y| [[x, y], screen.pixel(x, y)] }
end

# Games over made-up maps of any size, for what a build that draws the marked cells itself can get
# wrong: a view scrolled by part of a cell and round the map's edge, a map wider than a texture
# page, a cell changed as the game runs, a scene taking the plane over, two marked backgrounds, a
# status bar. The maps are the Genesis's cells, so a marked cell is its priority bit, and the answer
# key is the made-up map itself.
module PackCellsInFrontFieldGames
  include PackCellsInFrontGames

  # Where the first map is in the made-up original; each next one follows the one before.
  FIELD_MAPS_AT = 0x1000
  # The sprites that cover the whole screen: 5 across and 4 down, each 64x64.
  COVER_SIDE = 64

  VBlank::Testing::InRactors.share_constants(self)

  # A map of +across+ by +down+ cells with every tile in front and behind, in no pattern a cell
  # apart would repeat: [tile, in front] a cell, row by row.
  private def field_cells(across, down)
    Array.new(across * down) do |at|
      column = at % across
      row = at / across
      [((column * 3) + (row * 5) + (row / 7)) % PLACES.length, ((column + (row * 2)) % 3) != 0]
    end
  end

  # A made-up Genesis original holding +maps+, one after another from FIELD_MAPS_AT, each a list of
  # [tile, in front, bank] (bank 0 where none is given), over PLACES' tiles and the two banks.
  private def field_original(folder, maps)
    tiles = PLACES.map(&MadeUpOriginalLayouts::HIGH_HALF_FIRST).join
    words = maps.map { |cells| cells.map { |tile, front, bank| GENESIS_FRONT_CELL.(tile, front) | ((bank || 0) << 13) } }
    copy = "\0".b * (FIELD_MAPS_AT + (words.sum(&:length) * 2))
    levels = MadeUpOriginalLayouts::LEVELS
    copy[COLORS_AT, 64] = GENESIS_COLORS.(levels + levels.rotate(7))
    copy[TILES_AT, tiles.bytesize] = tiles
    copy[FIELD_MAPS_AT, words.sum(&:length) * 2] = words.flatten.pack("n*")
    path = File.join(folder, "made_up_field.bin")
    File.binwrite(path, copy)
    VBlank::Original::Game.new(title: "Made Up", setting: "MADE_UP_ROM", env: { "MADE_UP_ROM" => path }, platform: :genesis,
                               settings_file: File.join(folder, "made_up.yml"),
                               releases: { "Test" => { "sha1" => Digest::SHA1.hexdigest(copy), "size" => copy.bytesize } })
  end

  # A game over +maps+, made of field_original's: the block, given the pack, declares what shows
  # them, and is run as the game is built.
  private def field_game(folder, maps, &game)
    from = field_original(folder, maps)
    lengths = maps.map(&:length)
    b = VBlank::Builder.new
    b.instance_eval do
      screen :tiled
      pack = data_pack from: from, version: "1" do |slots|
        slots.tiles :video, at: TILES_AT, count: PLACES.length, colors: 16
        slots.colors :palette, at: COLORS_AT, count: 32
        at = FIELD_MAPS_AT
        lengths.each_with_index do |length, number|
          slots.numbers :"map#{number}", at: at, count: length, width: :half, signed: false
          at += length * 2
        end
      end
      instance_exec(pack, &game)
    end
    b.finalize_program
    b.program
  end

  # Sprites of one colour over every pixel of the screen, declared in +builder+'s game.
  def self.cover_screen(builder)
    builder.instance_eval do
      image :cover, width: COVER_SIDE, height: COVER_SIDE, data: Array.new(COVER_SIDE * COVER_SIDE, SPRITE_COLOR)
      (0...4).each do |row|
        (0...5).each { |column| sprite :cover, at: [column * COVER_SIDE, row * COVER_SIDE] }
      end
    end
  end

  # The colour of the pixel at (+x+, +y+) of the map +cells+ (+across+ cells to a row), and whether
  # its cell is in front: nil where the tile draws nothing there.
  private def map_pixel(cells, across, x, y)
    down = cells.length / across
    column = (x / 8) % across
    row = (y / 8) % down
    tile, front, bank = cells.fetch((row * across) + column)
    place = PLACES.fetch(tile).fetch(((y % 8) * 8) + (x % 8))
    [(BANKS.fetch(bank || 0).fetch(place) unless place.zero?), front]
  end

  # Every pixel of the screen, [x, y], that +wanted+ answers for, against what +screen+ shows: the
  # first few that differ, as [x, y, wanted, shown].
  private def pixels_apart(screen, width: 320, height: 240)
    apart = []
    height.times do |y|
      width.times do |x|
        wanted = yield(x, y)
        shown = screen.pixel(x, y)
        apart << [x, y, wanted, shown] unless wanted == shown
      end
    end
    apart.first(5)
  end
end

# Played on each console whose build draws a cell in front of the sprites.
module PackCellsInFrontTests
  include PackCellsInFrontGames

  def test_a_sprite_is_hidden_by_the_drawn_pixels_of_cells_the_genesis_map_marks_in_front
    Dir.mktmpdir do |folder|
      screen = game_player.run(front_game(folder), frames: 3).screen
      wanted = wanted_pixels

      assert_equal wanted, shown_pixels(screen, wanted)
    end
  end

  def test_a_sprite_is_hidden_by_map_cells_written_in_front
    Dir.mktmpdir do |folder|
      screen = game_player.run(front_game(folder, map: :map_cells), frames: 3).screen
      wanted = wanted_pixels

      assert_equal wanted, shown_pixels(screen, wanted)
    end
  end

  # A cell written whole brings its mark with it: the cell behind the sprite becomes one in front.
  def test_a_cell_written_in_front_hides_the_sprite
    Dir.mktmpdir do |folder|
      %i[console map_cells].each do |map|
        screen = game_player.run(front_game(folder, map: map, written: true), frames: WRITTEN_PASS + 3).screen
        wanted = wanted_pixels(cells: cells_written)

        assert_equal wanted, shown_pixels(screen, wanted), "a cell written on a map of #{map}"
      end
    end
  end

  # A background walking between areas marks each area's cells in front, and a cell a slot told it,
  # written in each area, brings its mark: over one slot of tiles, or a slot an area.
  def test_cells_in_front_follow_the_area_showing_and_the_cells_written_there
    Dir.mktmpdir do |folder|
      [false, true].each do |own_tiles|
        program, = front_areas_game_and_file(folder, own_tiles: own_tiles)
        tiles = own_tiles ? "a slot of tiles an area" : "one slot of tiles"
        { NEAR_WRITTEN_PASS - 1 => [CELLS, "the first area"],
          NEAR_WRITTEN_PASS + 2 => [with_written(CELLS), "the first area, a cell written"],
          FAR_WALK_PASS + 2 => [FAR_CELLS, "the second area"],
          FAR_WRITTEN_PASS + 2 => [with_written(FAR_CELLS), "the second area, a cell written"] }.each do |frames, (cells, what)|
          screen = game_player.run(program, frames: frames).screen
          wanted = wanted_pixels(cells: cells)

          assert_equal wanted, shown_pixels(screen, wanted), "#{what}, over #{tiles}"
        end
      end
    end
  end

  # A background that does not ask draws every cell behind the sprites, whatever its map marks.
  def test_a_background_not_told_cells_in_front_draws_every_cell_behind_the_sprites
    Dir.mktmpdir do |folder|
      screen = game_player.run(front_game(folder, cells_in_front: nil), frames: 3).screen
      wanted = wanted_pixels(fronts: false)

      assert_equal wanted, shown_pixels(screen, wanted)
    end
  end
end

# Played on each console whose build draws a cell in front of the sprites and shows a second
# background over the first (the Color shows one): a plain background declared after the marked
# one covers its other cells and not those in front.
module PackCellsInFrontUnderABackgroundTests
  include PackCellsInFrontFieldGames

  def test_cells_in_front_stay_over_a_background_declared_after_theirs
    Dir.mktmpdir do |folder|
      [false, true].each do |walker|
        game = covered_game(folder, walker: walker)
        wanted = covered_pixels(walker: walker)
        [1, 4].each do |frames|
          screen = game_player.run(game, frames: frames).screen

          assert_equal wanted, shown_pixels(screen, wanted), "frame #{frames}, #{walker ? 'a' : 'no'} sprite"
        end
      end
    end
  end

  # A background declared four frames after the marked one is not on the screen before then.
  def test_a_background_put_up_later_does_not_show_before_it_is_put_up
    Dir.mktmpdir do |folder|
      game = covered_game(folder, walker: false, frames_before_floor: 4)
      # Alone, the marked background shows every cell, and the backdrop where a cell draws nothing.
      marked_alone = covered_pixels(walker: false).to_h do |(x, y), _|
        tile, = CELLS.fetch(((y / 8) * ACROSS) + (x / 8))
        place = PLACES.fetch(tile).fetch(((y % 8) * 8) + (x % 8))
        [[x, y], place.zero? ? 0 : BANKS.fetch(0).fetch(place)]
      end
      [1, 2, 3].each do |frames|
        screen = game_player.run(game, frames: frames).screen

        assert_equal marked_alone, shown_pixels(screen, marked_alone), "frame #{frames}"
      end
      wanted = covered_pixels(walker: false)
      screen = game_player.run(game, frames: 7).screen

      assert_equal wanted, shown_pixels(screen, wanted)
    end
  end

  def test_a_later_backgrounds_marked_cells_do_not_show_before_it_is_put_up
    Dir.mktmpdir do |folder|
      program, behind, later = later_marked_game(folder)
      [1, 2, 3, 7].each do |frames|
        screen = game_player.run(program, frames: frames).screen
        wanted = later_marked_pixels(behind, later, both: frames > LATE_PASS)

        assert_equal wanted, shown_pixels(screen, wanted), "frame #{frames}"
      end
    end
  end

  # A sprite that moves leaves behind what was up when it was there, and nothing of a background
  # put up since.
  def test_a_moving_sprite_leaves_nothing_of_a_background_not_put_up_yet
    program = moving_sprite_game
    red = VBlank::Graphics::Color.resolve(:red)

    (1..3).each do |frames|
      screen = game_player.run(program, frames: frames).screen
      reds = (0...64).select { |x| screen.pixel(x, 3) == red }

      assert_empty reds, "the top row at frame #{frames}"
    end
    assert_equal red, game_player.run(program, frames: 7).screen.pixel(100, 3), "the background, once put up"
  end

  # A scene's status bar coming down puts the backgrounds every screen shows up again, and the
  # cells in front stay over the one declared after theirs.
  def test_cells_in_front_stay_over_a_later_background_after_a_scene_change
    Dir.mktmpdir do |folder|
      game = covered_game(folder, walker: false, scenes: true)
      wanted = covered_pixels(walker: false)
      screen = game_player.run(game, frames: 8).screen

      assert_equal wanted, shown_pixels(screen, wanted)
    end
  end

  # A scrolled-to-nowhere pair: a marked background of empty cells but one, well away from the
  # sprite, and a later one of marked cells over the sprite, put up LATE_PASS frames in.
  private def later_marked_game(folder)
    behind = Array.new(32 * 32) { [0, false] }
    behind[(5 * 32) + 10] = [3, true]
    later = Array.new(32 * 32) { [0, false] }
    [0, 1, 32, 33].each { |at| later[at] = [3, true] }
    program = field_game(folder, [behind, later]) do |pack|
      background :behind, tiles: pack[:video], map: pack[:map0], colors: pack[:palette], across: 32,
                          cells_in_front: true
      image :walker, width: SPRITE_SIDE, height: SPRITE_SIDE, data: Array.new(SPRITE_SIDE * SPRITE_SIDE, SPRITE_COLOR)
      sprite :walker, at: SPRITE_AT
      LATE_PASS.times { wait_vblank }
      background :later, tiles: pack[:video], map: pack[:map1], colors: pack[:palette], across: 32,
                         cells_in_front: true
      game_loop { wait_vblank }
    end
    [program, behind, later]
  end

  # The pixels of the top left of the screen for the two maps of #later_marked_game, the later one
  # counted only with +both+: a marked cell's drawn pixel over the sprite, the sprite, or nothing.
  private def later_marked_pixels(behind, later, both:)
    left, top = SPRITE_AT
    (0...48).flat_map do |y|
      (0...96).map do |x|
        drawn = [(later if both), behind].compact.filter_map { |cells| map_pixel(cells, 32, x, y).first }.first
        under = x.between?(left, left + SPRITE_SIDE - 1) && y.between?(top, top + SPRITE_SIDE - 1)
        [[x, y], drawn || (under ? SPRITE_COLOR : 0)]
      end
    end.to_h
  end

  # A sprite that moves a cell a frame along the top row, and a background over that row put up
  # LATE_PASS frames in. No background scrolls or marks a cell, so the sprite is drawn over a kept
  # picture of the backgrounds.
  private def moving_sprite_game
    b = VBlank::Builder.new
    b.instance_eval do
      screen :tiled
      image(:brick, "#" => :red) { "########\n" * 8 }
      image(:ball, "#" => :white) { "########\n" * 8 }
      tiles :bricks, "#" => :brick
      background :floor, tiles: :bricks, map: Array.new(10, "  ") + ["##"]
      ball = sprite :ball, at: [0, 0]
      LATE_PASS.times do |pass|
        wait_vblank
        ball.x = 8 * (pass + 1)
      end
      background :late, tiles: :bricks, map: ["#" * 32]
      game_loop { wait_vblank }
    end
    b.finalize_program
    b.program
  end

  # The made-up map with its cells in front and a background of red all over declared after it,
  # and with +walker+ the sprite over both. +frames_before_floor+ waits that many frames before
  # the red background is put up. +scenes+ starts on a scene with a status bar of its own and
  # moves to one without on the third pass.
  private def covered_game(folder, walker:, frames_before_floor: 0, scenes: false)
    from = front_original(folder)
    b = VBlank::Builder.new
    b.instance_eval do
      screen :tiled
      pack = data_pack from: from, version: "1" do |slots|
        slots.tiles :video, at: TILES_AT, count: PLACES.length, colors: 16
        slots.colors :palette, at: COLORS_AT, count: 32
        slots.numbers :map, at: MAP_AT, count: CELLS.length, width: :half, signed: false
      end
      background :machine, tiles: pack[:video], map: pack[:map], colors: pack[:palette], across: ACROSS,
                           cells_in_front: true
      image(:floor, "#" => :red) { "########\n" * 8 }
      tiles :over, "#" => :floor
      frames_before_floor.times { wait_vblank }
      background :floor, tiles: :over, map: Array.new(32) { "#" * 32 }
      if walker
        image :walker, width: SPRITE_SIDE, height: SPRITE_SIDE, data: Array.new(SPRITE_SIDE * SPRITE_SIDE, SPRITE_COLOR)
        sprite :walker, at: SPRITE_AT
      end
      if scenes
        scene(:first) { status_bar :score, tiles: :over, map: ["####"], top: screen_height - 8 }
        scene(:second) {}
        stage = var :stage, 0
        passes = var :passes, 0
        game_loop do
          passes += 1
          stage = 1 if passes == 3
          case stage
          when 0 then call :first
          when 1 then call :second
          end
          wait_vblank
        end
      else
        game_loop { wait_vblank }
      end
    end
    b.finalize_program
    b.program
  end

  # A cell in front keeps its drawn pixels; everywhere else the background after it shows, under
  # the sprite where +walker+ puts one.
  private def covered_pixels(walker:)
    red = VBlank::Graphics::Color.resolve(:red)
    left, top = SPRITE_AT
    (0...16).flat_map do |y|
      (0...24).map do |x|
        tile, front = CELLS.fetch(((y / 8) * ACROSS) + (x / 8))
        place = PLACES.fetch(tile).fetch(((y % 8) * 8) + (x % 8))
        under = walker && x.between?(left, left + SPRITE_SIDE - 1) && y.between?(top, top + SPRITE_SIDE - 1)
        below = under ? SPRITE_COLOR : red
        [[x, y], front && !place.zero? ? BANKS.fetch(0).fetch(place) : below]
      end
    end.to_h
  end
end

# Played on each console whose build takes a background with cells in front on a painted screen
# (the Color).
module PackCellsInFrontOnAPaintedScreenTests
  include PackCellsInFrontGames

  # The painted picture stays where the background's cells draw nothing.
  def test_a_marked_background_on_a_painted_screen_leaves_the_painting
    Dir.mktmpdir do |folder|
      from = front_original(folder)
      b = VBlank::Builder.new
      b.instance_eval do
        screen :bitmap
        clear_screen BANKS.fetch(0).fetch(1)
        pack = data_pack from: from, version: "1" do |slots|
          slots.tiles :video, at: TILES_AT, count: PLACES.length, colors: 16
          slots.colors :palette, at: COLORS_AT, count: 32
          slots.numbers :map, at: MAP_AT, count: CELLS.length, width: :half, signed: false
        end
        background :machine, tiles: pack[:video], map: pack[:map], colors: pack[:palette], across: ACROSS,
                             cells_in_front: true
        game_loop { wait_vblank }
      end
      b.finalize_program
      screen = game_player.run(b.program, frames: 3).screen

      assert_equal BANKS.fetch(0).fetch(1), screen.pixel(100, 100)
    end
  end

  # ...and with a sprite shown over the painting (`over_picture: true`), which asks for no view to
  # be built again under it.
  def test_a_marked_background_on_a_painted_screen_leaves_the_painting_with_a_sprite_over_it
    Dir.mktmpdir do |folder|
      program = painted_sprite_game(folder)
      [1, 3].each do |frames|
        screen = game_player.run(program, frames: frames).screen

        assert_equal BANKS.fetch(0).fetch(1), screen.pixel(100, 100), "the painting at frame #{frames}"
        assert_equal VBlank::Graphics::Color.resolve(:green), screen.pixel(70, 70), "the square at frame #{frames}"
        assert_equal SPRITE_COLOR, screen.pixel(SPRITE_AT[0], SPRITE_AT[1]), "the sprite at frame #{frames}"
      end
    end
  end

  # A painted screen with a square on it, a marked background put up over the painting, and a
  # sprite over them both.
  private def painted_sprite_game(folder)
    from = front_original(folder)
    b = VBlank::Builder.new
    b.instance_eval do
      screen :bitmap
      clear_screen BANKS.fetch(0).fetch(1)
      fill_rect 60, 60, 20, 20, :green
      pack = data_pack from: from, version: "1" do |slots|
        slots.tiles :video, at: TILES_AT, count: PLACES.length, colors: 16
        slots.colors :palette, at: COLORS_AT, count: 32
        slots.numbers :map, at: MAP_AT, count: CELLS.length, width: :half, signed: false
      end
      background :machine, tiles: pack[:video], map: pack[:map], colors: pack[:palette], across: ACROSS,
                           cells_in_front: true
      image :walker, width: SPRITE_SIDE, height: SPRITE_SIDE, data: Array.new(SPRITE_SIDE * SPRITE_SIDE, SPRITE_COLOR)
      sprite :walker, at: SPRITE_AT, over_picture: true
      game_loop { wait_vblank }
    end
    b.finalize_program
    b.program
  end
end

# Played on each console whose build does not draw a cell in front of the sprites: the game is
# refused in words naming the console, by the checks a build of it for that console runs (the
# interpreter's run plays any console's game, so it is asked of them by hand).
module PackCellsInFrontRefusedTests
  include PackCellsInFrontGames

  def test_cells_in_front_of_the_sprites_are_refused_naming_the_console
    Dir.mktmpdir do |folder|
      built_for_console = front_game(folder).copy.tap { |program| program.console = game_console }
      error = assert_raises(VBlank::IR::Guardrails::ValidationError) do
        VBlank::IR::ProgramChecks.findings_for!(built_for_console).raise_on_error!
      end

      assert_includes error.message, "cells_in_front: true"
      assert_includes error.message, VBlank::Console.described(game_console).title
    end
  end

  def test_a_background_not_told_cells_in_front_is_played_with_every_cell_behind_the_sprites
    Dir.mktmpdir do |folder|
      screen = game_player.run(front_game(folder, cells_in_front: nil), frames: 3).screen
      wanted = wanted_pixels(fronts: false)

      assert_equal wanted, shown_pixels(screen, wanted)
    end
  end
end

# Played on each console whose build draws a sprite told `in_front: true` over the cells in front.
module PackSpritesInFrontTests
  include PackCellsInFrontGames

  # The sprite in front stays over the marked cells on the frame another background goes up, as on
  # every frame, though the interpreter paints the marked cells again after that background.
  def test_a_sprite_in_front_stays_over_the_cells_in_front_as_another_background_goes_up
    Dir.mktmpdir do |folder|
      program = front_game(folder, pointer: true, patch_after: LATE_PASS)
      (1..6).each do |frames|
        screen = game_player.run(program, frames: frames).screen
        wanted = wanted_pixels(pointer: true)

        assert_equal wanted, shown_pixels(screen, wanted), "frame #{frames}"
      end
    end
  end

  # A sprite in front is drawn over the cells in front as well as over the walker, though it was
  # declared first; through its see-through places the walker shows, or the cell in front over it.
  def test_a_sprite_in_front_is_drawn_over_the_cells_in_front
    Dir.mktmpdir do |folder|
      %i[console map_cells].each do |map|
        screen = game_player.run(front_game(folder, map: map, pointer: true), frames: 3).screen
        wanted = wanted_pixels(pointer: true)

        assert_equal wanted, shown_pixels(screen, wanted), "a map of #{map}"
      end
    end
  end

  # Two sprites in front take turns in front of each other a frame each, and each frame the one in
  # front covers every pixel under it, the cells in front's drawn pixels too.
  def test_two_sprites_in_front_take_turns_over_the_cells_in_front
    Dir.mktmpdir do |folder|
      program = turns_game(folder)
      shown = (4..7).map do |frames|
        screen = game_player.run(program, frames: frames).screen
        spots_under_sprites.map { |x, y| screen.pixel(x, y) }.uniq
      end

      shown.each { |colors| assert_equal 1, colors.length, "one sprite covers every pixel under it: #{colors.inspect}" }
      assert_includes [[POINTER_COLOR, HAND_COLOR], [HAND_COLOR, POINTER_COLOR]], shown.first(2).flatten
      assert_equal shown.first(2) * 2, shown, "the two take turns in front a frame each"
    end
  end
end

# Played on each console whose build does not draw a sprite over the cells in front: a sprite told
# `in_front: true` is refused in words naming the console.
module PackSpriteInFrontRefusedTests
  include PackCellsInFrontGames

  def test_a_sprite_in_front_is_refused_naming_the_console
    Dir.mktmpdir do |folder|
      built_for_console = front_game(folder, cells_in_front: nil, pointer: true).copy.tap { |program| program.console = game_console }
      error = assert_raises(VBlank::IR::Guardrails::ValidationError) do
        VBlank::IR::ProgramChecks.findings_for!(built_for_console).raise_on_error!
      end

      assert_includes error.message, "in_front: true"
      assert_includes error.message, VBlank::Console.described(game_console).title
    end
  end
end
