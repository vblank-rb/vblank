# frozen_string_literal: true

require "test_helper"

# A direction or a pose the game picks as it plays (`hero.move(up ? :up : :down)`, or `hero.face d`
# after `d` was set to one). The sprite goes where the same game takes it with an `if` that writes
# each name out, which is the answer key of every case here.
class TestDirectionPickedByAName < Minitest::Test
  # Long enough that every direction is picked more than once.
  PASSES = 16

  # Where the game left the sprite, and the colour the sprite shows there.
  private def where_and_what(body)
    game = VBlank.game("PICKED", consoles: [game_console]) do
      screen :tiled
      image(:east, "#" => :red) { "########\n" * 8 }
      image(:west, "#" => :green) { "########\n" * 8 }
      image(:brick, "#" => :white) { "########\n" * 8 }
      tiles :walls, "#" => :brick, solid: ["#"]
      # A wall to the right of where the hero starts, and none to its left.
      room = background :room, tiles: :walls, map: [*([" " * 15] * 7), "#{" " * 14}#"]
      hero = sprite :east, at: [100, 60], facing: { right: :east, left: :west }
      hero.blocked_by(room)
      guards = pool :guards, x: 0, y: 0, capacity: 2
      guards.spawn x: 40, y: 100
      n = 0
      x = 0
      y = 0
      guard_x = 0
      game_loop do
        n += 1
        instance_exec(hero, guards, n, &body)
        x = hero.x
        y = hero.y
        guards.each { |g| guard_x = g.x }
      end
    end
    player = game_player.run(game.program(console: game_console), frames: PASSES)
    [player[:x], player[:y], player[:guard_x], player.screen.pixel(player[:x] + 3, player[:y] + 3)]
  end

  private def assert_moves_alike(picked, written)
    expected = where_and_what(written)

    refute_equal [100, 60], expected.first(2), "the written game moves the sprite"
    assert_equal expected, where_and_what(picked)
  end

  def test_a_sprite_moved_by_a_direction_picked_by_a_ternary
    assert_moves_alike(proc { |hero, _guards, n| hero.move(n % 3 == 0 ? :left : :down, by: 2) },
                       proc { |hero, _guards, n| if n % 3 == 0 then hero.move(:left, by: 2) else hero.move(:down, by: 2) end })
  end

  def test_a_sprite_moved_by_a_direction_kept_in_a_local
    picked = proc do |hero, _guards, n|
      way = :right
      way = :up_left if n > 4
      way = :left if n > 12
      hero.move way
    end
    written = proc do |hero, _guards, n|
      if n > 12 then hero.move(:left)
      elsif n > 4 then hero.move(:up_left)
      else hero.move(:right)
      end
    end

    assert_moves_alike(picked, written)
  end

  def test_a_sprite_moved_and_faced_by_a_direction_from_an_array
    assert_moves_alike(proc { |hero, _guards, n|
                         ways = %i[left right down]
                         hero.move ways[n % 3], by: 3
                         hero.face(n > 8 ? :left : :right)
                       },
                       proc { |hero, _guards, n|
                         case n % 3
                         when 0 then hero.move(:left, by: 3)
                         when 1 then hero.move(:right, by: 3)
                         else hero.move(:down, by: 3)
                         end
                         if n > 8 then hero.face(:left) else hero.face(:right) end
                       })
  end

  def test_each_thing_of_a_pool_moved_by_a_picked_direction
    assert_moves_alike(proc { |hero, guards, n|
                         hero.move :down
                         guards.each { |g| g.move(n > 6 ? :right : :left, by: 2) }
                       },
                       proc { |hero, guards, n|
                         hero.move :down
                         guards.each { |g| if n > 6 then g.move(:right, by: 2) else g.move(:left, by: 2) end }
                       })
  end

  def test_a_name_that_is_no_direction_and_is_tested_for_moves_nothing
    picked = proc do |hero, _guards, n|
      way = :stay
      way = :left if n > 5
      hero.move way if way != :stay
    end

    assert_moves_alike(picked, proc { |hero, _guards, n| hero.move(:left) if n > 5 })
  end

  def test_a_name_that_is_no_direction_is_refused_naming_the_line
    error = assert_raises(VBlank::RubyCompiler::Refused) do
      where_and_what(proc { |hero, _guards, n| hero.move(n > 5 ? :left : :stay) })
    end

    assert_match(/test_direction_picked_by_a_name.rb:\d+: `move` can be given :stay, which it does not take/, error.message)
  end

  def test_asking_about_a_picked_direction_answers_for_the_one_picked
    assert_moves_alike(proc { |hero, _guards, n| hero.move(:left, by: 3) if hero.can_move?(n > 5 ? :left : :right) },
                       proc { |hero, _guards, n|
                         if n > 5
                           hero.move(:left, by: 3) if hero.can_move?(:left)
                         elsif hero.can_move?(:right)
                           hero.move(:left, by: 3)
                         end
                       })
  end
end
