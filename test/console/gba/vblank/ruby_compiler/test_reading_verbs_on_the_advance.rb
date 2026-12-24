# frozen_string_literal: true

require "test_helper"
require "ruby_answers"
require "all/vblank/ruby_compiler/test_reading_verbs"

# A scene class whose `initialize` makes a see-through layer of a number the game changes.
class AnswerMistScene < VBlank::Scene
  def initialize(clock)
    layer(:glass, transparency: clock.tick) { background :pane, tiles: :frontset, map: ReadingVerbsPictures::PANE }
  end

  def update = nil
end

# A see-through layer's amount, a number setup hands `layer`, follows the game on the compiler as on today's front end
# (RubyCompiler::ReadingVerbs). Only the Advance changes the amount as the game runs, so these are its own.
class TestReadingVerbsOnTheAdvance < Minitest::Test
  include RubyAnswers
  include ReadingVerbsPictures

  def test_a_layers_amount_follows_the_number_it_is_worked_out_from
    test = self
    game = proc do
      test.scenery(self)
      mist = 0
      layer(:glass, transparency: console.mixes_by_half ? 50 : 100 - mist) { background :pane, tiles: :frontset, map: PANE }
      game_loop { mist += 10 if mist < 100 }
    end
    shows_alike(LAYER_AREA, game, game)
  end

  def test_a_layers_amount_a_scene_class_gives_in_initialize_follows_its_number
    test = self
    answer = proc do
      test.scenery(self)
      mist = 0
      pane = PANE
      scene(:title) { layer(:glass, transparency: mist) { background :pane, tiles: :frontset, map: pane } }
      mode = :title
      game_loop do
        mist += 10
        call mode
      end
    end
    game = proc do
      test.scenery(self)
      clock = AnswerClock.new(0)
      title = scene AnswerMistScene, clock
      game_loop do
        clock.tick += 10
        title.update
      end
    end
    # From the third pass: a scene class puts up what it declares one pass after a `scene` block
    # does.
    expected = pictures(:compiled, LAYER_AREA, &answer).drop(2)
    assert_operator expected.uniq.size, :>, 1, "the answer must change as the game plays"
    assert_equal expected, pictures(:compiled, LAYER_AREA, &game).drop(2)
  end

  def test_an_amount_read_through_two_methods_of_a_part_follows_it
    test = self
    answer = proc do
      test.scenery(self)
      lives = 9
      layer(:glass, transparency: (lives * 10) - 5) { background :pane, tiles: :frontset, map: PANE }
      game_loop { lives -= 1 if lives > 1 }
    end
    game = proc do
      test.scenery(self)
      hud = AnswerReadingHud.new
      layer(:glass, transparency: hud.amount) { background :pane, tiles: :frontset, map: PANE }
      game_loop { hud.lose if hud.shown > 10 }
    end
    shows_alike(LAYER_AREA, answer, game)
  end
end
