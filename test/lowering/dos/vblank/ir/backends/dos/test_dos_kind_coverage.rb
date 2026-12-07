# frozen_string_literal: true

require "test_helper"
require "conformance_fixture"

# Every kind the IR has is one DOS lowering makes (a row of its tables), one it says it
# does not make yet, by what it is part of, or one it refuses because DOS cannot do it —
# and what it does not make is refused by name before anything is built.
class TestDOSKindCoverage < Minitest::Test
  Nodes = VBlank::IR::Nodes
  Portability = VBlank::IR::Portability
  DOS = VBlank::IR::Backends::DOS
  Lowering = DOS::Lowering

  private def portable_kinds
    (Nodes.of_role(:statement) + Nodes.of_role(:value) + Nodes.of_role(:declaration))
      .reject { |kind| Portability.hardware_only?(kind) }
  end

  private def not_yet = Lowering::NOT_LOWERED_YET.values.flatten

  private def made = Lowering::STATEMENT_KINDS + Lowering::VALUE_KINDS

  # The kinds DOS cannot do at all, as its answers say of the conformance fixture,
  # which touches every kind: the build refuses them by those words, so the lowering never meets one.
  private def refused
    VBlank::Console::DOSAnswers.refusals(ConformanceFixture.program.walk.to_a, VBlank::Console.described(:dos))
                                .map { |refusal| refusal.node.kind }.uniq
  end

  def test_the_not_yet_list_names_only_kinds_that_exist
    assert_empty not_yet - portable_kinds
  end

  # The page names the verbs that wait on each part the lowering does not make yet, and each is a verb
  # the answers table answers.
  def test_the_page_names_verbs_for_every_part_not_made_yet
    verbs = VBlank::Console::DOSAnswers::VERBS_NOT_MADE_YET

    assert_equal Lowering::NOT_LOWERED_YET.keys.sort, verbs.keys.sort
    assert_empty verbs.values.flatten - VBlank::Console::DOSAnswers::ANSWERS.keys
  end

  # A game of the use of each verb that the page says waits on a part, played on a DOS build.
  private def not_made_yet_games
    paint = proc { |&play| proc { screen :bitmap; instance_exec(&play) } }
    tiled = proc do |&play|
      proc do
        screen :tiled
        image(:stripe, "#" => :red, "." => :blue) { (["####...."] * 8).join("\n") }
        tiles :ground, "#" => :stripe
        background :field, tiles: :ground, map: ["#" * 32] * 20
        instance_exec(&play)
      end
    end
    {
      draw_place: proc do
        screen :bitmap, tear_free: true
        image :tile, width: 8, height: 8, data: Array.new(64, 1)
        place(:wall) { face point(-1.0, 1.0, 2.0), point(1.0, 1.0, 2.0), point(1.0, -1.0, 2.0), point(-1.0, -1.0, 2.0), picture: :tile, on_picture: [[0, 0], [8, 0], [8, 8], [0, 8]] }
        eye = viewer :eye, at: [0.0, 0.0, 0.0]
        game_loop { draw_place :wall, seen_by: eye }
      end,
      spotlight: tiled.call { game_loop { spotlight at: [120, 80], radius: 40, dark: 75 } },
      iris_in: tiled.call { game_loop { iris_in } },
      iris_out: tiled.call { game_loop { iris_out } },
      iris_shut?: tiled.call { shut = var :shut, 0; game_loop { shut = iris_shut? ? 1 : 0 } },
      save_data: paint.call { stock = list :stock, capacity: 4; file = save_data(:file) { keep stock }; game_loop { file[0].save } },
      table_groups: paint.call { table :a, [1, 2]; levels = table_groups :levels, { 0 => %i[a] }; level = var :level, 0; game_loop { levels.load level } },
      noise: paint.call { enable_sound; game_loop { noise } },
      wave: paint.call { enable_sound; game_loop { wave :square, :C4 } },
      stop_wave: paint.call { enable_sound; game_loop { stop_wave } },
      sample: paint.call { enable_sound; clap = sample :clap, pcm: [0, 100, 0, -100] * 4, rate: 8000; game_loop { clap.play } },
      pulled: paint.call { pull = var :pull, 0; game_loop { pull = pulled(:l2) } },
      rumble: paint.call { game_loop { rumble frames: 5 } },
      background: tiled.call { field = background :cells, tiles: :ground, map: ["#" * 32] * 20; game_loop { field.restore_cells 1, 1, 4, 4 } },
      pool: paint.call { balls = pool :ball, capacity: 1, x: 0, y: 0, on_full: :stop; game_loop { balls.spawn x: 1, y: 1; balls.spawn x: 2, y: 2 } }
    }
  end

  # A game of each verb the page says waits on a part is refused, naming that part, so the page cannot
  # keep a verb on the list after the build makes it, and a verb that reaches a part is on the list.
  def test_a_game_of_each_verb_not_made_yet_is_refused_naming_its_part
    verbs = VBlank::Console::DOSAnswers::VERBS_NOT_MADE_YET

    assert_empty verbs.values.flatten - not_made_yet_games.keys
    not_made_yet_games.each do |verb, game|
      program = VBlank.game("DOSGAME", consoles: %i[dos], &game).program(console: :dos)
      error = assert_raises(Lowering::NotMadeYet, "a game of `#{verb}`") { DOS.new.build(program) }

      assert_equal verbs.find { |_, listed| listed.include?(verb) }&.first, error.part, "the part `#{verb}` waits on"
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
    assert_empty((refused & not_yet) - REFUSED_IN_PART_AND_NOT_MADE)
  end

  # The conformance fixture touches every kind, some of which DOS cannot do, so building
  # it is refused, saying what DOS cannot do.
  def test_the_whole_fixture_is_refused_saying_why
    error = assert_raises(DOS::LoweringError) { DOS.new.build(ConformanceFixture.program) }

    assert_match(/DOS/, error.message)
  end
end
