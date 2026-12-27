# frozen_string_literal: true

require "test_helper"

# Where each sprite's pictures went in sprite memory, scene by scene. The console keeps the
# pictures it draws sprites from in 32K of their own, and a game that runs out is told only the
# three biggest pictures of the fullest scene. This is the whole of it: every sprite of every
# scene, the tiles it was given, the pictures held there, whether it keeps all its pictures or one
# frame at a time, and which sprites share the same tiles — readable from Ruby, printable, and
# there on the error too, when the build stops because a scene does not fit.
#
# The interpreter has no sprite memory: it draws a sprite from its picture wherever that is. So
# this is the GBA lowering's report alone, and it lives with the reports read off a cartridge.
class TestSpriteMemoryMap < Minitest::Test
  INKS = (1..15).map { |i| Color.rgb(i * 2, 31 - (i * 2), 10) }.freeze
  PICTURES = (0...40).map { |n| :"art_#{n}" }.freeze

  # A 64x64 picture filling its square and differing from every other: 2048 bytes, 64 tiles of
  # sprite memory, stored the small way (fifteen colours).
  def self.art(number)
    (0...64).flat_map do |y|
      (0...64).map do |x|
        next INKS[(number >> (x % 8)) & 1] if y.zero?

        INKS[((x * 5) + (y * 3) + number) % 15]
      end
    end
  end

  TILES = 64 # one picture's tiles
  OBJ_START = 0x06010000 # where sprite memory starts on a screen drawn from tiles

  # A badge up in every scene. A play scene: a pool of three showing four pictures, and a boat
  # and a buoy showing the same picture. A menu scene: twelve statues and a hero walking through
  # eight pictures — 2K + 24K + 16K, too much, so the hero keeps one frame at a time.
  private def harbor
    art = ->(number) { TestSpriteMemoryMap.art(number) }
    VBlank.build("HARBOR", console: :gba, out: StringIO.new, err: StringIO.new) do
      screen :tiled
      PICTURES.each_with_index { |name, n| image name, width: 64, height: 64, data: art.call(n) }
      sprite :badge, facing: { still: :art_0 }, at: [0, 0]
      state = 0
      scene(:playing) do
        pool :gull, x: 0, y: 0, capacity: 3, frames: PICTURES[1..4], rate: 2
        sprite :boat, facing: { still: :art_5 }, at: [40, 40]
        sprite :buoy, facing: { still: :art_5 }, at: [120, 40]
      end
      scene(:menu) do
        PICTURES[6..17].each_with_index { |name, n| sprite :"statue_#{n}", facing: { still: name }, at: [n * 8, 40] }
        sprite :hero, frames: PICTURES[18..25], rate: 2, at: [100, 100]
      end
      game_loop do
        state += 1 if pressed(:a) # a write, so that state is a number the game keeps
        call({ 0 => :playing, 1 => :menu }, number: :state)
      end
    end
  end

  private def screens(memory) = memory.screens.to_h { |screen| [screen.scene, screen] }
  private def placed(screen, sprite) = screen.sprites.find { |entry| entry.sprite == sprite }

  # A game of the scenes given by name, each with so many sprites of a picture of its own, picked
  # as the block says in its game loop. Returns the cartridge and what its build report prints.
  private def scenes_of(counts, &loop_of)
    art = ->(number) { TestSpriteMemoryMap.art(number) }
    rom = VBlank.build("SCENES", console: :gba, out: StringIO.new, err: StringIO.new) do
      screen :tiled
      PICTURES.each_with_index { |name, n| image name, width: 64, height: 64, data: art.call(n) }
      drawn = 0
      counts.each do |name, count|
        theirs = PICTURES[drawn, count]
        drawn += count
        scene(name) do
          theirs.each_with_index { |picture, n| sprite :"#{name}_#{n}", facing: { still: picture }, at: [n * 8, 40] }
        end
      end
      instance_exec(&loop_of)
    end
    said = StringIO.new
    VBlank::Diagnostics::BuildReport.render(rom, out: said)
    [rom, said.string]
  end

  private def one_of_two
    proc do
      state = 0
      game_loop do
        state += 1 if pressed(:a)
        call({ 0 => :left, 1 => :right }, number: :state)
      end
    end
  end

  def test_scenes_that_fit_together_keep_places_of_their_own
    rom, said = scenes_of({ left: 4, right: 4 }, &one_of_two)

    left, right = screens(rom.sprite_memory).values_at(:left, :right)
    assert_equal [0, 4 * TILES], [left.own_from, right.own_from]
    assert_equal [:apart, :apart], [rom.sprite_memory.scene_pictures, rom.sprite_memory.scene_colors]
    assert_equal 8 * TILES * 32, rom.sprite_memory.used
    assert_match(/Between scenes: pictures kept apart, colors kept apart/, said)
  end

  # Sixteen pictures are all of the console's sprite memory, so two scenes of sixteen each fit
  # only by taking turns, as they did before scenes kept places of their own.
  def test_scenes_that_each_fill_sprite_memory_still_take_turns
    rom, said = scenes_of({ left: 16, right: 16 }, &one_of_two)

    left, right = screens(rom.sprite_memory).values_at(:left, :right)
    assert_equal [0, 0], [left.own_from, right.own_from]
    assert_equal [16 * TILES * 32] * 2, [left.used, right.used]
    assert_equal :shared, rom.sprite_memory.scene_pictures
    assert_match(/Between scenes: pictures take turns/, said)
  end

  # :left and :right are picked by one variable and :top by another, so only :top must keep
  # apart from them: there is room for that and not for three places.
  def test_scenes_that_cannot_all_keep_apart_keep_apart_from_those_up_with_them
    rom, = scenes_of({ left: 7, right: 7, top: 7, bottom: 0 }) do
      state = 0
      hud = :top
      game_loop do
        state += 1 if pressed(:a)
        call({ 0 => :left, 1 => :right }, number: :state)
        hud = :bottom if state == 9
        call hud
      end
    end

    left, right, top = screens(rom.sprite_memory).values_at(:left, :right, :top)
    assert_equal [0, 0, 7 * TILES], [left.own_from, right.own_from, top.own_from]
    assert_equal :partly_apart, rom.sprite_memory.scene_pictures
  end

  # :mode picks :play and :over, and :hud picks :clock, on two lines that each name a scene by a
  # variable. Only :play and :over take turns, so there is room for :clock apart from both.
  private def play_over_and_clock(order)
    scenes_of(order) do
      mode = :play
      hud = :clock
      t = 0
      game_loop do
        t += 1
        mode = :over if t == 9
        hud = :blank if t == 99
        call mode
        call hud
      end
    end
  end

  def test_scenes_picked_by_name_on_two_lines_keep_apart_only_from_those_up_with_them
    [{ play: 4, clock: 4, over: 12, blank: 0 }, { play: 4, over: 12, clock: 4, blank: 0 }].each do |order|
      rom, = play_over_and_clock(order)
      placed = screens(rom.sprite_memory).values_at(:play, :clock, :over).map(&:own_from)

      assert_equal :partly_apart, rom.sprite_memory.scene_pictures, order.inspect
      assert_equal 0, placed[0], order.inspect
      assert_equal 0, placed[2], order.inspect
      assert_equal 12 * TILES, placed[1], order.inspect
    end
  end

  # :over comes only after :clock may have gone, so it may meet :clock and may not. There is no
  # room to keep it apart, and the two up from the first pass keep apart all the same.
  def test_scenes_up_together_from_the_start_keep_apart_where_all_that_may_be_cannot
    rom, said = scenes_of({ play: 4, clock: 4, over: 16, blank: 0 }) do
      mode = :play
      hud = :clock
      t = 0
      game_loop do
        t += 1
        call mode
        call hud
        mode = :over if t == 9
        hud = :blank if t == 9
      end
    end

    assert_equal :together_apart, rom.sprite_memory.scene_pictures
    play, clock, over = screens(rom.sprite_memory).values_at(:play, :clock, :over).map(&:own_from)
    assert_equal [[0, 4 * TILES], 0], [[play, clock].sort, over]
    assert_match(/Between scenes: pictures kept apart for scenes up together from the start/, said)
  end

  def test_two_scenes_up_in_one_pass_that_share_are_named_in_the_report
    _, said = both_at_once(9)

    assert_match(/:play and :clock are up in one pass and share places, so one can be drawn with the other's/, said)
  end

  private def both_at_once(count)
    scenes_of({ play: count, clock: count, blank: 0 }) do
      mode = :play
      hud = :clock
      t = 0
      game_loop do
        t += 1
        call mode
        call hud
        mode = :blank if t == 99
        hud = :blank if t == 99
      end
    end
  end

  # A border is drawn from the last group of sprite colors. Two scenes of eight pictures of
  # fifteen colors each take all sixteen groups together, so one table of them would draw over
  # the border's.
  def test_scenes_keep_their_colors_out_of_the_borders_group
    inks = Array.new(16) { |n| Array.new(64) { |at| Color.rgb(n * 2, at % 15, 20) } }
    rom = VBlank.build("BORDERED", console: :gba, consoles: %i[gbc gba], variant: :color_screen,
                                   out: StringIO.new, err: StringIO.new) do
      screen :tiled
      inks.each_with_index { |data, n| image :"ink_#{n}", width: 8, height: 8, data: data }
      scene(:left) { 8.times { |n| sprite :"one_#{n}", facing: { still: :"ink_#{n}" }, at: [n * 8, 0] } }
      scene(:right) { 8.times { |n| sprite :"two_#{n}", facing: { still: :"ink_#{n + 8}" }, at: [n * 8, 80] } }
      state = 0
      game_loop do
        state += 1 if pressed(:a)
        call({ 0 => :left, 1 => :right }, number: :state)
      end
    end

    assert_equal :shared, rom.sprite_memory.scene_colors
  end

  def test_every_scene_lists_its_sprites_and_the_ones_up_in_every_scene
    playing, menu = screens(harbor.sprite_memory).values_at(:playing, :menu)

    assert_equal %i[badge boat buoy], playing.sprites.map(&:sprite) & %i[badge boat buoy]
    assert(playing.sprites.any? { |entry| entry.pictures == PICTURES[1..4] }, "the gulls, by the pictures they show")
    assert_includes menu.sprites.map(&:sprite), :badge, "what every scene shows is in every scene's list"
    assert_includes menu.sprites.map(&:sprite), :statue_11
  end

  # Each scene's tiles add up to the number the build checks against the console's 32K. The play
  # scene is the badge, the gulls' four pictures and the boat's one, which the buoy shares: six
  # pictures of 64 tiles. The menu is the badge, twelve statues and a frame of the hero: fourteen.
  def test_a_scenes_runs_add_up_to_what_it_uses
    playing, menu = screens(harbor.sprite_memory).values_at(:playing, :menu)

    [[playing, 6], [menu, 14]].each do |screen, pictures|
      assert_equal pictures * TILES * 32, screen.used, "scene #{screen.scene}"
      runs = screen.sprites.map { |entry| [entry.first_tile, entry.tiles] }.uniq
      assert_equal screen.used, runs.sum { |_, tiles| tiles * 32 }, "its runs, each once"
      assert_equal 0, screen.gaps, "pictures stored the small way leave no gaps"
    end
  end

  # What sharing saved: two of the three gulls show pictures the first holds (four apiece), and
  # the buoy shows the boat's.
  def test_sprites_showing_the_same_picture_share_its_tiles
    playing = screens(harbor.sprite_memory).fetch(:playing)
    boat = placed(playing, :boat)
    buoy = placed(playing, :buoy)

    assert_equal [boat.first_tile, boat.tiles], [buoy.first_tile, buoy.tiles]
    assert_equal TILES, boat.tiles
    assert_equal [:art_5], boat.pictures
    assert_equal [[:art_5, [boat.first_tile]]], boat.poses, "one picture, in one piece, where the run starts"
    assert_includes buoy.shares_with, :boat
    assert_equal ((2 * 4) + 1) * TILES * 32, playing.saved_by_sharing
  end

  # Sprites taking turns at rooms each take a room: nothing is saved, though they draw from one run.
  def test_sprites_taking_turns_at_shared_rooms_save_nothing
    art = ->(number) { TestSpriteMemoryMap.art(number) }
    poses = PICTURES.first(20)
    rom = VBlank.build("ROOMS", console: :gba, out: StringIO.new, err: StringIO.new) do
      screen :tiled
      poses.each_with_index { |name, n| image name, width: 64, height: 64, data: art.call(n) }
      shards = pool :shard, x: 0, y: 0, look: 0, capacity: 3, facing: poses.to_h { |name| [name, name] }
      game_loop { shards.each { |shard| shard.face poses, showing: shard.look } }
    end
    screen = rom.sprite_memory.screens.first
    shards = placed(screen, :shard)

    assert_equal :shared_rooms, shards.held
    assert_equal [3, 3 * TILES, TILES], [shards.count, shards.tiles, shards.tiles_alone]
    assert_equal 0, screen.saved_by_sharing
  end

  # The badge is up in every scene and sits first; a scene's own pictures start after it, and those
  # are the tiles written again as the scene takes over.
  def test_a_scene_says_where_its_own_tiles_start
    menu = screens(harbor.sprite_memory).fetch(:menu)

    assert_equal TILES, menu.own_from
    assert_equal 0, placed(menu, :badge).first_tile
    assert_operator placed(menu, :statue_0).first_tile, :>=, menu.own_from
  end

  def test_a_sprite_kept_to_one_frame_says_so_and_is_rewritten_as_it_runs
    menu = screens(harbor.sprite_memory).fetch(:menu)
    hero = placed(menu, :hero)
    statue = placed(menu, :statue_0)

    assert_equal :one_frame, hero.held
    assert_equal TILES, hero.tiles, "room for one frame"
    assert hero.rewritten?
    assert_equal :whole, statue.held
    refute statue.rewritten?
  end

  # A tile number can be laid against a reading of the running console's memory.
  def test_each_range_says_where_it_is_in_the_consoles_memory
    memory = harbor.sprite_memory
    badge = placed(screens(memory).fetch(:playing), :badge)

    assert_equal OBJ_START, memory.start
    assert_equal OBJ_START + (badge.first_tile * 32), badge.address
  end

  def test_the_map_prints
    map = harbor.sprite_memory.to_s

    assert_match(/scene :playing/, map)
    assert_match(/scene :menu/, map)
    assert_match(/all +boat: art_5 \(shared with buoy\)/, map)
    assert_match(/one frame +hero: art_18/, map)
    assert_match(/gull \(3 of them\)/, map, "a pool is one line")
  end

  # Too many still pictures in one scene: nothing to keep to one frame, and the build stops. The
  # error carries the same map, and the fullest scene's total is the number the message gives.
  def test_a_build_that_stops_on_sprite_memory_carries_the_map
    art = ->(number) { TestSpriteMemoryMap.art(number) }
    error = assert_raises(GBA::SpriteMemoryFull) do
      VBlank.build("CROWDED", console: :gba, out: StringIO.new, err: StringIO.new) do
        screen :tiled
        PICTURES.each_with_index { |name, n| image name, width: 64, height: 64, data: art.call(n) }
        sprite :badge, facing: { still: :art_0 }, at: [0, 0]
        state = 0
        scene(:gallery) do
          PICTURES[1..16].each_with_index { |name, n| sprite :"statue_#{n}", facing: { still: name }, at: [n * 8, 40] }
          pool :gull, x: 0, y: 0, capacity: 2, image: :art_17
        end
        game_loop do
          state += 1 if pressed(:a) # a write, so that state is a number the game keeps
          call({ 0 => :gallery }, number: :state)
        end
      end
    end
    gallery = screens(error.sprite_memory).fetch(:gallery)

    assert_includes error.message, "need #{gallery.used} bytes"
    assert_equal 18, gallery.sprites.size, "every statue, the gulls and the badge"
    assert_equal :sent_as_shown, placed(gallery, :gull).held, "as a finished build would say"
    assert_match(/scene :gallery/, error.sprite_memory.to_s)
  end
end
