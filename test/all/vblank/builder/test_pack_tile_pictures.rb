# frozen_string_literal: true

require "test_helper"
require "pack_background_tests"

# The games these tests play, shared with the registry of games that read a data pack
# (test/pack_games.rb), which plays them with the pack left out too.
module PackTilePictureGames
  include PackBackgroundGames

  # The pictures the slot :belt holds, one tile each.
  BELT = [PLACES[3], PLACES[1], PLACES[2]].freeze
  # Cell 0 a still tile; the others name tile 2, which takes turns through BELT, plain, mirrored,
  # and upside down in bank 1.
  WORDS = [ADVANCE_CELL.(1), ADVANCE_CELL.(2), ADVANCE_CELL.(2, mirrored: true), ADVANCE_CELL.(2, bank: 1, upside_down: true)].freeze
  GENESIS_WORDS = [GENESIS_CELL.(1), GENESIS_CELL.(2), GENESIS_CELL.(2, mirrored: true),
                   GENESIS_CELL.(2, bank: 1, upside_down: true)].freeze
  BELT_AT = TILES_AT + (PLACES.length * 32)

  # A lair after a title, each scene in colours of its own, as a Genesis game's scenes are: three lists
  # the game changes take three of a Genesis's four palettes for good, so each scene's backgrounds
  # have the fourth, and the two scenes' together need two. The lair's map draws from four banks,
  # two of its cells naming tile 2 (in bank 0, and bank 1 upside down), which takes turns through
  # the belt's pictures; its other cells are still tiles of banks 0, 2 and 3. The lair's tiles draw
  # fourteen colours of its banks, and its belt's pictures no colour the still tile they stand for
  # does not, so the lair fits its one palette with the belt as without it.
  LAIR_MAP_AT = 0x20
  TITLE_MAP_AT = 0x30
  LAIR_COLORS_AT = 0x40
  TITLE_COLORS_AT = 0xC0
  LAIR_BANKS = 4
  TITLE_BANKS = 2
  LAIR_WORDS = [GENESIS_CELL.(1), GENESIS_CELL.(2), GENESIS_CELL.(3, bank: 2), GENESIS_CELL.(2, bank: 1, upside_down: true),
                GENESIS_CELL.(1, bank: 3)].freeze
  TITLE_WORDS = [GENESIS_CELL.(1), GENESIS_CELL.(3, bank: 1)].freeze
  # The passes the title is up for, and the lair's pass that shows the belt's second picture.
  TITLE_PASSES = 3
  LAIR_BELT_TURNS = 4

  # The blue level of each scene's colours, which keeps the lair's and the title's apart.
  SCENE_BLUES = { lair: 1, title: 2 }.freeze

  # The levels of place +place+ of bank +bank+ of +scene+'s colours slot: each its own red and
  # green, the Genesis's three bits, and black at place 0.
  def self.scene_bank_levels(scene, bank, place)
    return [0, 0, 0] if place.zero?

    number = (bank * 16) + place
    [number % 8, (number / 8) % 8, SCENE_BLUES.fetch(scene)]
  end

  def self.widened(levels)
    widen = MadeUpOriginalLayouts::WIDEN
    red, green, blue = levels
    widen.(red) | (widen.(green) << 5) | (widen.(blue) << 10)
  end

  def self.scene_color(scene, bank, place) = widened(scene_bank_levels(scene, bank, place))

  # The three lists the game changes, each a sprite's, and the set each is told to hold on even passes.
  CHANGING_LISTS = { sky: [5, 6], sea: [6, 6], sun: [7, 6] }.freeze

  VBlank::Testing::InRactors.share_constants(self)

  # The made-up Genesis original of the lair and the title: their maps, their banks and the tiles.
  private def lair_original(folder)
    tiles = [*PLACES, *BELT].map(&MadeUpOriginalLayouts::HIGH_HALF_FIRST).join
    copy = "\0".b * (TILES_AT + tiles.bytesize)
    copy[LAIR_MAP_AT, LAIR_WORDS.length * 2] = LAIR_WORDS.pack("n*")
    copy[TITLE_MAP_AT, TITLE_WORDS.length * 2] = TITLE_WORDS.pack("n*")
    { lair: [LAIR_COLORS_AT, LAIR_BANKS], title: [TITLE_COLORS_AT, TITLE_BANKS] }.each do |scene, (at, banks)|
      levels = (0...banks).flat_map { |bank| (0...16).map { |place| PackTilePictureGames.scene_bank_levels(scene, bank, place) } }
      copy[at, banks * 32] = GENESIS_COLORS.(levels)
    end
    copy[TILES_AT, tiles.bytesize] = tiles
    path = File.join(folder, "made_up.bin")
    File.binwrite(path, copy)
    VBlank::Original::Game.new(title: "Made Up", setting: "MADE_UP_ROM", env: { "MADE_UP_ROM" => path }, platform: :genesis,
                               settings_file: File.join(folder, "made_up.yml"),
                               releases: { "Test" => { "sha1" => Digest::SHA1.hexdigest(copy), "size" => copy.bytesize } })
  end

  # The title, then the lair with its belt, which shows its second picture from the lair's
  # LAIR_BELT_TURNS-th pass on.
  private def lair_game_and_file(folder, options: VBlank::Cartridge::Options.new, group_in_lair: false)
    from = lair_original(folder)
    game = compiled_evaluated(options) do
      screen :tiled
      pack = data_pack from: from, version: "1" do |slots|
        slots.tiles :video, at: TILES_AT, count: PLACES.length
        slots.tiles :belt, at: BELT_AT, count: BELT.length
        slots.numbers :lair_map, at: LAIR_MAP_AT, count: LAIR_WORDS.length, width: :half, signed: false
        slots.numbers :title_map, at: TITLE_MAP_AT, count: TITLE_WORDS.length, width: :half, signed: false
        slots.colors :lair_colors, at: LAIR_COLORS_AT, count: LAIR_BANKS * 16
        slots.colors :title_colors, at: TITLE_COLORS_AT, count: TITLE_BANKS * 16
      end
      CHANGING_LISTS.each_with_index do |(list, (red, blue)), at|
        colors list, [:black, PackTilePictureGames.widened([red, 1, blue]), PackTilePictureGames.widened([red, 3, blue])]
        colors :"#{list}_dusk", [:black, PackTilePictureGames.widened([red, 5, blue]), PackTilePictureGames.widened([red, 7, blue])]
        image list, width: 8, height: 8, data: Array.new(64) { |i| PackTilePictureGames.widened([red, (i % 8) < 4 ? 1 : 3, blue]) },
                    colors: list
        sprite(list, at: [100 + (at * 16), 40]).draw_with list
      end
      state = 0
      pass = 0
      tick = 0
      # Before both scenes: the title draws from the slot :video too, and is declared first. With
      # +group_in_lair+ it is declared at the top of the lair instead, before the lair's background.
      conveyor = tile_pictures :conveyor, tiles: { pack[:video].tile(2) => pack[:belt].tiles(0, across: BELT.length) } unless group_in_lair
      scene(:title) do
        background :sign, tiles: pack[:video], map: pack[:title_map], colors: pack[:title_colors], across: TITLE_WORDS.length
      end
      scene(:lair) do
        conveyor = tile_pictures :conveyor, tiles: { pack[:video].tile(2) => pack[:belt].tiles(0, across: BELT.length) } if group_in_lair
        background :machine, tiles: pack[:video], map: pack[:lair_map], colors: pack[:lair_colors], across: LAIR_WORDS.length
        tick += 1
        conveyor.show 1 if tick == LAIR_BELT_TURNS
      end
      game_loop do
        pass += 1
        CHANGING_LISTS.each_key { |list| recolor list, [:"#{list}_dusk"], showing: pass % 2 }
        state = 1 if pass == TITLE_PASSES
        call({ 0 => :title, 1 => :lair }, number: state)
      end
    end
    [game.program, game.made_data_pack_file]
  end

  # A map of +cells+ cells for #title_belt_game_and_file: still tiles in both banks and each way
  # turned, every third cell naming tile 2, which takes turns through the belt.
  def self.title_belt_words(cells)
    Array.new(cells) do |at|
      tile = (at % 3).zero? ? 2 : 1 + ((at / 3) % 3)
      GENESIS_CELL.(tile, bank: (at / 2) % 2, mirrored: (at % 4) == 1, upside_down: (at % 5) == 2)
    end
  end

  # A belt on a title's screen: a background of the made-up Genesis original whose map is +words+
  # (its map kept after its tiles, so it can be as long as a test wants), tile 2 taking turns through
  # the belt in both banks. With +in_other_lists+ each bank is drawn with two other lists of its own
  # in turn as the game plays, as a title's colours cycle; the registry plays it both ways. Gives back the
  # program and the pack file the build made (nil for a build that leaves its pack out). Public,
  # since PackStandInSizeTests builds it from an object of its own. +banks+ is how many banks of
  # sixteen colours its slot of colours holds, two or more; the map draws from the first two.
  def title_belt_game_and_file(folder, words:, in_other_lists: false, banks: 2, options: VBlank::Cartridge::Options.new)
    tiles = [*PLACES, *BELT].map(&MadeUpOriginalLayouts::HIGH_HALF_FIRST).join
    map_at = TILES_AT + tiles.bytesize
    copy = "\0".b * (map_at + (words.length * 2))
    levels = MadeUpOriginalLayouts::LEVELS
    copy[COLORS_AT, banks * 32] = GENESIS_COLORS.((0...banks).flat_map { |bank| levels.rotate(7 * bank) })
    copy[TILES_AT, tiles.bytesize] = tiles
    copy[map_at, words.length * 2] = words.pack("n*")
    path = File.join(folder, "made_up.bin")
    File.binwrite(path, copy)
    from = VBlank::Original::Game.new(title: "Made Up", setting: "MADE_UP_ROM", env: { "MADE_UP_ROM" => path }, platform: :genesis,
                                      settings_file: File.join(folder, "made_up.yml"),
                                      releases: { "Test" => { "sha1" => Digest::SHA1.hexdigest(copy), "size" => copy.bytesize } })
    lists = { other: OTHER, later: LATER }.transform_values { |colors| colors.each_with_index.map { |color, at| at.zero? ? :transparent : color } }
    game = compiled_evaluated(options) do
      screen :tiled
      pack = data_pack from: from, version: "1" do |slots|
        slots.tiles :video, at: TILES_AT, count: PLACES.length
        slots.tiles :belt, at: BELT_AT, count: BELT.length
        slots.numbers :map, at: map_at, count: words.length, width: :half, signed: false
        slots.colors :palette, at: COLORS_AT, count: banks * 16
      end
      lists.each { |name, colors| colors name, colors }
      belt = tile_pictures :belt, tiles: { pack[:video].tile(2) => pack[:belt].tiles(0, across: BELT.length) }
      title = background :title, tiles: pack[:video], map: pack[:map], colors: pack[:palette], across: 8
      tick = 0
      game_loop do
        tick += 1
        belt.show((tick / 2) % 3)
        title.draw_with({ palette_0: %i[other later], palette_1: %i[later other] }, showing: tick % 3) if in_other_lists
        wait_vblank
      end
    end
    [game.program, game.made_data_pack_file]
  end

  # A Super Nintendo original whose moving cell is written by the game, as a retail game writes
  # its moving blocks into the arena when a stage starts: the map names only the still cell at tile
  # 0, and the cell at tile 2 (tiles 2, 3, 18 and 19, a 16x16 cell's four quarters) takes turns
  # through the belt, each quarter a picture further on than the one before. Its still quarters
  # are all one picture, which no picture of the belt's shows on all four, so a written cell that
  # stood still would show.
  WRITTEN_VIDEO = Array.new(20) { PLACES[0] }.tap do |video|
    [[0, 1], [1, 2], [16, 3], [17, 1], [2, 2], [3, 2], [18, 2], [19, 2]].each { |tile, places| video[tile] = PLACES[places] }
  end.freeze
  WRITTEN_KEYS = [2, 3, 18, 19].freeze
  WRITTEN_BELT_AT = TILES_AT + (WRITTEN_VIDEO.length * 32)
  # The cells the game writes on its first pass: at column 1 plain, at column 2 in bank 1, mirrored.
  WRITTEN_CELLS = [SNES_CELL.(2), SNES_CELL.(2, bank: 1, mirrored: true)].freeze
  WRITTEN_MAP = [SNES_CELL.(0), SNES_CELL.(0), SNES_CELL.(0)].freeze

  # The picture the quarter +quarter+ of the written cell shows while the group shows +picture+.
  def self.written_quarter(quarter, picture) = BELT.fetch((quarter + picture) % BELT.length)

  # The game: a scene whose background from the pack has WRITTEN_MAP, whose first pass writes
  # WRITTEN_CELLS with set_cell, and whose group shows picture (tick / 2) % 3 on every pass.
  private def written_cell_game_and_file(folder, options: VBlank::Cartridge::Options.new)
    tiles = [*WRITTEN_VIDEO, *BELT].map(&MadeUpOriginalLayouts::FOUR_PLANES).join
    from = original(folder, :snes, tiles, WRITTEN_MAP)
    game = compiled_evaluated(options) do
      screen :tiled
      pack = data_pack from: from, version: "1" do |slots|
        slots.tiles :video, at: TILES_AT, count: WRITTEN_VIDEO.length, colors: 16
        slots.tiles :belt, at: WRITTEN_BELT_AT, count: BELT.length, colors: 16
        slots.numbers :map, at: MAP_AT, count: WRITTEN_MAP.length, width: :half, signed: false
        slots.colors :palette, at: COLORS_AT, count: 32
      end
      keys = WRITTEN_KEYS.each_with_index.to_h do |tile, quarter|
        [pack[:video].tile(tile), Array.new(BELT.length) { |picture| pack[:belt].tile((quarter + picture) % BELT.length) }]
      end
      blocks = tile_pictures :blocks, tiles: keys
      tick = 0
      where = 0
      scene :stage do
        arena = background :arena, tiles: pack[:video], map: pack[:map], colors: pack[:palette], across: WRITTEN_MAP.length,
                                    cell: 16, set_cells: WRITTEN_CELLS
        tick += 1
        if tick == 1
          arena.set_cell 1, 0, WRITTEN_CELLS[0]
          arena.set_cell 2, 0, WRITTEN_CELLS[1]
        end
        blocks.show((tick / 2) % 3)
      end
      game_loop do
        where += 1 if pressed(:start) # a write, since scenes are picked by a number the game changes
        call({ 0 => :stage }, number: where)
      end
    end
    [game.program, game.made_data_pack_file]
  end

  # A world of many rooms whose tiles take turns, over a slot of colours in sixteen banks, as a
  # port's field is: ROOM_COUNT rooms, each a map of its own over one slot of tiles, and
  # ROOM_KEYS of those tiles taking turns through the belt's three pictures, each key a picture
  # further on than the one before. Room +room+'s map is ROOM_ACROSS cells naming keys in banks 0
  # and 1, turned each way, then the still tile 0.
  ROOM_COUNT = 12
  ROOM_KEYS = 12
  ROOM_BANKS = 16
  ROOM_ACROSS = 4
  ROOM_COLORS_AT = 0x40
  ROOM_TILES_AT = ROOM_COLORS_AT + (ROOM_BANKS * 32)
  ROOM_BELT_AT = ROOM_TILES_AT + ((ROOM_KEYS + 1) * 32)
  ROOM_MAPS_AT = ROOM_BELT_AT + (BELT.length * 32)

  # The key a room's cell +at+ names (1 to ROOM_KEYS), and the cell: [tile, bank, mirrored, upside down].
  def self.room_cell(room, at)
    return [0, 0, false, false] if at == ROOM_ACROSS - 1

    [1 + ((room + at) % ROOM_KEYS), at % 2, at == 1, at == 2]
  end

  # The game walking the rooms, a room a pass from the second on, its keys showing picture
  # (tick / 2) % 3. Hands back the program and the pack file the build made.
  private def rooms_belt_game_and_file(folder, options: VBlank::Cartridge::Options.new)
    copy = "\0".b * (ROOM_MAPS_AT + (ROOM_COUNT * ROOM_ACROSS * 2))
    copy[ROOM_COLORS_AT, ROOM_BANKS * 32] = Array.new(ROOM_BANKS) { |bank| MadeUpOriginalLayouts::PALETTE.rotate(bank) }.flatten.pack("v*")
    copy[ROOM_TILES_AT, (ROOM_KEYS + 1) * 32] = [PLACES[1], *Array.new(ROOM_KEYS, PLACES[2])].map(&LOW_HALF_FIRST).join
    copy[ROOM_BELT_AT, BELT.length * 32] = BELT.map(&LOW_HALF_FIRST).join
    ROOM_COUNT.times do |room|
      words = Array.new(ROOM_ACROSS) do |at|
        tile, bank, mirrored, upside_down = PackTilePictureGames.room_cell(room, at)
        ADVANCE_CELL.(tile, bank: bank, mirrored: mirrored, upside_down: upside_down)
      end
      copy[ROOM_MAPS_AT + (room * ROOM_ACROSS * 2), ROOM_ACROSS * 2] = words.pack("v*")
    end
    path = File.join(folder, "made_up_rooms.bin")
    File.binwrite(path, copy)
    from = VBlank::Original::Game.new(title: "Made Up", setting: "MADE_UP_ROM", env: { "MADE_UP_ROM" => path }, platform: :gba,
                                      settings_file: File.join(folder, "made_up.yml"),
                                      releases: { "Test" => { "sha1" => Digest::SHA1.hexdigest(copy), "size" => copy.bytesize } })
    rooms = Array.new(ROOM_COUNT) { |room| :"room_#{room}" }
    game = compiled_evaluated(options) do
      screen :tiled
      pack = data_pack from: from, version: "1" do |slots|
        slots.tiles :video, at: ROOM_TILES_AT, count: ROOM_KEYS + 1
        slots.tiles :belt, at: ROOM_BELT_AT, count: BELT.length
        slots.colors :palette, at: ROOM_COLORS_AT, count: ROOM_BANKS * 16
        rooms.each_with_index do |room, at|
          slots.numbers :"#{room}_map", at: ROOM_MAPS_AT + (at * ROOM_ACROSS * 2), count: ROOM_ACROSS, width: :half, signed: false
        end
      end
      keys = (1..ROOM_KEYS).to_h do |key|
        [pack[:video].tile(key), Array.new(BELT.length) { |picture| pack[:belt].tile((key + picture) % BELT.length) }]
      end
      belt = tile_pictures :belt, tiles: keys
      world = background :world, tiles: pack[:video], colors: pack[:palette],
                                 map: rooms.to_h { |room| [room, pack[:"#{room}_map"].as_map(across: ROOM_ACROSS)] }
      tick = 0
      game_loop do
        tick += 1
        belt.show((tick / 2) % 3)
        rooms.drop(1).each_with_index { |room, at| world.show_map room if tick == at + 2 }
      end
    end
    [game.program, game.made_data_pack_file]
  end

  # A game of the made-up original for +platform+ whose map is +words+, its tile 2 taking turns
  # through the slot :belt. +step+ is run every pass, handed the group and a count of passes. With
  # +inside_scene+ the background is declared in the scene that shows it, the group outside it. With
  # +second_key+ tile 3 takes turns too, through the same pictures one further on.
  private def belt_game_and_file(folder, platform: :gba, words: WORDS, options: VBlank::Cartridge::Options.new, inside_scene: false,
                                 second_key: false, &step)
    layout = platform == :genesis ? MadeUpOriginalLayouts::HIGH_HALF_FIRST : LOW_HALF_FIRST
    from = original(folder, platform, [*PLACES, *BELT].map(&layout).join, words)
    game = compiled_evaluated(options) do
      pack = data_pack from: from, version: "1" do |slots|
        slots.tiles :video, at: TILES_AT, count: PLACES.length
        slots.tiles :belt, at: BELT_AT, count: BELT.length
        slots.numbers :map, at: MAP_AT, count: words.length, width: :half, signed: false
        slots.colors :palette, at: COLORS_AT, count: 32
      end
      keys = { pack[:video].tile(2) => pack[:belt].tiles(0, across: BELT.length) }
      keys[pack[:video].tile(3)] = Array.new(BELT.length) { |at| pack[:belt].tile((at + 1) % BELT.length) } if second_key
      belt = tile_pictures :belt, tiles: keys
      tick = 0
      if inside_scene
        where = 0
        scene :play do
          screen :tiled
          background :world, tiles: pack[:video], map: pack[:map], colors: pack[:palette], across: words.length
          tick += 1
          step.call(belt, tick)
        end
        game_loop do
          where += 1 if pressed(:start) # a write, since scenes are picked by a number the game changes
          call({ 0 => :play }, number: where)
        end
      else
        screen :tiled
        background :world, tiles: pack[:video], map: pack[:map], colors: pack[:palette], across: words.length
        game_loop do
          tick += 1
          step.call(belt, tick)
        end
      end
    end
    [game.program, game.made_data_pack_file]
  end
end

# A tile of a background from the data pack taking turns through pictures of another slot
# (Builder::PackTilePictures), as a retail game rewrites a tile of its video memory while the map
# stays still: the conveyor of a machine, water at the edge of a lake. The answer key is the made-up
# data itself: every cell naming the tile shows the picture shown, in the cell's own bank and turn.
class TestPackTilePictures < Minitest::Test
  include PackTilePictureGames

  private def belt_game(...) = Dir.mktmpdir { |folder| belt_game_and_file(folder, ...).first }

  # Whether every drawn pixel of the cell at column +cell+ is +places+ in +bank+, turned as asked.
  # +color_of+ is handed a bank and a place and answers the colour.
  private def assert_cell_shows(screen, cell, places, bank, mirrored: false, upside_down: false, why: nil,
                                color_of: ->(at_bank, place) { BANKS.fetch(at_bank).fetch(place) })
    8.times do |y|
      8.times do |x|
        place = places.fetch(((upside_down ? 7 - y : y) * 8) + (mirrored ? 7 - x : x))
        next if place.zero?

        assert_equal color_of.(bank, place), screen.pixel((cell * 8) + x, y), "#{why}: the pixel (#{x}, #{y}) of cell #{cell}"
      end
    end
  end

  # Cell 0 shows its still tile, and cells 1 to 3 picture +picture+ of the belt, each its own way.
  private def assert_belt_shows(screen, picture, why)
    assert_cell_shows(screen, 0, PLACES[1], 0, why: why)
    assert_cell_shows(screen, 1, BELT[picture], 0, why: why)
    assert_cell_shows(screen, 2, BELT[picture], 0, mirrored: true, why: why)
    assert_cell_shows(screen, 3, BELT[picture], 1, upside_down: true, why: why)
  end

  private def screen_after(program, frames) = game_player.run(program, frames: frames).screen

  def test_the_tile_shows_the_first_picture_from_the_start
    assert_belt_shows(screen_after(belt_game { |_, _| nil }, 2), 0, "from the start")
  end

  def test_one_word_changes_every_cell_of_the_tile_on_the_next_frame
    program = belt_game { |belt, tick| belt.show 1 if tick == 3 }

    assert_belt_shows(screen_after(program, 2), 0, "before")
    assert_belt_shows(screen_after(program, 6), 1, "after")
  end

  def test_the_number_can_be_worked_out_as_the_game_runs
    program = belt_game { |belt, tick| belt.show((tick / 2) % 3) }

    # After an odd number of frames the pass shown and the one before it named the same picture.
    [3, 5, 7, 9].each { |frames| assert_belt_shows(screen_after(program, frames), (frames / 2) % 3, "after #{frames} frames") }
  end

  def test_a_number_naming_no_picture_changes_nothing
    program = belt_game do |belt, tick|
      belt.show 2 if tick == 2
      belt.show 3 if tick == 4
      belt.show(-1) if tick == 5
    end

    assert_belt_shows(screen_after(program, 8), 2, "after 3 and -1")
  end

  # A Genesis original keeps its tiles the left pixel in the high half of a byte, and its cells
  # in its own layout.
  def test_a_genesis_originals_tile_takes_turns_through_its_pictures
    program = belt_game(platform: :genesis, words: GENESIS_WORDS) { |belt, tick| belt.show 2 if tick == 3 }

    assert_belt_shows(screen_after(program, 2), 0, "before")
    assert_belt_shows(screen_after(program, 6), 2, "after")
  end

  # Two tiles of one group, each through its own pictures, turned by one word.
  def test_two_tiles_of_a_group_take_turns_together
    words = [ADVANCE_CELL.(3), *WORDS.drop(1), ADVANCE_CELL.(3, bank: 1, mirrored: true)]
    program = belt_game(words: words, second_key: true) { |belt, tick| belt.show 1 if tick == 3 }

    [[2, 0], [6, 1]].each do |frames, picture|
      screen = screen_after(program, frames)
      other = BELT[(picture + 1) % BELT.length]
      assert_cell_shows(screen, 0, other, 0, why: "after #{frames} frames")
      assert_cell_shows(screen, 1, BELT[picture], 0, why: "after #{frames} frames")
      assert_cell_shows(screen, 4, other, 1, mirrored: true, why: "after #{frames} frames")
    end
  end

  def test_a_tile_two_groups_name_is_refused
    error = refusal do |pack|
      tile_pictures :belt, tiles: { pack[:video].tile(2) => pack[:belt].tiles(0, across: 3) }
      tile_pictures :lake, tiles: { pack[:video].tile(2) => pack[:belt].tiles(0, across: 3) }
    end

    assert_match(/one group/, error.message)
  end

  def test_a_background_declared_in_a_scene_shows_the_picture_shown
    program = belt_game(inside_scene: true) { |belt, tick| belt.show 1 if tick == 6 }

    assert_belt_shows(screen_after(program, 5), 0, "before")
    assert_belt_shows(screen_after(program, 10), 1, "after")
  end

  # The belt takes turns in the lair, a scene of its own colours after the title's, its still cells
  # beside it showing their own banks: the belt's runs are drawn in the colours the lair already
  # has, and take none of the palettes the title and the lists keep.
  def test_a_belt_in_a_scene_of_its_own_colours_takes_turns = assert_lair_belt_takes_turns(group_in_lair: false)

  # The title's body is built first and draws from the slot too, and the group reaches the lair's
  # background alone.
  def test_a_group_declared_in_the_lair_after_the_titles_background_takes_turns
    assert_lair_belt_takes_turns(group_in_lair: true)
  end

  private def assert_lair_belt_takes_turns(group_in_lair:)
    program = Dir.mktmpdir { |folder| lair_game_and_file(folder, group_in_lair: group_in_lair).first }
    lair = ->(bank, place) { PackTilePictureGames.scene_color(:lair, bank, place) }
    title = ->(bank, place) { PackTilePictureGames.scene_color(:title, bank, place) }

    screen = screen_after(program, TITLE_PASSES - 1)
    assert_cell_shows(screen, 0, PLACES[1], 0, why: "the title", color_of: title)
    assert_cell_shows(screen, 1, PLACES[3], 1, why: "the title", color_of: title)
    [[TITLE_PASSES + LAIR_BELT_TURNS - 2, 0], [TITLE_PASSES + LAIR_BELT_TURNS + 3, 1]].each do |frames, picture|
      screen = screen_after(program, frames)
      why = "after #{frames} frames"
      assert_cell_shows(screen, 0, PLACES[1], 0, why: why, color_of: lair)
      assert_cell_shows(screen, 1, BELT[picture], 0, why: why, color_of: lair)
      assert_cell_shows(screen, 2, PLACES[3], 2, why: why, color_of: lair)
      assert_cell_shows(screen, 3, BELT[picture], 1, upside_down: true, why: why, color_of: lair)
      assert_cell_shows(screen, 4, PLACES[1], 3, why: why, color_of: lair)
    end
  end

  # A belt drawn with other lists of colours: the background's banks are drawn with lists of the
  # game's own, a list a pass in turn, and the cells naming the moving tile show its picture in the
  # list shown, as its still cells do.
  def test_a_belt_drawn_with_other_lists_shows_its_pictures_in_them
    words = PackTilePictureGames.title_belt_words(24)
    program = Dir.mktmpdir { |folder| title_belt_game_and_file(folder, words: words, in_other_lists: true).first }
    lists = [OTHER, LATER]

    (2..9).each do |frames|
      screen = screen_after(program, frames)
      # The pass whose numbers the framework drew the background's colours and the belt from.
      tick = frames - framework_drawing_lag
      shown = tick % 3
      next if shown == 2

      picture = (tick / 2) % 3
      bank_0, bank_1 = lists.fetch(shown), lists.fetch(1 - shown)
      why = "after #{frames} frames"
      assert_cell_shows(screen, 0, BELT[picture], 0, why: "#{why}, the belt in bank 0", color_of: ->(_, place) { bank_0.fetch(place) })
      assert_cell_shows(screen, 1, PLACES[1], 0, mirrored: true, why: "#{why}, a still tile in bank 0",
                                                  color_of: ->(_, place) { bank_0.fetch(place) })
      assert_cell_shows(screen, 6, BELT[picture], 1, why: "#{why}, the belt in bank 1", color_of: ->(_, place) { bank_1.fetch(place) })
    end
  end

  # A cell the map never names, written with set_cell at the scene's start, takes turns with the
  # group: each of its four quarters, in its own bank and turn, as the cell the map names stays still.
  def test_a_cell_written_with_set_cell_takes_turns_with_the_group
    program = Dir.mktmpdir { |folder| written_cell_game_and_file(folder).first }

    [3, 5, 7, 9].each do |frames|
      picture = (frames / 2) % 3
      screen = screen_after(program, frames)
      why = "after #{frames} frames"
      assert_big_cell_shows(screen, 0, [PLACES[1], PLACES[2], PLACES[3], PLACES[1]], 0, why: "#{why}, the map's cell")
      quarters = Array.new(4) { |quarter| PackTilePictureGames.written_quarter(quarter, picture) }
      assert_big_cell_shows(screen, 16, quarters, 0, why: why)
      assert_big_cell_shows(screen, 32, quarters, 1, mirrored: true, why: "#{why}, mirrored in bank 1")
    end
  end

  # Every drawn pixel of the 16x16 cell at (+at_x+, 0) whose quarters are +quarters+ (top left, top
  # right, bottom left, bottom right), drawn from +bank+ and turned whole.
  private def assert_big_cell_shows(screen, at_x, quarters, bank, why:, mirrored: false)
    16.times do |y|
      16.times do |x|
        seen_x = mirrored ? 15 - x : x
        place = quarters.fetch(((y / 8) * 2) + (seen_x / 8)).fetch(((y % 8) * 8) + (seen_x % 8))
        next if place.zero?

        assert_equal BANKS.fetch(bank).fetch(place), screen.pixel(at_x + x, y), "#{why}: the pixel (#{x}, #{y}) of the cell at #{at_x}"
      end
    end
  end

  # A world of many rooms whose tiles take turns, built with its pack left out, fits the console's
  # memory. Which banks and turns the maps name is in the file, so each room holds a run of every
  # key turned every way for every bank. Every one of those runs shows the same pictures, so they
  # show them from one list: the group's pictures once, not once for each room and bank, which
  # would be more than the console's roomier memory.
  def test_many_rooms_of_tiles_taking_turns_fit_the_console_built_with_the_pack_left_out
    program = Dir.mktmpdir do |folder|
      rooms_belt_game_and_file(folder, options: VBlank::Cartridge::Options.new(console: :gba, for_computer: true, pack_at_start: true)).first
    end
    errors = VBlank::IR::ProgramChecks.findings_for!(program).errors

    assert_empty errors.map(&:message)
  end

  # The Color keeps a group's pictures in the cartridge and copies a picture straight from there in
  # the blank (GBC::Lowering::TileRuns), so a group holds no work memory there, however it is
  # built. The memory check counts the lists the build makes, so it counts none for a group's runs:
  # not the shell's one list shared by every run, and not the all-in-one build's list for each.
  def test_a_group_of_the_pack_costs_the_color_no_work_memory_for_its_pictures
    [VBlank::Cartridge::Options.new(console: :gbc, consoles: %i[gbc], for_computer: true, pack_at_start: true),
     VBlank::Cartridge::Options.new(console: :gbc, consoles: %i[gbc], for_computer: true)].each do |options|
      program = Dir.mktmpdir { |folder| rooms_belt_game_and_file(folder, options: options).first }
      counted = VBlank::IR::Guardrails::Checks::IwramBudget.new.count(program)
      groups = counted.users.select { |user| user.label.start_with?("tile_pictures") }

      assert_empty groups.map { |user| [user.label, user.bytes] }, "pack_at_start: #{options.pack_at_start.inspect}"
    end
  end

  private def refusal(&declares)
    Dir.mktmpdir do |folder|
      from = original(folder, :gba, [*PLACES, *BELT].map(&LOW_HALF_FIRST).join, WORDS)
      assert_raises(ArgumentError) do
        b = VBlank::Builder.new
        b.instance_eval do
          screen :tiled
          pack = data_pack from: from, version: "1" do |slots|
            slots.tiles :video, at: TILES_AT, count: PLACES.length
            slots.tiles :belt, at: BELT_AT, count: BELT.length
            slots.numbers :map, at: MAP_AT, count: WORDS.length, width: :half, signed: false
            slots.colors :palette, at: COLORS_AT, count: 32
          end
          instance_exec(pack, &declares)
        end
        b.finalize_program
      end
    end
  end

  def test_a_group_declared_after_a_background_that_draws_its_tiles_is_refused
    error = refusal do |pack|
      background :world, tiles: pack[:video], map: pack[:map], colors: pack[:palette], across: 4
      tile_pictures :belt, tiles: { pack[:video].tile(2) => pack[:belt].tiles(0, across: 3) }
    end

    assert_match(/before/, error.message)
  end

  # In a scene the same order is refused: the group comes after that scene's own background.
  def test_a_group_declared_in_a_scene_after_that_scenes_background_is_refused
    error = refusal do |pack|
      scene(:play) do
        background :world, tiles: pack[:video], map: pack[:map], colors: pack[:palette], across: 4
        tile_pictures :belt, tiles: { pack[:video].tile(2) => pack[:belt].tiles(0, across: 3) }
      end
      state = 0
      game_loop do
        state += 1 if pressed(:start) # a write, since scenes are picked by a number the game changes
        call({ 0 => :play }, number: state)
      end
    end

    assert_match(/before/, error.message)
  end

  def test_colors_given_with_tiles_from_the_pack_are_refused
    error = refusal do |pack|
      colors :pond, %i[transparent red]
      tile_pictures :belt, colors: :pond, tiles: { pack[:video].tile(2) => pack[:belt].tiles(0, across: 3) }
    end

    assert_match(/bank/, error.message)
  end

  def test_tiles_from_the_pack_with_different_numbers_of_pictures_are_refused
    error = refusal do |pack|
      tile_pictures :belt, tiles: { pack[:video].tile(2) => pack[:belt].tiles(0, across: 3),
                                    pack[:video].tile(3) => pack[:belt].tiles(0, across: 2) }
    end

    assert_match(/different numbers of pictures/, error.message)
  end

  def test_a_key_of_several_tiles_is_refused
    error = refusal do |pack|
      tile_pictures :belt, tiles: { pack[:video].tiles(2, across: 2) => pack[:belt].tiles(0, across: 3) }
    end

    assert_match(/one tile/, error.message)
  end
end
