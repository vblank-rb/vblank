# frozen_string_literal: true

require "test_helper"

CameraDot = Struct.new(:x, :y) do
  drawn_as :dot
end

CameraMoth = Struct.new(:x, :y) do
  drawn_as frames: %i[moth moth], rate: 8
end

# The sprites of an Array of Structs stand in the level, as a plain sprite does: `camera` moves
# them on the screen, and the numbers the game keeps do not change.
class TestCameraMovesDrawnArrays < Minitest::Test
  YELLOW = VBlank::Graphics::Color.resolve(:yellow)
  RED = VBlank::Graphics::Color.resolve(:red)
  GREEN = VBlank::Graphics::Color.resolve(:green)
  BLACK = VBlank::Graphics::Color.resolve(:black)

  def test_a_thing_with_one_picture_and_one_with_frames_stand_in_the_level
    screen = screen_of do
      dots = Array.new(capacity: 4)
      moths = Array.new(capacity: 4)
      sprite :box, at: [60, 140]
      t = 0
      game_loop do
        t += 1
        if t == 2
          dots << CameraDot.new(100, 140)
          moths << CameraMoth.new(140, 140)
        end
        camera 20, 80
      end
    end

    assert_square screen, GREEN, 40, 60
    assert_square screen, YELLOW, 80, 60
    assert_square screen, RED, 120, 60
  end

  def test_every_thing_of_a_full_array_stands_in_the_level
    screen = screen_of do
      dots = [CameraDot.new(40, 100), CameraDot.new(70, 100), CameraDot.new(100, 100), CameraDot.new(130, 100)]
      game_loop do
        dots.each { |dot| dot.y += 0 }
        camera 20, 80
      end
    end

    [20, 50, 80, 110].each { |x| assert_square screen, YELLOW, x, 20 }
  end

  def test_an_array_with_a_gap_stands_in_the_level
    screen = screen_of do
      dots = [CameraDot.new(40, 100), CameraDot.new(70, 100), CameraDot.new(100, 100)]
      t = 0
      game_loop do
        t += 1
        dots.delete_if { |dot| dot.x == 70 } if t == 2
        camera 20, 80
      end
    end

    assert_square screen, YELLOW, 20, 20
    assert_square screen, YELLOW, 80, 20
    assert_equal BLACK, screen.pixel(52, 22)
  end

  # A place with a fraction is where its whole part is, below nought too, and the camera is taken
  # from that: here from a place left of nought, and by a camera left of the level and above it.
  def test_places_with_a_fraction_below_nought_and_a_camera_above_the_level
    screen = screen_of(frames: 12) do
      dots = [CameraDot.new(10.5, 100.5), CameraDot.new(60.5, -4.5)]
      game_loop do
        dots.each { |dot| dot.x -= 2.25 if dot.x > -4.0 && dot.y > 0.0 }
        camera(-16, -24)
      end
    end

    assert_square screen, YELLOW, 10, 124
    assert_square screen, YELLOW, 76, 19
  end

  def test_a_thing_is_cut_off_at_each_edge_as_a_plain_sprite_is
    screen = screen_of do
      # Partly off the left, the right, the top and the bottom, then wholly off the left.
      dots = [CameraDot.new(16, 120), CameraDot.new(screen_width + 16, 120), CameraDot.new(120, 76),
              CameraDot.new(120, screen_height + 76), CameraDot.new(4, 180)]
      game_loop do
        dots.each { |dot| dot.y += 0 }
        camera 20, 80
      end
    end

    width, height = VBlank::Console.for(game_console).description.screen_size
    assert_equal [YELLOW, BLACK], [screen.pixel(3, 40), screen.pixel(4, 40)], "left"
    assert_equal [BLACK, YELLOW], [screen.pixel(width - 5, 40), screen.pixel(width - 4, 40)], "right"
    assert_equal [YELLOW, BLACK], [screen.pixel(100, 3), screen.pixel(100, 4)], "top"
    assert_equal [BLACK, YELLOW], [screen.pixel(100, height - 5), screen.pixel(100, height - 4)], "bottom"
    assert_equal BLACK, screen.pixel(2, 102), "wholly off"
  end

  def test_a_draw_order_keeps_each_thing_in_the_level
    screen = screen_of do
      dots = Array.new(capacity: 4)
      hero = sprite :box, at: [60, 140]
      draw_in_order hero, dots
      t = 0
      game_loop do
        t += 1
        if t == 2
          dots << CameraDot.new(100, 140)
          dots << CameraDot.new(140, 130)
        end
        camera 20, 80
      end
    end

    assert_square screen, GREEN, 40, 60
    assert_square screen, YELLOW, 80, 60
    assert_square screen, YELLOW, 120, 50
  end

  def test_a_shake_moves_a_thing_as_far_as_a_plain_sprite
    screen = screen_of(frames: 4) do
      dots = [CameraDot.new(100, 100)]
      sprite :box, at: [60, 100]
      t = 0
      game_loop do
        t += 1
        dots.each { |dot| dot.y += 0 }
        shake_screen intensity: 4, frames: 6 if t == 1
      end
    end

    box = corner_of(screen, GREEN)
    refute_equal [60, 100], box, "the shake moves the plain sprite"
    assert_equal [box[0] + 40, box[1]], corner_of(screen, YELLOW)
  end

  def test_overlaps_asks_of_the_numbers_the_game_keeps
    screen = screen_of do
      dots = [CameraDot.new(100, 140)]
      hero = sprite :box, at: [104, 140]
      mark = sprite :mark, at: [130, 20], fixed: true, shown: false
      game_loop do
        dots.each { |dot| mark.show if dot.overlaps?(hero) }
        camera 20, 80
      end
    end

    assert_square screen, RED, 130, 20
  end

  private

  def screen_of(frames: 8, &rest)
    console = game_console
    game = VBlank.game("CAMARRAY", consoles: [console]) do
      screen :tiled, backdrop: :black
      image(:dot, "#" => :yellow) { (["########"] * 8).join("\n") }
      image(:moth, "#" => :red) { (["########"] * 8).join("\n") }
      image(:box, "#" => :green) { (["########"] * 8).join("\n") }
      image(:mark, "#" => :red) { (["########"] * 8).join("\n") }
      instance_exec(&rest)
    end
    game_player.run(game.program(console: console, variant: VBlank::Testing.variant), frames: frames).screen
  end

  # The 8 by 8 square of +color+ with its corner at +x+, +y+, and black left of it and above it.
  def assert_square(screen, color, x, y)
    assert_equal [color, color], [screen.pixel(x, y), screen.pixel(x + 7, y + 7)], "a square at #{x}, #{y}"
    assert_equal [BLACK, BLACK], [screen.pixel(x - 1, y), screen.pixel(x, y - 1)], "a square at #{x}, #{y}"
  end

  # The left and top of the pixels of +color+.
  def corner_of(screen, color)
    found = (0...160).to_a.product((0...240).to_a).select { |y, x| screen.pixel(x, y) == color }
    [found.map(&:last).min, found.map(&:first).min]
  end
end
