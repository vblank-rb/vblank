# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A verb of the game's called by its bare name in a class of the game's own: in Ruby it is no method
# of that class, so the build stops, and the message shows the lines to write
# (RubyCompiler::BareVerbRefusal). Each class here comes in the form that is refused and in the form
# that its message shows, which builds.
module BareVerbParts
  class BareBall
    def initialize(x)
      @x = x
    end

    def draw = draw_rect_at(@x, 10, 4, 4, :red)
    def draw_again = self.draw_rect_at(@x, 10, 4, 4, :red) # rubocop:disable Style/RedundantSelf -- what is tested
    def draw_misspelt = draw_rectt_at(@x, 10, 4, 4, :red)
    def every_third = every(3) { @x += 1 }
    def self.draw_one = draw_rect_at(1, 10, 4, 4, :red)
  end

  class KeepingBall
    def initialize(game, x)
      @game = game
      @x = x
    end

    def draw = @game.draw_rect_at(@x, 10, 4, 4, :red)
    def forgets = draw_rect_at(@x, 10, 4, 4, :red)
    def every_third = @game.every(3) { @x += 1 }
  end

  class HandedBall
    def initialize(x)
      @x = x
    end

    def draw(game) = game.draw_rect_at(@x, 10, 4, 4, :red)
    def self.draw_one(game) = game.draw_rect_at(1, 10, 4, 4, :red)
  end

  class DrawsAsMade
    def initialize = draw_rect_at(1, 10, 4, 4, :red)
  end

  BareSpot = Struct.new(:x) do
    def draw = draw_rect_at(x, 10, 4, 4, :red)
    def draw_misspelt = draw_rectt_at(x, 10, 4, 4, :red)
  end

  KeepingSpot = Struct.new(:game, :x) do
    def draw = game.draw_rect_at(x, 10, 4, 4, :red)
  end

  HandedSpot = Struct.new(:x) do
    def draw(game) = game.draw_rect_at(x, 10, 4, 4, :red)
  end

  # The verb is in a private method, two calls down.
  class HelpedBall
    def initialize(x) = @x = x

    def update
      @x += 0
      show
    end

    private def show = paint
    private def paint = draw_rect_at(@x, 10, 4, 4, :red)
  end

  class HandedHelpedBall
    def initialize(x) = @x = x

    def update(game)
      @x += 0
      show(game)
    end

    private def show(game) = paint(game)
    private def paint(game) = game.draw_rect_at(@x, 10, 4, 4, :red)
  end

  class DrawsInPlay
    def initialize(x)
      @x = x
      draw_rect_at(@x, 10, 4, 4, :red)
    end
  end

  class HandedDrawsInPlay
    def initialize(game, x)
      @x = x
      game.draw_rect_at(@x, 10, 4, 4, :red)
    end
  end

  # `game` is a parameter's name already.
  class Scored
    def initialize(x) = @x = x
    def draw(game) = draw_rect_at(@x + game, 10, 4, 4, :red)
  end

  class HandedScored
    def initialize(x) = @x = x
    def draw(the_game, game) = the_game.draw_rect_at(@x + game, 10, 4, 4, :red)
  end

  # `@game` is a number of the class's own.
  class Matches
    def initialize(x)
      @x = x
      @game = 0
    end

    def draw = draw_rect_at(@x + @game, 10, 4, 4, :red)
  end

  class KeepingMatches
    def initialize(the_game, x)
      @the_game = the_game
      @x = x
      @game = 0
    end

    def draw = @the_game.draw_rect_at(@x + @game, 10, 4, 4, :red)
  end

  class Flag
    def initialize(x) = @x = x
    def draw = draw_rect_at(@x, 10, 4, 4, :red)
    def move = @x += 0
  end

  class HandedFlag
    def initialize(x) = @x = x
    def draw(game) = game.draw_rect_at(@x, 10, 4, 4, :red)
    def move = @x += 0
  end

  class Title
    def draw = draw_text("GAME  OVER", 10,
                         10, :red)
  end
end

# A class whose name starts with letters that are read one by one.
class NPCBall
  def initialize(x) = @x = x
  def draw = draw_rect_at(@x, 10, 4, 4, :red)
end

class TestBareVerbRefusal < Minitest::Test
  include RubyAnswers
  include BareVerbParts

  private

  def words_refusing(&game)
    error = assert_raises(VBlank::RubyCompiler::Refused) { built(&game) }
    error.message
  end

  def built(&) = VBlank.build("BALLS", console: :gba, out: StringIO.new, err: StringIO.new, &)

  def assert_draws_a_ball(ran = 2, &)
    red = played_game(1) do
      screen :bitmap
      game_loop { clear_screen :red }
    end
    assert_equal red.screen.pixel(0, 0), played_game(ran, &).screen.pixel(20, 11)
  end

  public

  def test_a_class_made_in_setup_is_told_to_keep_the_game
    words = words_refusing do
      screen :bitmap
      ball = BareBall.new(20)
      game_loop { ball.draw }
    end

    assert_match(/`draw_rect_at` belongs to the game and not to \S*BareBall/, words)
    assert_includes words, "def initialize(game, x)\n      @game = game\n"
    assert_includes words, "BareBall.new(self, ...)"
    assert_includes words, "    @game.draw_rect_at(@x, 10, 4, 4, :red)\n"
  end

  def test_the_form_shown_for_a_class_builds
    assert_draws_a_ball do
      screen :bitmap
      ball = KeepingBall.new(self, 20)
      game_loop { ball.draw }
    end
  end

  def test_a_struct_made_in_setup_is_told_to_keep_the_game
    words = words_refusing do
      screen :bitmap
      spot = BareSpot.new(20)
      game_loop { spot.draw }
    end

    assert_match(/BareSpot = Struct.new\(:game, :x\) do$/, words)
    assert_includes words, "BareSpot.new(self, ...)"
    assert_includes words, "    game.draw_rect_at(x, 10, 4, 4, :red)\n"
  end

  def test_the_form_shown_for_a_struct_builds
    assert_draws_a_ball do
      screen :bitmap
      spot = KeepingSpot.new(self, 20)
      game_loop { spot.draw }
    end
  end

  # An object made as the game plays cannot keep the game, so its method is given it.
  def test_an_object_made_as_the_game_plays_is_told_to_be_given_the_game
    of_class = words_refusing do
      screen :bitmap
      balls = Array.new(capacity: 4)
      game_loop do
        balls << BareBall.new(20) if balls.empty?
        balls.each(&:draw)
      end
    end
    of_struct = words_refusing do
      screen :bitmap
      game_loop { BareSpot.new(20).draw }
    end

    assert_includes of_class, "    def draw(game)\n      game.draw_rect_at(@x, 10, 4, 4, :red)\n    end\n    bare_ball.draw(self)"
    assert_includes of_struct, "    def draw(game)\n      game.draw_rect_at(x, 10, 4, 4, :red)\n    end\n    bare_spot.draw(self)"
  end

  def test_the_form_shown_for_an_object_made_as_the_game_plays_builds
    assert_draws_a_ball(3) do
      screen :bitmap
      balls = Array.new(capacity: 4)
      game_loop do
        balls << HandedBall.new(20) if balls.empty?
        balls.each { |ball| ball.draw(self) }
      end
    end
    assert_draws_a_ball do
      screen :bitmap
      game_loop { HandedSpot.new(20).draw(self) }
    end
  end

  def test_a_method_of_the_class_itself
    words = words_refusing do
      screen :bitmap
      game_loop { BareBall.draw_one }
    end

    assert_includes words, "def self.draw_one(game)\n"
    assert_match(/BareBall.draw_one\(self\)/, words)
    assert built {
      screen :bitmap
      game_loop { HandedBall.draw_one(self) }
    }
  end

  def test_a_verb_called_on_self_or_given_a_block
    on_self = words_refusing do
      screen :bitmap
      ball = BareBall.new(20)
      game_loop { ball.draw_again }
    end
    with_block = words_refusing do
      screen :bitmap
      ball = BareBall.new(20)
      game_loop { ball.every_third }
    end

    assert_includes on_self, "    @game.draw_rect_at(@x, 10, 4, 4, :red)\n"
    assert_includes with_block, "    @game.every(3) { ... }\n"
    assert built {
      screen :bitmap
      ball = KeepingBall.new(self, 20)
      game_loop { ball.every_third }
    }
  end

  def test_an_object_that_holds_the_game_is_told_to_ask_it
    words = words_refusing do
      screen :bitmap
      ball = KeepingBall.new(self, 20)
      game_loop { ball.forgets }
    end

    assert_match(/which `@game` holds: `@game.draw_rect_at\(@x, 10, 4, 4, :red\)`/, words)
    refute_match(/def initialize/, words)
  end

  # Setup is run by Ruby, whose own error says only that the object has no such method.
  def test_a_verb_that_setup_reaches
    words = words_refusing do
      screen :bitmap
      DrawsAsMade.new
      game_loop {}
    end

    assert_match(/test_bare_verb_refusal.rb:\d+: `draw_rect_at` belongs to the game/, words)
    assert_includes words, "def initialize(game)\n"
  end

  # The game has to come in through the method that the game block calls, and be handed on.
  def test_a_verb_in_a_method_that_another_method_of_the_object_calls
    words = words_refusing do
      screen :bitmap
      balls = Array.new(capacity: 4)
      game_loop do
        balls << HelpedBall.new(20) if balls.empty?
        balls.each(&:update)
      end
    end

    assert_includes words, "    def update(game)\n      # ...the lines before it\n      show(game)\n    end\n"
    assert_includes words, "    def show(game)\n      paint(game)\n"
    assert_includes words, "    def paint(game)\n      game.draw_rect_at(@x, 10, 4, 4, :red)\n"
    assert_includes words, "helped_ball.update(self) # in the game block"
    assert_draws_a_ball(3) do
      screen :bitmap
      balls = Array.new(capacity: 4)
      game_loop do
        balls << HandedHelpedBall.new(20) if balls.empty?
        balls.each { |ball| ball.update(self) }
      end
    end
  end

  def test_a_verb_in_initialize_of_an_object_made_as_the_game_plays
    words = words_refusing do
      screen :bitmap
      balls = Array.new(capacity: 4)
      game_loop { balls << DrawsInPlay.new(20) if balls.empty? }
    end

    assert_includes words, "def initialize(game, x)\n      # ...the lines before it\n      game.draw_rect_at(@x, 10, 4, 4, :red)\n    end\n"
    assert_match(/DrawsInPlay\.new\(self, \.\.\.\) # where the game block makes it/, words)
    refute_match(/in_it\.initialize|@game/, words)
    assert_draws_a_ball do
      screen :bitmap
      balls = Array.new(capacity: 4)
      game_loop { balls << HandedDrawsInPlay.new(self, 20) if balls.empty? }
    end
  end

  def test_a_parameter_that_is_called_game_already
    words = words_refusing do
      screen :bitmap
      game_loop { Scored.new(20).draw(0) }
    end

    assert_includes words, "def draw(the_game, game)\n      the_game.draw_rect_at(@x + game, 10, 4, 4, :red)\n"
    assert_draws_a_ball do
      screen :bitmap
      game_loop { HandedScored.new(20).draw(self, 0) }
    end
  end

  def test_a_field_called_game_that_holds_something_else
    words = words_refusing do
      screen :bitmap
      matches = Matches.new(20)
      game_loop { matches.draw }
    end

    assert_includes words, "def initialize(the_game, x)\n      @the_game = the_game\n"
    assert_includes words, "    @the_game.draw_rect_at(@x + @game, 10, 4, 4, :red)\n"
    assert_draws_a_ball do
      screen :bitmap
      matches = KeepingMatches.new(self, 20)
      game_loop { matches.draw }
    end
  end

  # A room of objects cannot hold the game, so the form that keeps it does not build here.
  def test_setup_calls_the_verb_of_a_class_that_the_game_also_makes_as_it_plays
    words = words_refusing do
      screen :bitmap
      flags = Array.new(capacity: 4)
      first = Flag.new(20)
      first.draw
      flags << first
      game_loop do
        flags << Flag.new(40) if flags.size < 2
        flags.each(&:move)
      end
    end

    assert_includes words, "def draw(game)\n"
    refute_match(/@game/, words)
    assert_draws_a_ball do
      screen :bitmap
      flags = Array.new(capacity: 4)
      first = HandedFlag.new(20)
      first.draw(self)
      flags << first
      game_loop do
        flags << HandedFlag.new(40) if flags.size < 2
        flags.each(&:move)
      end
    end
  end

  def test_the_call_keeps_the_text_of_its_strings
    words = words_refusing do
      screen :bitmap
      game_loop { Title.new.draw }
    end

    assert_includes words, '    game.draw_text("GAME  OVER", 10, 10, :red)'
  end

  def test_the_article_and_the_name_of_a_class_that_starts_with_capitals
    words = words_refusing do
      screen :bitmap
      game_loop { NPCBall.new(20).draw }
    end

    assert_includes words, "belongs to the game and not to NPCBall. A method of an NPCBall cannot call it by its bare name."
    assert_includes words, "npc_ball.draw(self)"
  end

  def test_a_misspelt_name_keeps_its_words
    words = words_refusing do
      screen :bitmap
      ball = BareBall.new(20)
      game_loop { ball.draw_misspelt }
    end
    assert_match(/`draw_rectt_at` on \S*BareBall cannot run on the console yet/, words)

    error = assert_raises(VBlank::StoppedByChecks) do
      built do
        screen :bitmap
        game_loop { BareSpot.new(20).draw_misspelt }
      end
    end
    refute_match(/belongs to the game/, error.message)
  end
end
