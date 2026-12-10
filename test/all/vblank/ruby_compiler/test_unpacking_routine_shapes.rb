# frozen_string_literal: true

require "test_helper"
require "tmpdir"
require "ruby_answers"
require "made_up_original"

# Methods of a port's own that an unpacking routine calls, written the ways a port writes them.
module UnpackingShapes
  # A method that takes the rest of its arguments, and hands them on as a splat.
  def self.counted(base, *names) = base + names.size
  def self.forwarded(base, *names) = counted(base, *names) * 2
  def self.anonymous(base, *) = base
  def self.pushed(base, *names)
    names << base
    names.size
  end
end

# A data pack's unpacking routine (`slots.fill_from_copy`) written in the shapes a port's own
# routine takes, in a game on the compiler. The answer key is the same routine on the old front end.
class TestUnpackingRoutineShapes < Minitest::Test
  include RubyAnswers
  include MadeUpOriginal

  # `def of(part, *names)`: the names after the first are an Array, and `*names` at a call spreads
  # it again.
  def test_a_method_that_takes_the_rest_of_its_arguments_is_called_by_a_routine
    Dir.mktmpdir do |folder|
      from = original(folder)
      packs, player = packs_and_player do
        pack = data_pack(from: from, version: "1") do |slots|
          slots.numbers :out, count: 8, width: :byte, signed: false
          slots.fill_from_copy do |copy, given|
            base = copy.byte(SPEEDS_AT)
            given[:out][0] = UnpackingShapes.counted(base, :a, :b)
            given[:out][1] = UnpackingShapes.counted(base)
            given[:out][2] = UnpackingShapes.forwarded(base, :a, :b, :c)
            given[:out][3] = UnpackingShapes.anonymous(base, :a)
          end
        end
        out = table :out, pack[:out]
        total = 0
        game_loop { total = out[0] + out[1] + out[2] + out[3] }
      end

      assert_equal 12 + 10 + 26 + 10, player[:total]
      assert_equal packs.fetch(:rewritten), packs.fetch(:compiled)
    end
  end

  # What the copy holds is worked out as the routine runs, so it cannot be one of the names
  # a `*names` holds.
  def test_a_value_read_from_the_copy_given_to_a_rest_parameter_is_refused
    Dir.mktmpdir do |folder|
      from = original(folder)
      refused("a played value in *names", /`\*names` given a value the game works out/, on: :compiled) do
        pack = data_pack(from: from, version: "1") do |slots|
          slots.numbers :out, count: 8, width: :byte, signed: false
          slots.fill_from_copy { |copy, given| given[:out][0] = UnpackingShapes.counted(1, copy.byte(SPEEDS_AT)) }
        end
        out = table :out, pack[:out]
        game_loop { out[0] }
      end
    end
  end

  # What a method's `*rest` holds is its own Array, which a line cannot change.
  def test_a_change_to_a_rest_parameter_is_refused_naming_the_parameter
    Dir.mktmpdir do |folder|
      from = original(folder)
      refused("push to a rest", /`\*names`, a method's rest parameter/, on: :compiled) do
        pack = data_pack(from: from, version: "1") do |slots|
          slots.numbers :out, count: 8, width: :byte, signed: false
          slots.fill_from_copy { |_copy, given| given[:out][0] = UnpackingShapes.pushed(1, 2) }
        end
        out = table :out, pack[:out]
        total = 0
        game_loop { total = out[0] }
      end
    end
  end

  private

  # The game +game+ built on both front ends: the pack file each made, by front end, and the
  # compiled game played for two passes.
  def packs_and_player(&game)
    packs = BOTH.to_h do |front_end|
      [front_end, VBlank::Cartridge::EvaluatedGame.new(game_block_for(front_end, game)).made_data_pack_file]
    end
    [packs, played_game(2, :compiled, &game)]
  end
end
