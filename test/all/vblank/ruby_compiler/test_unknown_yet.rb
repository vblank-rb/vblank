# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A part a scene keeps, which puts words on the scene's screen as it is made.
class UnknownYetWords
  def initialize(game, list)
    list << 1
    game.draw_text "A WORD", 0, 0, :white
  end

  def width = 3
end

# A build that does not know yet what the game changes reads it as setup left it, and a line of it can be refused,
# or a verb raise, for that alone. The rest of the game is still walked for what it changes, whichever line comes
# first (RubyCompiler.build_onces_known).
class TestUnknownYet < Minitest::Test
  include RubyAnswers

  def test_a_verb_given_the_last_of_an_array_a_later_routine_fills
    agrees("a verb, then the filling", reads: %i[m], passes: 3, on: COMPILER) do
      xs = []
      m = 0
      func(:show) { draw_rect_at xs.last, 0, 1, 1, :red }
      func(:grow) do
        xs.push 3
        xs.shift if xs.size > 2
        m += xs.last
      end
      game_loop do
        call :grow
        call :show
      end
    end
  end

  def test_a_line_refused_in_a_routine_before_the_one_that_changes_it
    agrees("a line, then the change", reads: %i[m n], passes: 3, on: COMPILER) do
      way = nil
      m = 0
      n = 0
      func(:show) { n += way.size > 2 ? 1 : 10 unless way.nil? || way.is_a?(Integer) }
      func(:turn) { way = m }
      game_loop do
        call :turn
        m += 1
        call :show
      end
    end
  end

  # An error of the compiler's own, or of the game's setup, is no line to leave out.
  def test_any_other_error_stands_at_once
    error = assert_raises(VBlank::IR::InvariantError) { built_program(:compiled) { keeping_walk_error { raise VBlank::IR::InvariantError, "a fault" } } }

    assert_equal "a fault", error.message
  end

  # ...and one after a line left out as much.
  def test_an_error_of_setup_after_a_line_left_out_stands
    error = assert_raises(ZeroDivisionError) do
      built_program(:compiled) do
        name = "ab"
        repeat(1) { name.reverse }
        7 / 0 # rubocop:disable Lint/Void -- setup's own error
        game_loop { name.reverse }
      end
    end

    assert_match(/divided by 0/, error.message)
    assert_raises(VBlank::IR::InvariantError) do
      built_program(:compiled) do
        name = "ab"
        define_singleton_method(:finalize_program) { raise VBlank::IR::InvariantError, "a fault" }
        game_loop { name.reverse }
        func(:late) { screen }
      end
    end
  end

  # The first line refused is the one named, whatever the rest of the game raises.
  def test_the_first_line_is_the_one_named
    refused("the first of two", /`reverse` on String/, on: :compiled) do
      m = 0
      name = "ab"
      func(:show) { m += 1 if name.reverse == "ba" }
      func(:other) { m += name.tr("a", "b").size }
      game_loop do
        call :show
        call :other
      end
    end
  end

  # A routine the refused line never reached is missing from the rest, and the line is named all the same.
  def test_the_first_line_is_named_over_what_it_leaves_undone
    refused("a routine left out", /`reverse` on String/, on: :compiled) do
      m = 0
      name = "ab"
      game_loop do
        m += 1 if name.reverse == "ba"
        func(:late) { m += 1 }
        call :late
      end
    end
  end

  # A scene's own words, made by a part setup makes for the scene, are refused in a build that does not know yet that
  # its `case` picks scenes. What the part's `initialize` changed is put back for the next build, so it is changed
  # once, as Ruby changes it.
  def test_a_part_of_a_scene_the_build_does_not_know_yet
    made = []
    game = VBlank.game("WORDS", consoles: %i[gba], plain_ruby: :compiled) do
      screen :tiled
      state = 0
      m = 0
      n = 0
      words = nil
      in_scene(:title) { words = UnknownYetWords.new(self, made) }
      scene(:title) do
        n += words.width
        m += 1
        state = 1 if m > 2
      end
      scene(:play) { n += 100 * made.size }
      game_loop do
        case state
        when 0 then call :title
        when 1 then call :play
        end
      end
    end

    player = game_player.run(game.checked_program(err: StringIO.new, for_computer: false), frames: 4)
    assert_equal [3, 109], [player[:m], player[:n]]
    assert_equal [1], made
  end

  # A local that a line the first build left out sets (a scene's part, made with `||=` where the scene's words are
  # refused until the build knows its `case` picks scenes) is not read as nil by the lines after it. Played on the
  # interpreter by name: the part's words show only while it is being made, which each console's drawing lag shows
  # differently.
  def test_a_local_a_line_left_out_sets
    made = []
    game = VBlank.game("WORDS", consoles: %i[gba], plain_ruby: :compiled) do
      screen :tiled
      state = 0
      m = 0
      n = 0
      scene(:title) do
        words = (@words ||= UnknownYetWords.new(self, made))
        n += words.width
        m += 1
        state = 1 if m > 2
      end
      scene(:play) { n += 100 * made.size }
      game_loop do
        case state
        when 0 then call :title
        when 1 then call :play
        end
      end
    end

    played = VBlank::IR::Backends::Reference.new.run(game.checked_program(err: StringIO.new, for_computer: false), frames: 4)
    assert_equal [3, 109], [played[:m], played[:n]]
    assert_empty made
  end
end
