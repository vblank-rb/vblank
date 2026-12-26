# frozen_string_literal: true

require "test_helper"
require "compiled_program"
require "tmpdir"

# A build learns that a number it keeps is below another for the next round, and a bound it learns
# may not cost the round after it anything it had without one.
class TestRoundsOfBounds < Minitest::Test
  include CompiledProgram

  # A face for each kind of piece, at keys that are not a run, so the slot is found by comparing.
  ROUND_FACES = { 1 => :up, 2 => :down, 5 => :left, 6 => :right }.freeze

  # Each sprite of an Array is turned in turn, by a Hash read with a key the game changes.
  private def game_turning(sprites, runs_file = nil, keys: [1, 2, 5, 6])
    proc do
      File.write(runs_file, "x", mode: "a") if runs_file
      screen :tiled
      image(:up_art, "#" => :red) { (["#" * 8] * 8).join("\n") }
      image(:down_art, "#" => :green) { (["#" * 8] * 8).join("\n") }
      image(:left_art, "#" => :blue) { (["#" * 8] * 8).join("\n") }
      image(:right_art, "#" => :white) { (["#" * 8] * 8).join("\n") }
      pieces = Array.new(sprites) do |i|
        sprite :piece, at: [8 * (i % 16), 16 + (8 * (i / 16))],
                       facing: { up: :up_art, down: :down_art, left: :left_art, right: :right_art }
      end
      kinds = Array.new(sprites) { |i| keys[i % 4] }
      t = 0
      game_loop do
        t += 1
        kinds[t % sprites] = keys[t & 3]
        pieces.size.times do |square|
          piece = kinds[square]
          if piece == 0 # rubocop:disable Style/NumericPredicate -- the game's test
            pieces[square].hide
          else
            pieces[square].face ROUND_FACES.fetch(piece)
            pieces[square].show
          end
        end
      end
    end
  end

  # Two places and a number for each, and a Hash read with a key of another Array.
  PAIR = [3, 5].freeze
  KEYS = [1, 2, 5, 6].freeze
  SCORES = { 1 => 10, 2 => 20, 5 => 30, 6 => 40 }.freeze

  # A method of the game's: its first number is a place in PAIR, and its second is any number.
  module Reads
    def self.of_pair(place, more) = PAIR[place] + more
  end

  # BoundedNames with the numbers the builder gives its variables stood in for.
  module Numbered
    def hidden_variable(_why, like: nil) = VBlank::IR::Build.var_ref(:"made_#{@made = @made.to_i + 1}")
  end

  # Two lines of the compiler that make a variable for the same line of a game.
  class Maker
    include Numbered
    include VBlank::RubyCompiler::BoundedNames

    def slot = hidden_variable(:copy)
    def place = hidden_variable(:copy)

    def known_as(variable) = name_across_builds(variable.name)
  end

  # A build that knows more makes fewer variables, or more, before the same one.
  def test_a_variable_is_known_by_the_same_name_whatever_else_the_build_made
    both = Maker.new
    slot = both.slot
    place = both.place
    one = Maker.new
    alone = one.place
    twice = Maker.new
    twice.place

    assert_equal one.known_as(alone), both.known_as(place)
    assert_equal one.known_as(alone), twice.known_as(twice.place)
    refute_equal both.known_as(slot), both.known_as(place)
  end

  # A method's parameters are copied by one line of the compiler, and each has a bound of its own.
  def test_variables_one_line_makes_for_two_things_are_known_apart
    maker = Maker.new
    square = maker.making_variables_for(:square) { maker.slot }
    way = maker.making_variables_for(:way) { maker.slot }

    refute_equal maker.known_as(square), maker.known_as(way)
  end

  # How many rounds the game took to build with nothing kept from a build before.
  private def rounds_of(sprites)
    Dir.mktmpdir("rounds-of-bounds") do |folder|
      runs_file = File.join(folder, "runs")
      VBlank::RubyCompiler::KnownSeed.with(folder: folder, forced: true) do
        compiled_program(&game_turning(sprites, runs_file))
      end
      File.size(runs_file)
    end
  end

  # How many range checks a build of the game holds and how many rounds it took, the first time and
  # again from what the first build kept, as `vblank run` builds.
  private def built_twice(&game)
    Dir.mktmpdir("rounds-of-bounds") do |folder|
      runs_file = File.join(folder, "runs")
      Array.new(2) do
        File.write(runs_file, "")
        program = VBlank::RubyCompiler::KnownSeed.with(folder: folder, forced: true) do
          VBlank::RubyCompiler::KnownSeed.starting_from_kept_places(err: StringIO.new) do
            compiled_program do
              File.write(runs_file, "x", mode: "a")
              screen :tiled
              instance_exec(&game)
            end
          end
        end
        [program.walk.count { |node| node.kind == :stop }, File.size(runs_file)]
      end
    end
  end

  # Each of the next games makes two numbers with one line of the compiler, one with a bound and
  # one with none. The one with a bound is read with no range check.
  def test_each_parameter_of_a_method_keeps_its_own_bound
    built = built_twice do
      out = 0
      t = 0
      game_loop do
        t += 1
        out += Reads.of_pair(t % 2, t)
      end
    end

    assert_equal [[0, 2], [0, 1]], built
  end

  def test_each_name_of_a_multiple_assignment_keeps_its_own_bound
    built = built_twice do
      out = 0
      t = 0
      game_loop do
        t += 1
        place, more = t % 2, t # rubocop:disable Style/ParallelAssignment -- the two made by one line
        out += PAIR[place] + more
      end
    end

    assert_equal [[0, 2], [0, 1]], built
  end

  def test_each_name_of_a_block_keeps_its_own_bound
    built = built_twice do
      out = 0
      t = 0
      game_loop do
        t += 1
        [[t % 2, t]].each do |(place, more)|
          place %= 2
          more %= 100
          out += PAIR[place] + more
        end
      end
    end

    assert_equal [[0, 2], [0, 1]], built
  end

  # The first round is built before `z` is known to be a variable, so it learns a bound for `b`
  # that is too low for the game. The next learns the right one in its place.
  def test_a_bound_learnt_too_low_by_a_round_thrown_away_is_learnt_again
    built = built_twice do
      z = t = u = out = 0
      scores = [1, 2, 4, 8]
      game_loop do
        t += 1
        z = (z + 1) % 4
        a, b = u, t & 1 # rubocop:disable Style/ParallelAssignment -- the game's own lines
        out += PAIR[a % 2] + scores[b]
        a, b = t - 3, z # rubocop:disable Style/ParallelAssignment
        out += scores[b] + a
        u = t % 4
      end
    end

    assert_equal [0, 0], built.map(&:first)
  end

  # The last round hands the method a number with no bound, and its read alone is checked.
  def test_each_round_of_a_loop_keeps_its_own_bounds
    built = built_twice do
      out = 0
      t = 0
      game_loop do
        t += 1
        3.times { |i| out += Reads.of_pair(i == 2 ? t : t % 2, i) }
      end
    end

    assert_equal [[1, 2], [1, 1]], built
  end

  def test_a_hash_read_with_a_key_of_an_array_takes_no_more_rounds_beside_a_number_with_no_bound
    built = built_twice do
      out = 0
      t = 0
      game_loop do
        t += 1
        place, more = t % 4, t # rubocop:disable Style/ParallelAssignment -- the two made by one line
        out += SCORES.fetch(KEYS[place]) + more
      end
    end

    assert_equal [[1, 2], [1, 1]], built
  end

  def test_a_game_with_more_sprites_to_turn_takes_no_more_rounds
    rounds = [4, 16, 32].map { |sprites| rounds_of(sprites) }

    # One round finds the bounds, and the next is settled.
    assert_equal [2, 2, 2], rounds
  end

  # The build's first round knows the slot is one of the Hash's keys, and its second has also
  # learnt the bound of all the numbers the slot can hold, one more. The read is as short as before.
  def test_a_bound_learnt_of_a_hash_read_s_slot_adds_nothing_to_the_read
    program = compiled_program(&game_turning(4))
    copied = program.walk.count do |node|
      node.kind == :set && node.value.kind == :var_ref && node.value.name.start_with?(VBlank::IR::Build::KEPT_VARIABLE_PREFIX)
    end

    assert_equal 0, copied
  end

  def test_a_key_the_hash_does_not_hold_stops_the_game_after_the_bound_is_learnt
    program = compiled_program(&game_turning(4, keys: [1, 2, 5, 3]))

    error = assert_raises(VBlank::IR::ProgramError) { game_player.run(program, frames: 3) }

    assert_match(/key not found/, error.message)
  end

  def test_each_sprite_is_turned_to_the_face_its_key_gives
    program = compiled_program(&game_turning(4))
    colors = %i[red green blue white].map { |name| VBlank::Testing.shown(VBlank::Graphics::Color.resolve(name)) }
    screen = game_player.run(program, frames: 1 + framework_drawing_lag).screen
    # Pass 1 gives sprite 1 the key 2, and the others keep the keys they started with: 1, 5 and 6.
    seen = [0, 1, 2, 3].map { |i| screen.pixel((8 * i) + 2, 18) }

    assert_equal colors, seen
  end
end
