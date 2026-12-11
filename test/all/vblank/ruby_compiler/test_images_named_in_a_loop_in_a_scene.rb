# frozen_string_literal: true

require "test_helper"
require "ruby_answers"
# An `image` written in a scene is made once, while the game is built, wherever it is written. Its
# name may be worked out from the number of a loop around it, as it can above the scene.
# may be worked out from the number of a loop around it, as it can above the scene.
class TestImagesNamedInALoopInAScene < Minitest::Test
  include RubyAnswers

  def test_images_named_from_a_loop_number_in_a_scene
    program = built_program(:compiled) do
      screen :tiled
      mode = :play
      scene(:play) do
        3.times { |n| image(:"pic#{n}", "#" => :red) { "########\n" * 8 } }
        sprite :pic0, at: [8, 8]
        sprite :pic2, at: [24, 8]
      end
      scene(:rest) { mode = :play }
      game_loop do
        mode = :rest if pressed(:a)
        call mode
      end
    end
    screen = game_player.run(program, frames: 3).screen

    assert_equal VBlank::Graphics::Color.resolve(:red), screen.pixel(10, 10)
    assert_equal VBlank::Graphics::Color.resolve(:red), screen.pixel(26, 10)
  end

  # More rounds than the build writes out for a loop the game runs: each one only makes an image.
  def test_a_hundred_images_named_from_a_loop_number_in_a_scene
    program = built_program(:compiled) do
      screen :tiled
      mode = :play
      scene(:play) do
        100.times { |n| image(:"pic#{n}", "#" => :red) { "########\n" * 8 } }
        sprite :pic99, at: [8, 8]
      end
      scene(:rest) { mode = :play }
      game_loop do
        mode = :rest if pressed(:a)
        call mode
      end
    end
    screen = game_player.run(program, frames: 3).screen

    assert_equal VBlank::Graphics::Color.resolve(:red), screen.pixel(10, 10)
  end
end
