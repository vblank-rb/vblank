# frozen_string_literal: true

require "test_helper"
require "stringio"

# A sprite's place takes two bytes of work memory on the Color when the build proves each number
# stays in two, not four. The runtime reads a sprite's place as the low two bytes of each number
# (Runtime::KeptSprites, rt_sprite_posed_read), so two bytes hold all it reads, and a sprite that
# goes off any edge is hidden or clipped as the interpreter shows it.
class TestGBCSpritePlaceStorage < Minitest::Test
  GBC = VBlank::IR::Backends::GBC
  SPRITES = 3

  # Sprites that walk across the screen and past every edge, wrapping at a number the proof bounds
  # (a remainder: 0 to 239 across, 0 to 191 down).
  private def walking_game
    b = Builder.new(options: VBlank::Cartridge::Options.new(console: :gbc))
    b.instance_eval do
      screen :tiled
      image(:dot, "#" => :white, "." => :red) { (["#.#.#.#."] * 8).join("\n") }
      walkers = Array.new(SPRITES) { |n| sprite :dot, at: [8 + (n * 40), 8 + (n * 20)] }
      game_loop do
        walkers.each_with_index do |walker, n|
          walker.x = (walker.x + 3 + n) % 240
          walker.y = (walker.y + 2 + n) % 192
        end
      end
    end
    b.finalize_program
    b.program
  end

  # The same walkers, each with a pose the game steps, so each is placed from a block of its
  # numbers (Lowering::Picture#posed_sprite_block).
  private def posed_walking_game
    b = Builder.new(options: VBlank::Cartridge::Options.new(console: :gbc))
    b.instance_eval do
      screen :tiled
      image(:dot_a, "#" => :white, "." => :red) { (["#.#.#.#."] * 8).join("\n") }
      image(:dot_b, "#" => :white, "." => :blue) { (["##..##.."] * 8).join("\n") }
      walkers = Array.new(SPRITES) { |n| sprite :dot_a, at: [8 + (n * 40), 8 + (n * 20)], facing: { dot_a: :dot_a, dot_b: :dot_b } }
      step = var :step, 0
      game_loop do
        step = (step + 1) % 2
        walkers.each_with_index do |walker, n|
          walker.face %i[dot_a dot_b], showing: step
          walker.x = (walker.x + 3 + n) % 240
          walker.y = (walker.y + 2 + n) % 192
        end
      end
    end
    b.finalize_program
    b.program
  end

  private def built_game(program = walking_game)
    VBlank::Console.for(:gbc).builder.cartridge_for(program, title: "PLACE").built
  end

  def test_a_sprites_place_is_kept_in_two_bytes_when_the_build_proves_it_small
    built = built_game
    places = (1..SPRITES).flat_map { |n| [:"__obj#{n}_x", :"__obj#{n}_y"] }

    assert_equal [2] * places.size, places.map { |name| built.variable_bytes(name) }
  end

  def test_sprites_walking_past_every_edge_are_placed_as_the_interpreter_places_them
    GBC::CheckedRun.new.run(walking_game, frames: 200)
  end

  def test_posed_sprites_keep_their_place_in_two_bytes_and_walk_past_every_edge_as_the_interpreter_shows
    built = built_game(posed_walking_game)
    assert_equal 2, built.variable_bytes(:__obj1_x)
    GBC::CheckedRun.new.run(posed_walking_game, frames: 200)
  end

  # What three walking sprites keep a pass awake, as a share of a frame, with each place kept in four
  # bytes: placed one at a time, and placed from their blocks. Kept in two they read the same two
  # bytes of each place in the block and fewer in the one-at-a-time code, so neither costs more.
  AWAKE_WITH_FOUR_BYTES = 0.1
  AWAKE_POSED_WITH_FOUR_BYTES = 0.127

  private def awake_share(program)
    rom = VBlank::Console.for(:gbc).builder.cartridge_for(program, title: "PLACE")
    1 - rom.profile(out: StringIO.new, frames: 60).idle_share
  end

  def test_placing_sprites_with_two_byte_places_costs_no_more_of_a_frame
    assert_operator awake_share(walking_game), :<=, AWAKE_WITH_FOUR_BYTES
    assert_operator awake_share(posed_walking_game), :<=, AWAKE_POSED_WITH_FOUR_BYTES
  end

  # Sprites that go left and up past the edges, so a place is negative as two bytes, and one place
  # written a number and then written the same number again.
  private def retreating_game
    b = Builder.new(options: VBlank::Cartridge::Options.new(console: :gbc))
    b.instance_eval do
      screen :tiled
      image(:dot, "#" => :white) { (["########"] * 8).join("\n") }
      walkers = Array.new(SPRITES) { |n| sprite :dot, at: [100 + (n * 8), 80] }
      steady = sprite :dot, at: [20, 20]
      game_loop do
        walkers.each_with_index do |walker, n|
          walker.x = ((walker.x - 3 - n) % 300) - 40
          walker.y = ((walker.y - 2) % 250) - 40
        end
        steady.x = 40
        steady.y = 30
      end
    end
    b.finalize_program
    b.program
  end

  def test_sprites_going_off_the_left_and_top_are_placed_as_the_interpreter_places_them
    GBC::CheckedRun.new.run(retreating_game, frames: 200)
  end

  # Thirty sprites of one scene named narrow by the game: the check that a place was changed is
  # jumped over by more than a short jump reaches, and the build must still link.
  def test_a_narrow_variable_many_sprites_are_placed_from_still_builds
    b = Builder.new(options: VBlank::Cartridge::Options.new(console: :gbc))
    b.instance_eval do
      screen :tiled
      image(:dot, "#" => :white) { (["########"] * 8).join("\n") }
      showing = var :showing, 0, width: :byte
      scene :one do
        Array.new(30) { |n| sprite :"p#{n}", image: :dot, at: [8 + ((n % 16) * 8), 16 + ((n / 16) * 8)] }
        showing = 1
      end
      scene :two do
        showing = 0
      end
      game_loop { call({ 0 => :one, 1 => :two }, number: :showing) }
    end
    b.finalize_program
    built_game(b.program)
  end

  # A pose the game declared one byte wide and sets to a written number, over and over, then a
  # different one: the sprite is marked changed only when the number differs, with one byte compared.
  def test_a_one_byte_pose_written_a_literal_number_shows_as_the_interpreter_shows
    b = Builder.new(options: VBlank::Cartridge::Options.new(console: :gbc))
    b.instance_eval do
      screen :tiled
      image(:dot_a, "#" => :white) { (["########"] * 8).join("\n") }
      image(:dot_b, "#" => :red, "." => :blue) { (["##..##.."] * 8).join("\n") }
      hero = sprite :dot_a, at: [40, 40], facing: { dot_a: :dot_a, dot_b: :dot_b }
      frame = var :frame, 0
      pose = var :pose, 0, width: :byte
      game_loop do
        frame += 1
        if frame % 7 == 0
          pose = 1
        else
          pose = 0
        end
        hero.face %i[dot_a dot_b], showing: pose
      end
    end
    b.finalize_program
    GBC::CheckedRun.new.run(b.program, frames: 100)
  end

  # Sprites whose pose is a number the game steps through a range that includes numbers below
  # nought and past the poses, so the runtime tells a pose in range from one out of it, as many bytes
  # as the proof leaves the pose (NarrowVariables::Roles).
  private def stepping_game(modulus:, below:)
    b = Builder.new(options: VBlank::Cartridge::Options.new(console: :gbc))
    b.instance_eval do
      screen :tiled
      image(:dot_a, "#" => :white) { (["########"] * 8).join("\n") }
      image(:dot_b, "#" => :red) { (["########"] * 8).join("\n") }
      walkers = Array.new(SPRITES) { |n| sprite :dot_a, at: [20 + (n * 30), 40], facing: { dot_a: :dot_a, dot_b: :dot_b } }
      step = var :step, 0
      game_loop do
        step = ((step + 1) % modulus) - below
        walkers.each { |walker| walker.face %i[dot_a dot_b], showing: step }
      end
    end
    b.finalize_program
    b.program
  end

  def test_a_pose_proven_in_a_byte_is_kept_and_read_as_one_byte_and_shows_as_the_interpreter_shows
    program = stepping_game(modulus: 6, below: 2)
    assert_equal 1, built_game(program).variable_bytes(:step)
    GBC::CheckedRun.new.run(program, frames: 60)
  end

  def test_a_pose_proven_in_two_bytes_is_kept_and_read_as_two_bytes_and_shows_as_the_interpreter_shows
    program = stepping_game(modulus: 700, below: 3)
    assert_equal 2, built_game(program).variable_bytes(:step)
    GBC::CheckedRun.new.run(program, frames: 320)
  end

  def test_a_pose_the_proof_cannot_bound_is_kept_whole_and_shows_as_the_interpreter_shows
    b = Builder.new(options: VBlank::Cartridge::Options.new(console: :gbc))
    b.instance_eval do
      screen :tiled
      image(:dot_a, "#" => :white) { (["########"] * 8).join("\n") }
      image(:dot_b, "#" => :red) { (["########"] * 8).join("\n") }
      walker = sprite :dot_a, at: [20, 40], facing: { dot_a: :dot_a, dot_b: :dot_b }
      step = var :step, 1
      game_loop do
        step = (step * 3) + 1
        walker.face %i[dot_a dot_b], showing: step
      end
    end
    b.finalize_program
    program = b.program
    assert_equal 4, built_game(program).variable_bytes(:step)
    GBC::CheckedRun.new.run(program, frames: 60)
  end

  # A sprite hidden and shown as the game runs, with two poses so it is placed from a block: whether
  # it is on is a variable proven in a byte, read as one byte.
  def test_a_sprite_hidden_and_shown_has_its_on_kept_in_a_byte_and_shows_as_the_interpreter_shows
    b = Builder.new(options: VBlank::Cartridge::Options.new(console: :gbc))
    b.instance_eval do
      screen :tiled
      image(:dot_a, "#" => :white) { (["########"] * 8).join("\n") }
      image(:dot_b, "#" => :red) { (["########"] * 8).join("\n") }
      walker = sprite :dot_a, at: [20, 40], facing: { dot_a: :dot_a, dot_b: :dot_b }
      frame = var :frame, 0
      game_loop do
        frame = (frame + 1) % 8
        walker.face %i[dot_a dot_b], showing: frame % 2
        if frame < 3
          walker.hide
        else
          walker.show
        end
      end
    end
    b.finalize_program
    program = b.program
    assert_equal 1, built_game(program).variable_bytes(:__obj1_on)
    GBC::CheckedRun.new.run(program, frames: 60)
  end
end
