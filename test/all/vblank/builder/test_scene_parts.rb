# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A part that shows a block, for the scene it is made for.
class SceneBlock
  def initialize(game, at, picture: :block, start: nil)
    @sprite = game.sprite(picture, at: at)
    start&.call(@sprite)
    @steps = 0
  end

  attr_reader :sprite, :steps

  def step = @steps += 1
end

# in_scene: what setup declares for a scene, played on both front ends and held to the same lines at the top of the
# scene's own body.
class TestSceneParts < Minitest::Test
  include RubyAnswers

  SPOT = [44, 44].freeze
  OTHER = [84, 44].freeze

  # --- what is declared is the scene's ---

  # +declare+ is how the scene's part is declared: in setup (`:in_scene`), or, the answer key, in the scene's body.
  def test_a_sprite_is_on_screen_while_its_scene_is
    game = lambda do |how|
      proc do
        screen :tiled
        TestSceneParts.block_picture(self)
        step = 0
        state = 0
        in_scene(:play) { SceneBlock.new(self, [40, 40]) } if how == :in_scene
        scene(:title) { state = 1 if step == 3 }
        scene(:play) do
          sprite :block, at: [40, 40] if how == :body
          state = 0 if step == 6
        end
        game_loop do
          case state
          when 0 then call :title
          when 1 then call :play
          end
          step += 1
        end
      end
    end
    assert_alike(game, 10, [SPOT])
    assert_equal [true, false], red_on(:rewritten, 10, SPOT, &game.call(:in_scene)).uniq.sort_by(&:to_s).reverse
  end

  def test_a_background_and_text_are_on_screen_while_their_scene_is
    game = lambda do |how|
      proc do
        screen :tiled
        TestSceneParts.block_picture(self)
        TestSceneParts.block_picture(self, :blue, :water)
        tiles :ground, "#" => :block
        tiles :sea, "~" => :water
        step = 0
        state = 0
        if how == :in_scene
          in_scene(:title) { background :sky, tiles: :sea, map: "~~~~~~~~" }
          in_scene(:play) do
            background :floor, tiles: :ground, map: "########\n########"
            draw_text "I", 80, 40, :white
          end
        end
        scene(:title) do
          background :sky, tiles: :sea, map: "~~~~~~~~" if how == :body
          state = 1 if step == 3
        end
        scene(:play) do
          if how == :body
            background :floor, tiles: :ground, map: "########\n########"
            draw_text "I", 80, 40, :white
          end
          state = 0 if step == 6
        end
        game_loop do
          case state
          when 0 then call :title
          when 1 then call :play
          end
          step += 1
        end
      end
    end
    spots = [[4, 4], [4, 12], *(80..87).map { |x| [x, 43] }]
    seen = assert_alike(game, 10, spots)
    assert_operator seen.uniq.size, :>=, 2
    assert seen.any? { |colors| colors.drop(2).include?(VBlank::Graphics::Color.resolve(:white)) }, "the text is never shown"
  end

  def test_a_sprite_of_a_painted_screen_is_put_on_the_picture_and_taken_off_again
    game = lambda do |how|
      proc do
        screen :bitmap
        TestSceneParts.block_picture(self)
        step = 0
        state = 0
        walker = nil
        walker = in_scene(:play) { sprite(:block, at: [40, 40]) } if how == :in_scene
        clear_screen :blue
        scene(:title) { state = 1 if step == 3 || step == 10 }
        scene(:play) do
          walker = sprite(:block, at: [40, 40]) if how == :body
          walker.x += 8
          state = 0 if step == 6
        end
        game_loop do
          case state
          when 0 then call :title
          when 1 then call :play
          end
          step += 1
        end
      end
    end
    spots = [[44, 44], [52, 44], [60, 44], [68, 44], [76, 44]]
    assert_operator assert_alike(game, 14, spots, fronts: %i[rewritten]).uniq.size, :>=, 3
  end

  # A game on a painted screen, whose title is on one of tiles.
  def test_a_scene_has_a_screen_of_its_own
    game = lambda do |how|
      proc do
        screen :bitmap
        TestSceneParts.block_picture(self)
        step = 0
        state = 0
        in_scene(:title) { screen :tiled; sprite :block, at: [80, 40] } if how == :in_scene
        scene(:title) do
          screen :tiled if how == :body
          sprite :block, at: [80, 40] if how == :body
          state = 1 if step == 4
        end
        scene(:play) do
          screen :bitmap
          clear_screen :blue
          state = 0 if step == 8
        end
        game_loop do
          case state
          when 0 then call :title
          when 1 then call :play
          end
          step += 1
        end
      end
    end
    assert_operator assert_alike(game, 12, [SPOT, OTHER, [4, 4]]).uniq.size, :>=, 3
  end

  def self.block_picture(game, color = :red, name = :block)
    game.instance_eval { image(name, "#" => color) { "########\n" * 8 } }
  end

  private def both(&) = %i[rewritten compiled].each(&)

  # +game+, given how the scene's part is declared, shows the same at +spots+ as each of +passes+ passes begins, on each front
  # end, made in setup and made in the scene's body. Gives what it shows.
  private def assert_alike(game, passes, spots, fronts: %i[rewritten compiled])
    body = pictures(:rewritten, passes, spots, &game.call(:body))
    fronts.each { |front_end| assert_equal body, pictures(front_end, passes, spots, &game.call(:in_scene)), front_end }
    body
  end

  # Is the pixel at +spot+ red, as each of +passes+ passes begins?
  private def red_on(front_end, passes, spot, &game)
    pictures(front_end, passes, [spot], &game).map { |colors| colors.first == RED }
  end

  RED = VBlank::Graphics::Color.resolve(:red)

  private def pictures(front_end, passes, spots, &game)
    player = game_player
    seen = []
    player.each_vblank { seen << spots.map { |x, y| player.screen.pixel(x, y) } }
    player.run(built_program(front_end, &game), frames: passes)
    seen
  end
end
