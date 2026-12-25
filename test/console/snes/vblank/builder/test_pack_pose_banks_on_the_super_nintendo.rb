# frozen_string_literal: true

require "test_helper"
require "stringio"
require "tmpdir"
require "scene_color_lists"
require "all/vblank/builder/test_pack_pose_bank_colors"

# Five banks of colours no other bank holds, for the made-up original, so each bank a pose draws
# from needs a set of colours of its own. The made-up original's own banks hold much the same
# colours and can share one.
module DistinctPoseBankColors
  # Eighty colours, no two alike, each as its three levels of red, green and blue.
  DISTINCT_LEVELS = Ractor.make_shareable(Array.new(80) { |at| [at % 8, (at / 8) % 2, 1 + (at / 16)] })

  private def copy_levels = DISTINCT_LEVELS

  # Bank +bank+ of those colours, as the screen shows them.
  private def distinct_bank(bank)
    DISTINCT_LEVELS[bank * 16, 16].map do |red, green, blue|
      MadeUpOriginalLayouts::WIDEN.(red) | (MadeUpOriginalLayouts::WIDEN.(green) << 5) | (MadeUpOriginalLayouts::WIDEN.(blue) << 10)
    end
  end
end

# A pose of the pieces of several banks (`image ..., banks:`) on every run that plays games as the
# Super Nintendo, beside what else takes a picture's colours there: another list, a see-through
# layer, and scenes that each bring in their own sets of colours. The games are
# test/all/vblank/builder/test_pack_pose_bank_colors.rb's made-up original.
class TestPackPoseBanksOnTheSuperNintendo < Minitest::Test
  include PackPoseBankColorGames
  include SceneColorLists
  include DistinctPoseBankColors

  RED = VBlank::Graphics::Color.resolve(:red)
  BLUE = VBlank::Graphics::Color.resolve(:blue)

  SWITCH_AT = 4

  # A list of two colours turned about, so a copy of a picture in it, drawn from a list of those
  # two, shares none of its tiles with the picture.
  FLASH = Ractor.make_shareable(
    [:transparent, *Array.new(15) { |place| VBlank::Graphics::Color.rgb(31, 31, place.odd? ? 31 : 0) }]
  )

  # Each piece names its own bank's set: where the piece of bank 1 is see-through, the piece of bank
  # 3 behind it shows in bank 3's colours.
  def test_overlapping_pieces_of_banks_that_need_a_set_each_are_drawn_in_their_own
    Dir.mktmpdir do |folder|
      program = game_of(folder, tiles: HALF_SEE_THROUGH) do |pack|
        image :overlapping, tiles: pack[:video], frame: pack[:frames].frame(OVERLAPPING, layout: FRAME), origin: ORIGIN,
                            colors: pack[:palette], banks: [1, 3]
        sprite :overlapping, at: [40, 40]
      end
      screen = game_player.run(program, frames: 4).screen

      assert_equal distinct_bank(1).fetch(HALF_SEE_THROUGH[0].first), screen.pixel(40, 40), "the front piece"
      assert_equal distinct_bank(3).fetch(HALF_SEE_THROUGH[1].first), screen.pixel(44, 40), "the piece behind, shown through"
      assert_equal distinct_bank(3).fetch(HALF_SEE_THROUGH[1].fetch(4)), screen.pixel(48, 40), "past the front piece"
    end
  end

  # Banks of four colours fit one set together, so `draw_with` swaps them by place (every run plays
  # that). In a game whose pictures made again for each list do not fit sprite memory, a copy is
  # its pose's own tiles in a set that keeps the list's places (Art#list_places_palette). The
  # build's log says it built the game so.
  def test_a_pose_of_small_banks_swaps_by_place_where_lists_share_their_pictures_tiles
    Dir.mktmpdir do |folder|
      program = two_tone_game(folder, big_pictures: 24)

      assert_match(/fits; .*shared_pose_tiles: true/, log_of_snes_build(program))
      assert_banks_drawn_in_two_tones(game_player.run(program, frames: 4).screen)
    end
  end

  # What a build of +program+ for the Super Nintendo writes in the log (VBlank.logger).
  private def log_of_snes_build(program)
    was = VBlank.logger
    VBlank.logger = VBlank::Logger.new(log = StringIO.new, level: :debug)
    VBlank::IR::Backends::SNES.new.build(program.copy.tap { |built| built.console = :snes })
    log.string
  ensure
    VBlank.logger = was
  end

  # A sprite of banks 1 and 3 of four colours drawn with a list of red for bank 1 and blue for bank
  # 3, below +big_pictures+ sprites of 32×32, each a picture of its own drawn with another list.
  private def two_tone_game(folder, big_pictures:)
    test = self
    game_of(folder, tile_colors: 4, platform: :gbc) do |pack|
      image :mixed, tiles: pack[:video], frame: pack[:frames].frame(IN_TWO_BANKS, layout: FRAME), origin: ORIGIN,
                    colors: pack[:shifted], banks: [1, 3]
      colors :two_tone, %i[transparent red red red transparent blue blue blue]
      mixed = sprite :mixed, at: [40, 200]
      mixed.draw_with :two_tone
      test.declare_big_pictures(self, big_pictures)
    end
  end

  # +count+ sprites of 32×32, each a picture of different tiles drawn with FLASH, declared in
  # +game+. Public, since a game's block calls back through it.
  def declare_big_pictures(game, count)
    game.colors(:first_list, SceneColorLists.full_list(1))
    game.colors(:flash_list, FLASH)
    count.times do |n|
      rng = Random.new(n)
      game.image(:"big_picture#{n}", width: 32, height: 32, colors: :first_list, places: Array.new(32 * 32) { rng.rand(1..15) })
      game.sprite(:"big_picture#{n}", at: [(n % 7) * 32, (n / 7) * 32]).draw_with(:flash_list)
    end
  end

  private def assert_banks_drawn_in_two_tones(screen)
    assert_equal [RED], colors_in(screen, 40, 200) - [0], "the piece of bank 1 takes the colours of places 1 to 3"
    assert_equal [BLUE], colors_in(screen, 48, 200) - [0], "the piece of bank 3 takes the colours of places 5 to 7"
  end

  # The console mixes only sprites drawn from the last four sets, so both banks' sets must be there.
  def test_a_see_through_pose_of_two_banks_is_mixed_as_the_interpreter_mixes_it
    Dir.mktmpdir do |folder|
      program = game_of(folder) do |pack|
        image :mixed, tiles: pack[:video], frame: pack[:frames].frame(IN_TWO_BANKS, layout: FRAME), origin: ORIGIN,
                      colors: pack[:palette], banks: [1, 3]
        image :ground_art, "#" => :red do
          "########\n" * 8
        end
        tiles :ground_set, "#" => :ground_art
        layers :deep, :ghosts
        layer(:deep) { background :ground, tiles: :ground_set, map: Array.new(32) { "#" * 32 } }
        layer(:ghosts, transparency: 50) { sprite :mixed, at: [40, 40] }
      end
      screen = game_player.run(program, frames: 4).screen

      [[0, 40, 1], [1, 48, 3]].each do |tile, left, bank|
        solid = distinct_bank(bank).fetch(TILES[tile].first)
        refute_includes [solid, RED], screen.pixel(left, 40), "the piece of bank #{bank} shows the floor through it"
      end
    end
  end

  # A tint and a fade are worked from the colours the sets hold, the banks' sets among them.
  def test_a_tint_and_a_fade_reach_both_banks_of_a_pose
    %i[tint fade].each do |effect|
      Dir.mktmpdir do |folder|
        program = game_of(folder) do |pack|
          image :mixed, tiles: pack[:video], frame: pack[:frames].frame(IN_TWO_BANKS, layout: FRAME), origin: ORIGIN,
                        colors: pack[:palette], banks: [1, 3]
          sprite :mixed, at: [40, 40]
          effect == :tint ? tint(:red, 50) : fade(:black, 50)
        end
        screen = game_player.run(program, frames: 4).screen

        [[0, 40, 1], [1, 48, 3]].each do |tile, left, bank|
          refute_equal distinct_bank(bank).fetch(TILES[tile].first), screen.pixel(left, 40), "#{effect} on bank #{bank}"
        end
      end
    end
  end

  # Fourteen sets of colours across two screens, seven of them on each: the build brings each
  # screen's own in as it takes over, the banks' sets among them.
  def test_a_pose_of_two_banks_keeps_its_banks_beside_scenes_of_many_lists
    switch = SWITCH_AT
    Dir.mktmpdir do |folder|
      program = game_of(folder, each_pass: -> {
        # `var`: this block is run in each pass, where a plain local starts again each time; `var`
        # keeps the number from one pass to the next.
        tick = var :tick, 0
        state = var :state, 0
        tick += 1
        state = 1 if tick == switch
        state = 0 if tick == switch * 3
        call({ 0 => :one, 1 => :two }, number: :state)
      }) do |pack|
        image :mixed, tiles: pack[:video], frame: pack[:frames].frame(IN_TWO_BANKS, layout: FRAME), origin: ORIGIN,
                      colors: pack[:palette], banks: [1, 3]
        first = (0...5).map { |n| SceneColorLists.declare_full_picture(self, n) }
        second = (8...15).map { |n| SceneColorLists.declare_full_picture(self, n) }
        scene(:one) do
          sprite :mixed, at: [40, 40]
          first.each_with_index { |name, at| sprite name, at: [at * 8, 0] }
        end
        scene(:two) { second.each_with_index { |name, at| sprite name, at: [at * 8, 0] } }
      end

      shown = game_player.run(program, frames: 3).screen
      assert_tile_drawn_in(distinct_bank(1), shown, 0, 40, 40, "the piece of bank 1 on the first screen")
      assert_tile_drawn_in(distinct_bank(3), shown, 1, 48, 40, "the piece of bank 3 on the first screen")
      other = game_player.run(program, frames: (SWITCH_AT * 2) + 2).screen
      assert_equal first_color(14), other.pixel(48, 0), "the second screen's last list"
      back = game_player.run(program, frames: (SWITCH_AT * 3) + 3).screen
      assert_tile_drawn_in(distinct_bank(3), back, 1, 48, 40, "the piece of bank 3 on the first screen again")
    end
  end
end
