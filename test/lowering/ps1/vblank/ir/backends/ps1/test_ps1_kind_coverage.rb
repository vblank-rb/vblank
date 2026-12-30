# frozen_string_literal: true

require "test_helper"
require "conformance_fixture"

# Every kind the IR has is one the PlayStation lowering makes (a row of its tables), one it says it
# does not make yet, by what it is part of, or one it refuses because a PlayStation cannot do it —
# and what it does not make is refused by name before anything is built.
class TestPS1KindCoverage < Minitest::Test
  Nodes = VBlank::IR::Nodes
  Portability = VBlank::IR::Portability
  PS1 = VBlank::IR::Backends::PS1
  Lowering = PS1::Lowering

  private def portable_kinds
    (Nodes.of_role(:statement) + Nodes.of_role(:value) + Nodes.of_role(:declaration))
      .reject { |kind| Portability.hardware_only?(kind) }
  end

  private def not_yet = Lowering::NOT_LOWERED_YET.values.flatten

  private def made = Lowering::STATEMENT_KINDS + Lowering::VALUE_KINDS

  # The kinds the answers refuse, as they say of the conformance fixture, which touches every kind:
  # the build refuses them by those words, so the lowering never meets one. With +leaves_unmade+,
  # only what a PlayStation cannot do at all.
  private def refused(leaves_unmade: false)
    VBlank::Console::Answers::PS1.refusals(ConformanceFixture.program.walk.to_a, VBlank::Console.described(:ps1),
                                           leaves_unmade: leaves_unmade)
                                .map { |refusal| refusal.node.kind }.uniq
  end

  # The verbs of a part's list, each a verb or a [verb, part] of one.
  private def verbs_listed(listed) = listed.map { |entry| Array(entry).first }

  # Read by the compiler, as a game is: some verbs (`spotlight`) work in no other.
  private def ps1_program(&game)
    VBlank.game("PS1KIND", consoles: %i[ps1], &game).program(console: :ps1)
  end

  # A game of a field of stripes on a screen drawn from tiles, then +play+ each pass.
  private def on_tiles(&play)
    proc do
      screen :tiled
      image(:stripe, "#" => :red, "." => :blue) { (["####...."] * 8).join("\n") }
      image(:hero, "#" => :green) { (["########"] * 8).join("\n") }
      tiles :ground, "#" => :stripe
      background :field, tiles: :ground, map: ["#" * 32] * 20
      instance_exec(&play)
    end
  end

  # A one-line game of each verb VERBS_NOT_MADE_YET lists.
  private def not_made_yet_games
    {
      spotlight: on_tiles { game_loop { spotlight at: [120, 80], radius: 40, dark: 75 } },
      iris_in: on_tiles { game_loop { iris_in } },
      iris_out: on_tiles { game_loop { iris_out } },
      iris_shut?: on_tiles { shut = 0; game_loop { shut = iris_shut? ? 1 : 0 } },
      tiles: proc do
        screen :tiled
        pixels = Array.new(32, 0, width: :byte)
        tag = tiles :tag, from: pixels, count: 1, colors: %i[transparent white red]
        background :front, tiles: :tag, map: [[1]]
        game_loop do
          pixels[0] = 1
          tag.changed
        end
      end,
      pulse: on_tiles { hero = sprite(:hero, at: [100, 60]); game_loop { pulse hero, to: 2 } },
      canvas: proc do
        screen :tiled
        board = canvas :board, width: 16, height: 8, colors: %i[transparent white black]
        background :front, tiles: :board, map: board.cells
        game_loop { board.clear :white }
      end,
      tile_pictures: proc do
        screen :tiled
        colors :pond, %i[transparent red blue]
        image :red_tile, width: 8, height: 8, colors: :pond, places: Array.new(64, 1)
        image :blue_tile, width: 8, height: 8, colors: :pond, places: Array.new(64, 2)
        water = tile_pictures :water, colors: :pond, tiles: { left: %i[red_tile blue_tile] }
        tiles :field, "l" => water[:left]
        background :ground, tiles: :field, map: ["ll"]
        game_loop { wait_vblank }
      end,
      sound_driver_clock: on_tiles { sound_driver interrupts_per_second: 60; game_loop { sound_driver_clock :timer } },
      save_var: on_tiles { best = save_var(:best, 0); game_loop { best += 1 } },
      save_data: on_tiles do
        hearts = 3
        file = save_data(:file) { keep hearts }
        game_loop do
          hearts = 3 if pressed(:a) # a write, so that hearts is a number the game keeps
          file[0].save
        end
      end,
      save_list: on_tiles do
        hearts = 3
        to_save = save_list
        to_save.keep hearts
        file = save_data(:file)
        to_save.keep_in file
        game_loop do
          hearts = 3 if pressed(:a) # a write, so that hearts is a number the game keeps
          file[0].save
        end
      end,
      saves_keep_everything: on_tiles do
        hearts = 3
        file = save_data(:file) { keep hearts }
        saves_keep_everything
        game_loop do
          hearts = 3 if pressed(:a) # a write, so that hearts is a number the game keeps
          file[0].save
        end
      end
    }
  end

  def test_the_not_yet_list_names_only_kinds_that_exist
    assert_empty not_yet - portable_kinds
  end

  # The page names the verbs that wait on each part the lowering does not make yet, and each is a verb
  # the answers table answers.
  def test_the_page_names_verbs_for_every_part_not_made_yet
    verbs = VBlank::Console::Answers::PS1::VERBS_NOT_MADE_YET

    assert_equal Lowering::NOT_LOWERED_YET.keys.sort, verbs.keys.sort
    assert_empty verbs_listed(verbs.values.flatten(1)) - VBlank::Console::Answers::PS1::ANSWERS.keys
  end

  # A one-line game of each verb the page says waits on a part is refused, naming that part, so the
  # page cannot keep a verb on the list after the build makes it, nor list a verb the build makes.
  def test_a_game_of_each_verb_not_made_yet_is_refused_naming_its_part
    verbs = VBlank::Console::Answers::PS1::VERBS_NOT_MADE_YET

    assert_empty verbs_listed(verbs.values.flatten(1)) - not_made_yet_games.keys
    not_made_yet_games.each do |verb, game|
      error = assert_raises(Lowering::NotMadeYet, "a game of `#{verb}`") { PS1.new.build(ps1_program(&game)) }

      assert_equal verbs.find { |_, listed| verbs_listed(listed).include?(verb) }.first, error.part, "the part `#{verb}` waits on"
    end
  end

  def test_no_kind_is_listed_twice
    assert_equal not_yet.uniq, not_yet
  end

  def test_every_kind_is_made_listed_or_refused
    assert_empty portable_kinds - made - not_yet - refused - %i[else]
  end

  def test_no_kind_is_both_made_and_not_made_yet
    assert_empty made & not_yet
  end

  # A kind the answers refuse only in part (a fade of part of the screen) is not made yet at all
  # while its whole is still to come; the day it is made it leaves this list, and the exemption.
  REFUSED_IN_PART_AND_NOT_MADE = %i[fade see_through].freeze

  def test_no_kind_is_both_refused_and_not_made_yet
    assert_empty((refused(leaves_unmade: true) & not_yet) - REFUSED_IN_PART_AND_NOT_MADE)
  end

  # The conformance fixture touches every kind, some of which a PlayStation cannot do, so building
  # it is refused, saying what the PlayStation cannot do.
  def test_the_whole_fixture_is_refused_saying_why
    error = assert_raises(PS1::LoweringError) { PS1.new.build(ConformanceFixture.program) }

    assert_match(/PlayStation/, error.message)
  end
end
