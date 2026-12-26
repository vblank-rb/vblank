# frozen_string_literal: true

require "test_helper"
require "forwardable"

# A character that keeps its own sprite and gives where it is by a rule with a choice in it.
class FollowedByRule
  def initialize(sprite)
    @sprite = sprite
    @ahead = 0
  end

  def lean(to) = @ahead = to
  def x = @ahead == 1 ? @sprite.x + 16 : @sprite.x
  def y = @sprite.y
  def move_to(x, y) = @sprite.move_to(x, y)
end

# A character that hands where it is on from its sprite, with no `def` of its own.
class FollowedByDelegator
  extend Forwardable

  def_delegators :@sprite, :x, :y

  def initialize(sprite) = @sprite = sprite
  def move_to(x, y) = @sprite.move_to(x, y)
end

# The walking game these tests play, kept once for this file and for the test of the same game
# on the Advance's cartridge (test/lowering/gba/vblank/effects/packs/test_follow_camera_cartridge.rb).
module FollowCameraGames
  private def program(&block)
    VBlank.game("FOLLOW", consoles: [game_console], &block)
         .program(console: game_console)
  end

  # A green world with one blue tile as a landmark you can watch slide by, and a red
  # character in the middle of the screen with the camera locked onto it.
  private def walking_game(at: nil, &extra)
    program do
      screen :tiled
      image(:grass, "#" => :green) { (["#" * 8] * 8).join("\n") }
      image(:mark, "#" => :blue) { (["#" * 8] * 8).join("\n") }
      image(:guy, "#" => :red) { (["#" * 8] * 8).join("\n") }
      tiles :terrain, "." => :grass, "M" => :mark
      # One blue cell at column 20, row 10 — world pixels 160..167, 80..87.
      map = (0...32).map { |r| (0...32).map { |c| r == 10 && c == 20 ? "M" : "." }.join }
      world = background :world, tiles: :terrain, map: map

      hero = sprite :guy, at: [0, 0]
      hero.center_on_screen
      camera_follows hero, across: world, at: at

      game_loop { instance_exec(hero, &extra) if extra }
    end
  end
end

# The follow camera — `camera_follows`, which keeps a character where it stands on the
# screen and moves the world under it instead.
#
# The claim to test is a swap: the game moves the sprite, and what actually moves is the
# WORLD. So every test here looks at two things at once — that the character's picture
# has not moved on screen, and that the scenery has. Reading only one of them would pass
# for a game where nothing happens at all.
#
# The same on the Advance's cartridge is in
# test/lowering/gba/vblank/effects/packs/test_follow_camera_cartridge.rb.
class TestFollowCamera < Minitest::Test
  include FollowCameraGames

  RED = VBlank::Graphics::Color.resolve(:red)
  BLUE = VBlank::Graphics::Color.resolve(:blue)
  GREEN = VBlank::Graphics::Color.resolve(:green)

  private def screen_width = VBlank::Console.described(game_console).screen_width
  private def screen_height = VBlank::Console.described(game_console).screen_height

  # The leftmost column of the character's own colour, on the row through its middle.
  private def hero_left(screen)
    (0...screen_width).find { |x| screen.pixel(x, screen_height / 2) == RED }
  end

  # The leftmost column of the landmark, or nil once it has slid off. Read on a row the
  # landmark covers wherever the world has been scrolled to, and which the character —
  # pinned in the middle — is never on the same column of.
  private def mark_left(screen)
    (0...screen_width).find { |x| screen.pixel(x, 81) == BLUE }
  end

  # The sprite's own position says where it sits on the screen, which under a follow
  # camera is a different question from where it stands in the world. `at:` answers the
  # second one, and this is the test that they really are different: two games whose
  # sprites sit in the same place show different parts of the world.
  def test_at_says_where_in_the_world_the_character_starts
    here = game_player.run(walking_game(at: [screen_width / 2, screen_height / 2]), frames: 2).screen
    there = game_player.run(walking_game(at: [(screen_width / 2) + 20, screen_height / 2]), frames: 2).screen

    assert_equal hero_left(here), hero_left(there), "the character sits in the same spot either way"
    assert_equal mark_left(here) - 20, mark_left(there),
                 "but starting twenty pixels into the world shows the scenery twenty pixels along"
  end

  # --- what the swap is for: the character is an ordinary sprite ---

  # The point of following is that the hero can be moved with the same verbs as any other
  # sprite, rather than being a pair of world-position variables the game keeps by hand.
  # Facing is the visible proof: `move` picks the pose, and the camera follows anyway.
  def test_the_character_still_faces_the_way_it_moves
    prog = program do
      screen :tiled
      image(:grass, "#" => :green) { (["#" * 8] * 8).join("\n") }
      image(:l, "#" => :blue) { (["#" * 8] * 8).join("\n") }
      image(:r, "#" => :red) { (["#" * 8] * 8).join("\n") }
      tiles :terrain, "." => :grass
      world = background :world, tiles: :terrain, map: (0...32).map { "." * 32 }

      hero = sprite :l, at: [0, 0], facing: { left: :l, right: :r }
      hero.center_on_screen
      camera_follows hero, across: world

      game_loop do
        hero.move :right, by: 2 if held(:right)
        hero.move :left, by: 2 if held(:left)
      end
    end

    going_right = game_player.hold(:right).run(prog, frames: 4).screen
    going_left = game_player.hold(:left).run(prog, frames: 4).screen

    assert_equal RED, going_right.pixel(screen_width / 2, screen_height / 2), "moving right swapped to the right-facing pose"
    assert_equal BLUE, going_left.pixel(screen_width / 2, screen_height / 2), "and moving left to the left-facing one"
  end

  # --- centring, which is what kills the coordinate literals ---

  def test_center_on_screen_uses_the_sprites_own_size
    prog = program do
      screen :tiled
      image(:big, "#" => :red) { (["#" * 16] * 16).join("\n") }
      sprite(:big, at: [0, 0]).center_on_screen
      game_loop {}
    end
    screen = game_player.run(prog, frames: 2).screen

    left = (0...screen_width).find { |x| screen.pixel(x, screen_height / 2) == RED }
    right = (0...screen_width).reverse_each.find { |x| screen.pixel(x, screen_height / 2) == RED }
    assert_equal screen_width - 1 - right, left, "a 16-wide sprite has equal margins either side"
    assert_equal (screen_width - 16) / 2, left, "which for this one is the middle sixteen columns"
  end

  def test_following_on_a_bitmap_screen_is_a_friendly_error
    error = assert_raises(ArgumentError) do
      program do
        screen :bitmap
        image(:guy, "#" => :red) { (["#" * 8] * 8).join("\n") }
        camera_follows sprite(:guy, at: [0, 0]), across: :nothing
      end
    end
    assert_match(/screen :tiled/, error.message)
  end

  def test_following_something_that_is_not_a_background_is_a_friendly_error
    error = assert_raises(ArgumentError) do
      program do
        screen :tiled
        image(:guy, "#" => :red) { (["#" * 8] * 8).join("\n") }
        camera_follows sprite(:guy, at: [0, 0]), across: :world
      end
    end
    assert_match(/background/, error.message)
  end

  def test_a_nonsense_starting_place_is_a_friendly_error
    error = assert_raises(ArgumentError) { walking_game(at: 120) }
    assert_match(/at: \[120, 80\]/, error.message)
  end

  # One camera can follow one character. Two would fight over the same world every frame,
  # each undoing the other, which looks like a bug in the framework rather than in the game.
  def test_following_a_second_character_is_a_friendly_error
    error = assert_raises(ArgumentError) do
      program do
        screen :tiled
        image(:grass, "#" => :green) { (["#" * 8] * 8).join("\n") }
        image(:guy, "#" => :red) { (["#" * 8] * 8).join("\n") }
        tiles :terrain, "." => :grass
        world = background :world, tiles: :terrain, map: (0...32).map { "." * 32 }
        camera_follows sprite(:guy, at: [10, 10]), across: world
        camera_follows sprite(:guy, at: [50, 50]), across: world
      end
    end
    assert_match(/one character/, error.message)
  end

  # The camera asks a character of the game's own where it is on each pass, never once: the
  # character leans 16 ahead on every other pass, and the world slides 16 each time.
  def test_a_character_of_the_games_own_is_asked_where_it_is_on_each_pass
    prog = program do
      screen :tiled
      image(:grass, "#" => :green) { (["#" * 8] * 8).join("\n") }
      image(:guy, "#" => :red) { (["#" * 8] * 8).join("\n") }
      tiles :terrain, "." => :grass
      world = background :world, tiles: :terrain, map: (0...32).map { "." * 32 }
      hero = FollowedByRule.new(sprite(:guy, at: [50, 50]))
      camera_follows hero, across: world
      k = 0
      game_loop do
        k += 1
        hero.lean(k & 1)
        halt if k >= 8
      end
    end

    assert_equal 64, game_player.run(prog, frames: 20).background(:world).scroll_x
  end

  def test_a_character_that_hands_its_place_on_from_a_sprite_is_followed
    scrolls = [->(sprite) { sprite }, ->(sprite) { FollowedByDelegator.new(sprite) }].map do |character|
      prog = program do
        screen :tiled
        image(:grass, "#" => :green) { (["#" * 8] * 8).join("\n") }
        image(:guy, "#" => :red) { (["#" * 8] * 8).join("\n") }
        tiles :terrain, "." => :grass
        world = background :world, tiles: :terrain, map: (0...32).map { "." * 32 }
        ball = sprite(:guy, at: [50, 50])
        camera_follows character.call(ball), across: world
        k = 0
        game_loop do
          k += 1
          ball.x += 3
          halt if k >= 8
        end
      end
      game_player.run(prog, frames: 20).background(:world).scroll_x
    end

    assert_operator scrolls.first, :>, 0
    assert_equal scrolls.first, scrolls.last
  end

  # --- guardrail ---

  private def warnings(prog)
    VBlank::IR::Guardrails::Validator.new.run(prog, autofix: false).warnings.map(&:check)
  end

  def test_a_follow_camera_with_no_game_loop_is_caught
    prog = program do
      screen :tiled
      image(:grass, "#" => :green) { (["#" * 8] * 8).join("\n") }
      image(:guy, "#" => :red) { (["#" * 8] * 8).join("\n") }
      tiles :terrain, "." => :grass
      world = background :world, tiles: :terrain, map: (0...32).map { "." * 32 }
      camera_follows sprite(:guy, at: [10, 10]), across: world
      halt
    end

    assert_includes warnings(prog), :follow_camera_needs_game_loop
  end

  def test_a_follow_camera_inside_a_game_loop_is_not_flagged
    refute_includes warnings(walking_game), :follow_camera_needs_game_loop
  end
end
