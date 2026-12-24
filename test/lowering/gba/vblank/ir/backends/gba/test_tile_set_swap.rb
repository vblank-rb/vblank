# frozen_string_literal: true

require "test_helper"
require "stringio"

# What a second set of tiles costs the game loop, and where the work went instead.
#
# A background that walks between areas brings an area's tiles in as it arrives: the tiles,
# the colours they are drawn in, the map, and for a big map the cells around the view, all
# with the layers switched off. That is a lot of code, and it runs a handful of times an hour.
# The game loop is the code every frame of every screen passes through, and the first thing
# kept in the console's quick memory, so what the loop holds of this should be the question
# "is the set changing?" and a call — not the work itself, once for every background.
#
# What the two backends draw as an area arrives is in test/all/vblank/builder/test_big_maps.rb.
class TestTileSetSwap < Minitest::Test
  FRAME_ROUTINE = VBlank::Cartridge::BuildRecord::FRAME_ROUTINE

  # A ground and a layer of scenery over it, each with two maps bigger than the console's
  # grid, walked from one to the other with A and back with B. With +areas+ 2 each map is of
  # an area of its own, drawn from that area's set of tiles; with 1 both are of one area and
  # one set. +busywork+ adds a routine called every pass that does a little more work than
  # bringing a still view along does. +measured+ builds the way a game is built: placed by
  # what a run of it measured.
  private def walk(areas:, tinted: false, busywork: false, measured: false)
    VBlank.build("WALK#{areas}#{tinted ? 'T' : 'P'}", console: :gba, profile: measured, out: StringIO.new, err: StringIO.new) do
      screen :tiled
      image(:shrine_floor, "#" => :red) { (["#" * 8] * 8).join("\n") }
      image(:clearing_grass, "#" => :green) { (["#" * 8] * 8).join("\n") }
      image(:shrine_arch, "#" => :blue, "." => :transparent) { (["####...."] * 8).join("\n") }
      image(:clearing_tree, "#" => :white) { (["#" * 8] * 8).join("\n") }
      tiles :shrine, "#" => :shrine_floor
      tiles :clearing, "#" => :clearing_grass
      tiles :arches, "#" => :shrine_arch
      tiles :trees, "#" => :clearing_tree
      ground_map = (0...80).map { "#" * 100 }
      scenery_map = (0...80).map { ("#" * 50) + (" " * 50) }
      if areas == 2
        ground = background :ground, tiles: { shrine: :shrine, clearing: :clearing },
                                     map: { shrine: { hall: ground_map }, clearing: { glade: ground_map } }
        scenery = background :scenery, tiles: { shrine: :arches, clearing: :trees },
                                       map: { shrine: { hall_arch: scenery_map }, clearing: { glade_trees: scenery_map } }
      else
        ground = background :ground, tiles: :shrine, map: { hall: ground_map, glade: ground_map }
        scenery = background :scenery, tiles: :arches, map: { hall_arch: scenery_map, glade_trees: scenery_map }
      end
      where = 0
      # `var`: nothing reads it, and a plain number nothing reads is left out of the game.
      busy = var :busy, 0
      func(:busywork) { 16.times { busy += 1 } } if busywork
      tint :blue, 20 if tinted
      game_loop do
        where = 1 if held(:a)
        where = 0 if held(:b)
        call :busywork if busywork
        ground.show_map where
        scenery.show_map where
        ground.scroll_to 16, 8
        scenery.scroll_to 16, 8
      end
    end
  end

  # An area's tiles coming in is the longest thing a frame does, so the sprites hold still for that
  # frame, and the frame after moves them by the two steps. +ARRIVES+ is the pass the game walks.
  ARRIVES = 8

  # With +one_tileset+ both areas are drawn from the shrine's tiles, and only the map differs.
  private def sprite_over_walk(one_tileset: false)
    arrives = ARRIVES
    VBlank.build("WALKSPR", console: :gba, out: StringIO.new, err: StringIO.new) do
      screen :tiled
      image(:shrine_floor, "#" => :red) { (["#" * 8] * 8).join("\n") }
      image(:clearing_grass, "#" => :green) { (["#" * 8] * 8).join("\n") }
      tiles :shrine, "#" => :shrine_floor
      tiles :clearing, "#" => :clearing_grass
      ground = background :ground, tiles: { shrine: :shrine, clearing: one_tileset ? :shrine : :clearing },
                                   map: { shrine: { hall: ["#" * 32] }, clearing: { glade: ["#" * 32] } }
      hero = sprite :hero, at: [0, 40], facing: { floor: :shrine_floor }
      passes = 0
      game_loop do
        passes += 1
        hero.x += 1
        ground.show_map 1 if passes == arrives
      end
    end
  end

  def test_the_sprites_wait_a_frame_while_an_area_comes_in
    rom = sprite_over_walk
    reader = VBlank::Diagnostics::Verifier.new(rom, frames: 1, vars: rom.var_addresses)
    across = (1..(ARRIVES + 6)).map do
      reader.step
      reader.mem16(0x0700_0002) & 0x01FF
    end
    steps = across.each_cons(2).map { |before, after| after - before }

    assert_equal 1, steps.count(0), "the sprite held still once: #{across}"
    assert_equal 1, steps.count(2), "and caught up the frame after: #{across}"
    assert_equal steps.index(0) + 1, steps.index(2), across.to_s
  end

  # Two areas of one tileset are one set of tiles, so the walk is a copy of the map alone, and
  # the sprite steps on every frame.
  def test_the_sprites_keep_stepping_through_a_walk_between_areas_of_one_tileset
    rom = sprite_over_walk(one_tileset: true)
    reader = VBlank::Diagnostics::Verifier.new(rom, frames: 1, vars: rom.var_addresses)
    across = (1..(ARRIVES + 6)).map do
      reader.step
      reader.mem16(0x0700_0002) & 0x01FF
    end

    assert_equal [1], across.each_cons(2).map { |before, after| after - before }.uniq, across.to_s
    refute_includes rom.built.routines.keys.map { |name| words(name) }, "bringing background :ground another set of tiles"
  end

  private def game_loop_bytes(rom) = rom.built.routines.fetch(FRAME_ROUTINE).size

  private def words(name) = VBlank::Messages::MadeNames.words_for_made_name(name)

  # Asking whether the set is changing, and the call, for the two backgrounds together.
  A_QUESTION_AND_A_CALL_FOR_BOTH = 160

  # In a game that tints, the colours are worked out into a copy in the other memory (GBA::PaletteShadow), whose address
  # takes one instruction more to load than the colour memory's own.
  ONE_INSTRUCTION_FOR_THE_COPY = 4

  def test_a_second_set_of_tiles_costs_the_game_loop_a_question_and_a_call
    [false, true].each do |tinted|
      grown = game_loop_bytes(walk(areas: 2, tinted: tinted)) - game_loop_bytes(walk(areas: 1, tinted: tinted))

      assert_operator grown, :<=, A_QUESTION_AND_A_CALL_FOR_BOTH + (tinted ? ONE_INSTRUCTION_FOR_THE_COPY : 0),
                      "two sets of tiles made the game loop #{grown} bytes bigger#{' in a game that tints' if tinted}"
    end
  end

  # The work has not gone: it is in a routine of each background's own, which a report of
  # the finished cartridge can name.
  def test_bringing_a_set_in_is_a_routine_of_each_backgrounds_own
    routines = walk(areas: 2).built.routines.keys.map { |name| words(name) }

    assert_includes routines, "bringing background :ground another set of tiles"
    assert_includes routines, "bringing background :scenery another set of tiles"
  end

  VIEWS = ["bringing the view of background :ground along its map",
           "bringing the view of background :scenery along its map"].freeze

  # The two routines kept in the quick memory straight after the game loop are the views'.
  private def assert_views_right_behind_the_loop(kept)
    behind = kept.drop(kept.index(FRAME_ROUTINE) + 1).first(2).map { |name| words(name) || name.to_s }

    assert VIEWS == behind, "kept behind the game loop: #{behind.inspect}, of #{kept.inspect}"
  end

  # The view of a big map is brought along by a routine of the background's own, which the
  # scroll write and an area coming in both call. It is the game loop's own work, so it is
  # kept in the quick memory right behind the loop.
  def test_the_view_routines_are_kept_right_behind_the_game_loop
    assert_views_right_behind_the_loop(walk(areas: 2).built.placement.funcs)
  end

  # A build that measures its game weighs a routine by what a frame was measured to spend in
  # it, and the measuring is done with nobody playing: the view stands still, and bringing it
  # along is a few dozen instructions. Its real work is on the frame a whole view is filled.
  # So a routine that measured busier than the still view, and less busy than the loop, does
  # not go between the two, and cannot take the room the view had as part of the loop.
  def test_a_measured_build_keeps_them_there_ahead_of_a_routine_that_measured_busier
    rom = walk(areas: 2, busywork: true, measured: true)
    work = VBlank::Diagnostics::Profiler.survey_scenes(rom).work
    views = work.select { |name, _| VIEWS.include?(words(name)) }

    assert_equal 2, views.size
    views.each_value { |spent| assert_operator work.fetch(:busywork), :>, spent }
    assert_operator work.fetch(:busywork), :<, work.fetch(FRAME_ROUTINE)

    assert_views_right_behind_the_loop(rom.built.placement.funcs)
  end
end
