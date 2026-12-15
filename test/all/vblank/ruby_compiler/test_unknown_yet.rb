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

# A part like UnknownYetWords that puts nothing on the screen.
class UnknownYetCount
  def initialize(list)
    list << 1
  end

  def width = 3
end

# A scene whose words are made by a part its initialize makes.
class UnknownYetTitle < VBlank::Scene
  def initialize(made) = @words = UnknownYetWords.new(self, made)
  def width = @words.width
  def update = nil
end

# A scene with nothing of its own.
class UnknownYetPlay < VBlank::Scene
  def update = nil
end

# A part whose method holds two lines the compiler refuses.
class UnknownYetRefusing
  def initialize(name) = @name = name

  def twice
    @seen = @name.swapcase.size
    @name.squeeze.size
  end

  def hashed(given)
    @last = given.hash
    1
  end

  def made
    @seen = @name.swapcase
    7
  end
end

# A scene whose update holds a line the compiler refuses.
class UnknownYetRefusingScene < VBlank::Scene
  def initialize(name)
    @name = name
    @n = 0
  end

  def update = @n += @name.hash.size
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
        repeat(1) { name.hash }
        7 / 0 # rubocop:disable Lint/Void -- setup's own error
        game_loop { name.hash }
      end
    end

    assert_match(/divided by 0/, error.message)
    assert_raises(VBlank::IR::InvariantError) do
      built_program(:compiled) do
        name = "ab"
        define_singleton_method(:finalize_program) { raise VBlank::IR::InvariantError, "a fault" }
        game_loop { name.hash }
        func(:late) { screen }
      end
    end
  end

  # Every line refused in one build is named, each once, in the order of the file whatever order the walk met them in:
  # in a block, a `func`, a scene, a method of a part called twice and a scene class's `update`, and two in one method.
  def test_every_refused_line_is_named_in_one_build
    error = assert_raises(VBlank::RubyCompiler::Refused) do
      built_program(:compiled) do
        m = 0
        name = "ab"
        part = UnknownYetRefusing.new(name)
        func(:other) { m += name.tr("a", "b").size }
        scene(:title) { m += name.tr("b", "a").size }
        refusing = UnknownYetRefusingScene
        scene refusing, name
        game_loop do
          m += 1 if name.hash == 195
          call :other
          m += part.twice
          m += part.twice
          call :title
          m += name.squeeze.size
        end
      end
    end

    lines = error.message.scan(/test_unknown_yet\.rb:(\d+): /).flatten.map(&:to_i)
    assert_equal 7, lines.size, error.message
    assert_equal lines.sort.uniq, lines, error.message
    assert_match(/\A7 lines of game code cannot run on the console\./, error.message)
  end

  # A line of a method refused for two kinds of value it is handed is one line, named once.
  def test_a_line_refused_for_two_kinds_is_named_once
    error = assert_raises(VBlank::RubyCompiler::Refused) do
      built_program(:compiled) do
        m = 0
        part = UnknownYetRefusing.new("ab")
        game_loop do
          m += part.hashed("ab")
          m += part.hashed([1, 2])
        end
      end
    end

    assert_match(/\Atest_unknown_yet\.rb:\d+: `hash` on String/, error.message)
    refute_match(/lines of game code/, error.message)
  end

  # A refused line of a method a `once` made as the game plays calls keeps the advice the `once` adds.
  def test_a_refused_line_in_a_method_a_played_once_calls_keeps_its_advice
    refused("a method a once calls", /in a `once` that runs while the game plays/, on: :compiled) do
      k = 0
      m = 0
      part = UnknownYetRefusing.new("ab")
      game_loop do
        k += 1
        m = once { part.made } if k > 1
      end
    end
  end

  # A line that reads a local only a refused line sets is not named as well: it can run where that line can.
  def test_a_line_reading_a_refused_lines_local_is_not_named
    error = assert_raises(VBlank::RubyCompiler::Refused) do
      built_program(:compiled) do
        m = 0
        name = "ab"
        game_loop do
          k = name.hash.size
          m += k
        end
      end
    end

    assert_match(/\Atest_unknown_yet\.rb:\d+: `hash` on String/, error.message)
    refute_match(/which a line that cannot run sets/, error.message)
  end

  # A routine the refused line never reached is missing from the rest, and the line is named all the same.
  def test_the_first_line_is_named_over_what_it_leaves_undone
    refused("a routine left out", /`hash` on String/, on: :compiled) do
      m = 0
      name = "ab"
      game_loop do
        m += 1 if name.hash == 195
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
    game = VBlank.game("WORDS", consoles: %i[gba gbc snes genesis ps1 dos], plain_ruby: :compiled) do
      screen :tiled
      state = 0
      m = 0
      n = 0
      title = scene UnknownYetTitle, made
      play = scene UnknownYetPlay
      game_loop do
        if state == 0
          title.update
          n += title.width
          m += 1
          state = 1 if m > 2
        else
          play.update
          n += 100 * made.size
        end
      end
    end

    player = game_player.run(game.checked_program(err: StringIO.new, for_computer: false, console: game_console), frames: 4)
    assert_equal [3, 109], [player[:m], player[:n]]
    assert_equal [1], made
  end

  # A scene part made with `||=` is kept in a local that the lines after it read (its width) as the
  # part, and is made once, as Ruby makes it, where the scene's `case` picks scenes. Played on the
  # interpreter by name. A part that draws text there is refused
  # (test_text_made_once_in_a_scene.rb), so this one only counts.
  def test_a_part_kept_in_a_local_by_or_equals_in_a_scene
    made = []
    game = VBlank.game("WORDS", consoles: %i[gba], plain_ruby: :compiled) do
      state = 0
      m = 0
      n = 0
      scene(:title) do
        words = (@words ||= UnknownYetCount.new(made))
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
