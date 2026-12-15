# frozen_string_literal: true

require "test_helper"

# Above the game loop the code runs as Ruby, and Ruby takes any object as true. A game value tested
# bare, with no comparison, is such an object, so the build stops and names the line.
class TestSetupTestOnBareGameValue < Minitest::Test
  Counter = Struct.new(:hp)

  def test_an_if_on_a_var_above_the_loop_is_refused_naming_its_line
    refused_naming_its_line do
      VBlank.game("BAREIF", consoles: [game_console], plain_ruby: :compiled) do
        screen :bitmap
        flag = var :flag, 0
        if flag # tested
          clear_screen :red
        end
        game_loop {}
      end
    end
  end

  def test_an_unless_on_a_var_is_refused
    refused_naming_its_line do
      VBlank.game("BAREUNLESS", consoles: [game_console], plain_ruby: :compiled) do
        screen :bitmap
        flag = var :flag, 0
        clear_screen :red unless flag # tested
        game_loop {}
      end
    end
  end

  def test_a_ternary_on_a_var_is_refused
    refused_naming_its_line do
      VBlank.game("BARETERNARY", consoles: [game_console], plain_ruby: :compiled) do
        screen :bitmap
        flag = var :flag, 0
        clear_screen(flag ? :red : :blue) # tested
        game_loop {}
      end
    end
  end

  def test_a_while_on_a_var_is_refused
    refused_naming_its_line do
      VBlank.game("BAREWHILE", consoles: [game_console], plain_ruby: :compiled) do
        screen :bitmap
        flag = var :flag, 0
        while flag # tested
          break
        end
        game_loop {}
      end
    end
  end

  def test_an_and_on_a_var_is_refused
    refused_naming_its_line do
      VBlank.game("BAREAND", consoles: [game_console], plain_ruby: :compiled) do
        screen :bitmap
        flag = var :flag, 0
        shown = flag && :red # tested
        clear_screen shown
        game_loop {}
      end
    end
  end

  def test_an_or_on_a_var_is_refused
    refused_naming_its_line do
      VBlank.game("BAREOR", consoles: [game_console], plain_ruby: :compiled) do
        screen :bitmap
        flag = var :flag, 0
        shown = flag || :red # tested
        clear_screen shown
        game_loop {}
      end
    end
  end

  def test_a_not_on_a_var_is_refused
    refused_naming_its_line do
      VBlank.game("BARENOT", consoles: [game_console], plain_ruby: :compiled) do
        screen :bitmap
        flag = var :flag, 0
        clear_screen :red if !flag # tested
        game_loop {}
      end
    end
  end

  def test_an_if_on_the_field_of_a_struct_that_holds_a_var_is_refused
    refused_naming_its_line do
      VBlank.game("BAREFIELD", consoles: [game_console], plain_ruby: :compiled) do
        screen :bitmap
        counter = Counter.new(var(:hp, 3))
        clear_screen :red if counter.hp # tested
        game_loop {}
      end
    end
  end

  def test_an_if_on_the_x_of_a_sprite_is_refused
    refused_naming_its_line do
      VBlank.game("BARESPRITE", consoles: [game_console], plain_ruby: :compiled) do
        screen :bitmap
        image(:dot, "#" => :white) { "#" }
        ship = sprite(:dot, at: [4, 4])
        clear_screen :red if ship.x # tested
        game_loop {}
      end
    end
  end

  def test_a_test_on_a_plain_ruby_value_above_the_loop_still_builds
    game = VBlank.game("PLAINTRUTHY", consoles: [game_console], plain_ruby: :compiled) do
      screen :bitmap
      shown = :red
      nothing = nil
      lives = 3
      clear_screen :red if shown
      clear_screen :blue unless nothing
      clear_screen :red if lives
      clear_screen :red if !nothing && lives
      game_loop {}
    end

    assert_equal VBlank::Testing.shown(:red), game_player.run(game.program(console: game_console), frames: 2).screen.pixel(5, 5)
  end

  # The check looks when Ruby starts a line, so a test that the line may never reach is left to
  # Ruby.
  def test_a_ternary_that_the_line_never_reaches_still_builds
    game = VBlank.game("NEVERTERNARY", consoles: [game_console], plain_ruby: :compiled) do
      screen :bitmap
      flag = var :flag, 0
      first = :red
      shown = first || (flag ? :blue : :green)
      clear_screen shown
      game_loop {}
    end

    assert_equal VBlank::Testing.shown(:red), game_player.run(game.program(console: game_console), frames: 2).screen.pixel(5, 5)
  end

  def test_a_test_in_a_statement_that_a_plain_false_skips_still_builds
    game = VBlank.game("NEVERSKIP", consoles: [game_console], plain_ruby: :compiled) do
      screen :bitmap
      flag = var :flag, 0
      title = false
      clear_screen(flag ? :red : :blue) if title
      clear_screen :green
      game_loop {}
    end

    assert_equal VBlank::Testing.shown(:green), game_player.run(game.program(console: game_console), frames: 2).screen.pixel(5, 5)
  end

  # A sprite's `hide` records a statement, so the check must not call it to look at what it gives.
  def test_a_sprite_verb_on_the_left_of_an_or_is_recorded_once
    plain = VBlank.game("HIDEPLAIN", consoles: [game_console], plain_ruby: :compiled) do
      screen :bitmap
      image(:dot, "#" => :white) { "#" }
      ship = sprite(:dot, at: [4, 4])
      ship.hide
      game_loop {}
    end
    either = VBlank.game("HIDEPLAIN", consoles: [game_console], plain_ruby: :compiled) do
      screen :bitmap
      image(:dot, "#" => :white) { "#" }
      ship = sprite(:dot, at: [4, 4])
      done = ship.hide || 1
      game_loop {}
    end

    assert_equal plain.program(console: game_console).inspect, either.program(console: game_console).inspect
  end

  # A block on the line runs lines of its own that change what the left side held, after it was
  # read.
  def test_a_name_changed_by_a_block_on_its_own_line_still_builds
    game = VBlank.game("BLOCKCHANGE", consoles: [game_console], plain_ruby: :compiled) do
      screen :bitmap
      v = var :flag, 0
      x = nil
      y = x || [1, 2].each { |i| x = v }
      clear_screen :red if y
      game_loop {}
    end

    assert_equal VBlank::Testing.shown(:red), game_player.run(game.program(console: game_console), frames: 2).screen.pixel(5, 5)
  end

  def test_a_test_on_a_var_inside_the_game_loop_still_builds
    game = VBlank.game("INLOOP", consoles: [game_console], plain_ruby: :compiled) do
      screen :bitmap
      flag = var :flag, 1
      game_loop do
        clear_screen :red if flag
      end
    end

    game.program(console: game_console)
  end

  private

  # Builds what the block makes and asserts the refusal names the line in this file that ends in
  # `# tested`, and says what to do.
  def refused_naming_its_line(&block)
    error = assert_raises(VBlank::RubyCompiler::Refused) { block.call.program(console: game_console) }
    first_line = block.source_location.last
    marked = File.readlines(__FILE__).each_with_index.find { |text, number| number + 1 >= first_line && text.end_with?("# tested\n") }
    line = marked.last + 1

    assert_includes error.message, "test_setup_test_on_bare_game_value.rb:#{line}:"
    assert_match(/game_loop|scene/, error.message)
    assert_match(/To fix this/, error.message)
  end
end
