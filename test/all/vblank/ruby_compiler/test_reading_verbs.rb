# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A part of a game's whose number a HUD shows, for the cases of a number read through a part.
class AnswerReadingHud
  attr_reader :score

  def initialize
    @score = 0
    @lives = 9
  end

  def gain = @score += 1
  def lose = @lives -= 1
  def shown = @lives * 10
  def amount = shown - 5
  def show(game) = game.draw_number(@score, 8, 8, :white)
  def label(game) = game.draw_text("HP", 8, 20, :white)
end

# A number setup hands a verb that goes on showing it (RubyCompiler::ReadingVerbs): on the compiler it follows the
# place the game changes, as today's front end does, or the build is refused naming the line. Today's front end on
# the interpreter is the answer, since Ruby has no verb that goes on reading.
class TestReadingVerbs < Minitest::Test
  include RubyAnswers
  include SharedConstants

  PASSES = 12

  # Where the HUD's number is drawn, and where a see-through layer is seen over red.
  NUMBER_AREA = [8, 8, 24, 8].freeze
  LAYER_AREA = [8, 8, 1, 1].freeze

  # What the screen holds in +area+ ([x, y, width, height]) as each pass of +game+, built +front_end+, ends.
  private def pictures(front_end, area, &game)
    x, y, width, height = area
    seen = []
    player = game_player
    player.each_vblank { seen << Array.new(height) { |row| Array.new(width) { |column| player.screen.pixel(x + column, y + row) } } }
    player.run(built_program(front_end, &game), frames: PASSES)
    seen
  end

  # +game+ shows on the compiler, pass by pass, what +answer+ shows on today's front end, and what it shows changes
  # where +changes+.
  private def shows_alike(area, answer, game, changes: true)
    expected = pictures(:rewritten, area, &answer)
    assert_operator expected.uniq.size, :>, 1, "the answer must change as the game plays" if changes
    # The first passes are before the console draws anything.
    assert_equal 1, expected.drop(2).uniq.size, "the answer must stay as it starts" unless changes
    got = pictures(:compiled, area, &game)
    differs = expected.each_index.find { |at| expected[at] != got[at] }
    assert_nil differs, "built on the compiler, the game shows otherwise from pass #{differs}"
  end

  # A red floor in +game+, under a layer :glass the game makes see-through over it, its tiles white. Public: a game
  # block calls it.
  def scenery(game)
    game.instance_eval do
      screen :tiled
      image(:back, "#" => :red) { SOLID_TILE }
      image(:front, "#" => :white) { SOLID_TILE }
      tiles :backset, "#" => :back
      tiles :frontset, "#" => :front
      layers :deep, :glass
      layer(:deep) { background :floor, tiles: :backset, map: Array.new(20) { "#" * 30 } }
    end
  end

  PANE = Array.new(20) { "#" * 30 }.freeze

  # --- what follows the number ---

  def test_a_number_drawn_above_game_loop_follows_the_score
    game = proc do
      screen :tiled
      score = 0
      draw_number score, 8, 8, :white
      game_loop { score += 1 }
    end
    shows_alike(NUMBER_AREA, game, game)
  end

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

  def test_a_number_read_through_a_part_follows_it
    answer = proc do
      screen :tiled
      score = 0
      draw_number score, 8, 8, :white
      game_loop { score += 1 }
    end
    shows_alike(NUMBER_AREA, answer, proc do
      screen :tiled
      @hud = AnswerReadingHud.new
      draw_number @hud.score, 8, 8, :white
      game_loop { @hud.gain }
    end)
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

  def test_a_number_held_by_a_struct_follows_it
    answer = proc do
      screen :tiled
      score = 0
      draw_number score, 8, 8, :white
      game_loop { score += 2 }
    end
    shows_alike(NUMBER_AREA, answer, proc do
      screen :tiled
      held = Struct.new(:score).new(0)
      draw_number held.score, 8, 8, :white
      game_loop { held.score += 2 }
    end)
  end

  def test_a_mark_follows_its_offset
    game = proc do
      screen :tiled
      image(:hero, "#" => :red) { SOLID_TILE }
      image(:tag, "#" => :white) { SOLID_TILE }
      hero = sprite :hero, at: [40, 40]
      across = 0
      mark over: hero, with: :tag, offset: [across, 0]
      game_loop { across += 2 }
    end
    shows_alike([36, 32, 40, 8], game, game)
  end

  def test_a_pair_of_colours_follows_its_test
    game = proc do
      screen :tiled
      lit = 0
      draw_text "AB", 8, 8, %i[white red], showing: lit == 1
      game_loop { lit = 1 - lit }
    end
    shows_alike(NUMBER_AREA, game, game)
  end

  # --- what reads once, or never changes ---

  def test_a_sprites_start_reads_the_number_once
    game = proc do
      screen :tiled
      image(:dot, "#" => :red) { SOLID_TILE }
      across = 8
      sprite :dot, at: [across, 8]
      game_loop { across += 4 }
    end
    shows_alike([0, 0, 48, 16], game, game, changes: false)
  end

  def test_a_number_the_game_never_changes_stays_as_it_is
    game = proc do
      screen :tiled
      score = 42
      shown = 0
      draw_number score, 8, 8, :white
      game_loop { shown += 1 }
    end
    shows_alike(NUMBER_AREA, game, game, changes: false)
  end

  def test_a_number_drawn_on_a_painted_screen_is_drawn_once
    game = proc do
      score = 3
      draw_number score, 8, 8, :white
      game_loop { score += 1 }
    end
    shows_alike(NUMBER_AREA, game, game, changes: false)
  end

  # --- what is refused ---

  def test_words_with_a_number_the_game_changes_are_refused
    refused("draw_text \"S \#{score}\"", /draw_number.rb|String with .* the game works out/, on: :compiled) do
      screen :tiled
      score = 0
      draw_text "S #{score}", 8, 8, :white
      game_loop { score += 1 }
    end
  end

  def test_words_under_a_test_of_a_number_the_game_changes_are_refused
    refused("draw_text ... if blink == 1", /`draw_text` under a test of a number the game changes/, on: :compiled) do
      screen :tiled
      blink = 1
      draw_text "B", 140, 20, :white if blink == 1
      game_loop { blink = 1 - blink }
    end
  end

  def test_a_number_setup_changes_after_it_is_shown_is_refused
    refused("score = 5 after draw_number score", /setup changes on a later line \(`score`\)/, on: :compiled) do
      screen :tiled
      score = 0
      draw_number score, 8, 8, :white
      score = 5
      game_loop { score += 1 }
    end
  end

  def test_a_flipbooks_beat_the_game_changes_is_refused_as_today
    beat = proc do
      screen :tiled
      image(:one, "#" => :red) { SOLID_TILE }
      image(:two, "#" => :white) { SOLID_TILE }
      speed = 6
      sprite :coin, at: [8, 8], frames: %i[one two], rate: speed
      game_loop { speed += 1 }
    end
    %i[rewritten compiled].each { |front_end| refused("rate: speed", /needs a positive rate/, on: front_end, &beat) }
  end

  def test_a_number_worked_out_from_a_part_is_refused_as_today
    working_out = proc do
      screen :tiled
      hud = AnswerReadingHud.new
      draw_number hud.shown, 8, 8, :white
      game_loop { hud.lose }
    end
    refused("draw_number hud.shown", /draw_number follows a variable/, on: :compiled, &working_out)
  end

  def test_a_number_given_in_a_method_setup_calls_is_refused
    refused("a part's method that shows its number", /`draw_number` given a number in a method that setup calls/, on: :compiled) do
      screen :tiled
      hud = AnswerReadingHud.new
      hud.show(self)
      game_loop { hud.gain }
    end
  end

  def test_words_written_out_in_a_method_setup_calls_are_shown
    game = proc do
      screen :tiled
      AnswerReadingHud.new.label(self)
      shown = 0
      game_loop { shown += 1 }
    end
    shows_alike([8, 20, 16, 8], game, game, changes: false)
  end

  def test_a_local_of_a_block_in_setup_is_refused
    refused("a lambda that shows its argument", /`draw_number` given a local of a block inside setup/, on: :compiled) do
      screen :tiled
      score = 0
      show = ->(number) { draw_number number, 8, 8, :white }
      show.call(score)
      game_loop { score += 1 }
    end
  end
end
