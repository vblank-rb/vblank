# frozen_string_literal: true

require "test_helper"
require "crowded_build_checks"

class CrowdedTitle < VBlank::Scene
  def update = draw_text("PRESS START TO PLAY", 4, 40, :white)
end

class PlainPlay < VBlank::Scene
  def update = draw_text("GO", 4, 80, :white)
end

class TestCrowdedSpriteRowsOnTheColor < Minitest::Test
  include CrowdedBuildChecks

  private def console = :gbc

  private def block_size = [8, 8]

  private def block_step = 12

  private def blocks_that_fit = 10

  private def pieces_past_limit = 11

  # A line written straight in the game loop is there on every pass, so its letters past ten are
  # never drawn.
  def test_words_written_on_every_pass_stop_the_build
    game = proc do
      screen :tiled
      game_loop { draw_text "PRESS START TO PLAY", 4, 40, :white }
    end

    finding = only_finding(game)
    assert_equal :error, finding.severity
    assert_match(/Row 4\d\b.*holds 16 sprite pieces.*draw the words into a `canvas`.*at most 10 letters/, finding.message)
  end

  # A scene that a button leaves shows its words until then.
  def test_words_on_every_pass_of_a_scene_stop_the_build
    assert_equal :error, only_finding(title_scene { pressed(:a) }).severity
  end

  # The same words where the build cannot know that they are ever on the screen.
  def test_words_that_may_never_show_are_only_warned_of
    left_at_once = proc do
      screen :tiled
      mode = :title
      scene(:title) do
        draw_text "PRESS START TO PLAY", 4, 40, :white
        mode = :play
      end
      scene(:play) {}
      game_loop { call mode }
    end
    after_next = proc do
      screen :tiled
      passes = 0
      game_loop do
        passes += 1
        next if passes < 500

        draw_text "PRESS START TO PLAY", 4, 40, :white
      end
    end
    under_a_test = proc do
      screen :tiled
      passes = 0
      game_loop do
        passes += 1
        draw_text "PRESS START TO PLAY", 4, 40, :white if passes > 500
      end
    end
    halted = proc do
      screen :tiled
      passes = 0
      game_loop do
        draw_text "PRESS START TO PLAY", 4, 40, :white
        passes += 1
        halt if passes > 0
      end
    end

    { left_at_once:, after_next:, under_a_test:, halted:, left_on_a_count: title_scene { |passes| passes > 0 } }.each do |name, game|
      finding = only_finding(game)

      assert_equal :warning, finding.severity, name
      assert_match(/can hold.*the text can lose pieces/, finding.message, name)
    end
  end

  # A `case` that runs scenes tests a copy of the game's variable, so the build follows that
  # variable: a scene it may never pick, or may leave with no button, is only warned of.
  def test_words_in_a_scene_the_game_may_not_show_are_only_warned_of
    {
      left_at_once: picked_scene { true },
      left_by_a_setting: picked_scene { |quick| quick == 1 },
      left_while_no_button: picked_scene { !held(:b) },
      left_by_a_button_or_else: picked_scene { |quick| held(:a) || quick == 1 },
      never_picked: picked_scene(start: 1) { pressed(:a) },
      left_where_a_button_is_not_down: picked_scene(in_else: true) { held(:a) }
    }.each do |name, game|
      finding = only_finding(game)

      assert_equal :warning, finding.severity, name
    end
  end

  def test_words_in_a_scene_that_only_a_button_leaves_stop_the_build
    {
      pressed: picked_scene { pressed(:start) },
      held_and_more: picked_scene { |quick| held(:a) && quick == 1 }
    }.each do |name, game|
      assert_equal :error, only_finding(game).severity, name
    end
  end

  def test_a_number_that_may_be_short_says_that_it_must_fill_its_places
    game = proc do
      screen :tiled
      score = 0
      game_loop do
        score += 1
        draw_number score, 4, 40, :white, digits: 12
      end
    end

    finding = only_finding(game)
    assert_equal :warning, finding.severity
    assert_match(/only if every number fills all its places/, finding.message)
  end

  # Eleven sprites of 16x16 are 44 pieces, and the sprite table holds 40: no row is crowded, and
  # pieces are never drawn.
  def test_sprites_past_the_sprite_table_stop_the_build
    finding = only_finding(table_of_sprites(11))

    assert_equal :error, finding.severity
    assert_match(/take 44 places in the sprite table\. A Game Boy Color holds 40\..*:block/, finding.message)
  end

  def test_sprites_that_fill_the_sprite_table_say_nothing
    assert_empty findings(table_of_sprites(10))
  end

  def test_sprites_that_can_pass_the_sprite_table_are_warned_of
    finding = only_finding(table_of_sprites(11, one_hides: true))

    assert_equal :warning, finding.severity
    assert_match(/can take 44 places in the sprite table/, finding.message)
  end

  private def title_scene(&leaves)
    proc do
      screen :tiled
      mode = :title
      passes = 0
      scene(:title) do
        draw_text "PRESS START TO PLAY", 4, 40, :white
        passes += 1
        mode = :play if instance_exec(passes, &leaves)
      end
      scene(:play) {}
      game_loop { call mode }
    end
  end

  # Two scenes picked by a `case` on the game's own number. The first has a crowded row, and the
  # game changes the number to the second where the block says, or in the else of it.
  private def picked_scene(start: 0, in_else: false, &leaves)
    proc do
      screen :tiled
      title = scene CrowdedTitle
      play = scene PlainPlay
      quick = setting(:quick, 1)
      st = start
      game_loop do
        if in_else
          if instance_exec(quick, &leaves)
            st = 0
          else
            st = 1
          end
        elsif instance_exec(quick, &leaves)
          st = 1
        end
        case st
        when 0 then title.update
        when 1 then play.update
        end
      end
    end
  end

  private def table_of_sprites(count, one_hides: false)
    test = self
    proc do
      screen :tiled
      image(:block, "#" => :red) { test.lit(16, 16).join("\n") }
      first = sprite :block0, image: :block, at: [0, 0]
      (1...count).each { |i| sprite :"block#{i}", image: :block, at: [(i % 5) * 24, (i / 5) * 40] }
      passes = 0
      game_loop do
        passes += 1
        first.hide if one_hides && passes > 60
      end
    end
  end
end
