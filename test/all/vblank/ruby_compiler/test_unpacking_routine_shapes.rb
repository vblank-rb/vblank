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

  # Text kept as bytes, by name, and where each name's bytes go in a slot.
  EXTRAS = { first: "AB".b, second: ("wxyz" * 18).b }.freeze
  STARTS = { first: 0, second: 4 }.freeze

  # An object a routine makes, of a class of the port's own, holding the routine's handles.
  # Its method hands each pixel it works out to the block it was given.
  class Lines
    def initialize(builder, copy, pack)
      @builder = builder
      @copy = copy
      @pack = pack
    end

    def letter(number, column:, &put)
      @builder.repeat(3) do |x|
        @builder.repeat(2) { |y| put.call(column + x, y, @copy.byte(number + x)) }
      end
    end

    private def secret = yield

    def each_pixel(number)
      @builder.repeat(2) { |x| yield x, @copy.byte(number + x) }
    end
  end
end

# A data pack's unpacking routine (`slots.fill_from_copy`) written in the shapes a port's own
# routine takes, in a game on the compiler. Each case gives the bytes the routine makes.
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
    end
  end

# What the copy holds is worked out as the routine runs, and it is one of the names a `*names`
# holds: the method counts the names, so the count is known before any value is.
def test_a_value_read_from_the_copy_given_to_a_rest_parameter_is_counted
  Dir.mktmpdir do |folder|
    from = original(folder)
    _packs, player = packs_and_player do
      pack = data_pack(from: from, version: "1") do |slots|
        slots.numbers :out, count: 8, width: :byte, signed: false
        slots.fill_from_copy { |copy, given| given[:out][0] = UnpackingShapes.counted(1, copy.byte(SPEEDS_AT)) }
      end
      out = table :out, pack[:out]
      total = 0
      game_loop { total = out[0] }
    end

    assert_equal 2, player[:total]
  end
end

  # `bytes.each_byte.with_index { |byte, n| ... }` of Strings a Hash of the port's own holds,
  # one past the most rounds the build writes out.
  def test_each_byte_with_index_walks_the_bytes_of_a_string
    Dir.mktmpdir do |folder|
      from = original(folder)
      packs, player = packs_and_player do
        pack = data_pack(from: from, version: "1") do |slots|
          slots.numbers :out, count: 80, width: :byte, signed: false
          slots.fill_from_copy do |_copy, given|
            UnpackingShapes::EXTRAS.each do |name, bytes|
              at = UnpackingShapes::STARTS.fetch(name)
              bytes.each_byte.with_index { |byte, n| given[:out][at + n] = byte }
            end
          end
        end
        out = table :out, pack[:out]
        total = 0
        game_loop { total = out[0] + out[1] + out[4] + out[39] + out[75] }
      end

      assert_equal 65 + 66 + 119 + 122 + 122, player[:total]
    end
  end

  # `each_byte` with a block, and a byte used as the number it is.
  def test_each_byte_with_a_block_hands_each_byte_of_a_string
    Dir.mktmpdir do |folder|
      from = original(folder)
      packs, player = packs_and_player do
        pack = data_pack(from: from, version: "1") do |slots|
          slots.numbers :out, count: 8, width: :byte, signed: false
          slots.fill_from_copy do |copy, given|
            at = copy.byte(SPEEDS_AT) - 10
            "abc".each_byte do |byte|
              given[:out][at] = byte
              at += 1
            end
          end
        end
        out = table :out, pack[:out]
        total = 0
        game_loop { total = out[0] + out[2] }
      end

      assert_equal 97 + 99, player[:total]
    end
  end

  # `Lines.new(b, copy, pack).letter(n, ...) do |x, y, place| ... end`: a block given to a method
  # of an object the routine makes, which the method calls from loops of the game's.
  def test_a_block_given_to_a_method_of_an_object_the_routine_made_is_called_by_it
    Dir.mktmpdir do |folder|
      from = original(folder)
      packs, player = packs_and_player do
        pack = data_pack(from: from, version: "1") do |slots|
          slots.numbers :out, count: 32, width: :byte, signed: false
          slots.fill_from_copy do |copy, given|
            tiles = given[:out]
            UnpackingShapes::Lines.new(self, copy, given).letter(SPEEDS_AT, column: 1) do |x, y, place|
              tiles[(y * 8) + x] = place if place != 0
            end
          end
        end
        out = table :out, pack[:out]
        total = 0
        game_loop { total = out[1] + out[2] + out[3] + out[9] + out[10] + out[11] }
      end

      # Each round's byte is the speed at that place of the made-up copy: 10, 30 and 50, twice.
      assert_equal (10 + 30 + 50) * 2, player[:total]
    end
  end

  # The same with `yield` in the method, and a local the block changes.
  def test_a_yield_in_a_method_of_an_object_the_routine_made_runs_the_block
    Dir.mktmpdir do |folder|
      from = original(folder)
      packs, player = packs_and_player do
        pack = data_pack(from: from, version: "1") do |slots|
          slots.numbers :out, count: 8, width: :byte, signed: false
          slots.fill_from_copy do |copy, given|
            sum = 0
            UnpackingShapes::Lines.new(self, copy, given).each_pixel(SPEEDS_AT) { |x, byte| sum += byte + x }
            given[:out][0] = sum
          end
        end
        out = table :out, pack[:out]
        total = 0
        game_loop { total = out[0] }
      end

      assert_equal 10 + 30 + 1, player[:total]
    end
  end

  # `each_byte` is a String's: an Array or a Range has none, and Ruby stops there.
  def test_each_byte_with_index_on_an_array_or_a_hash_is_refused_naming_each_byte
    Dir.mktmpdir do |folder|
      from = original(folder)
      refused("each_byte of an Array", /`each_byte`/, on: :compiled) do
        pack = data_pack(from: from, version: "1") do |slots|
          slots.numbers :out, count: 8, width: :byte, signed: false
          slots.fill_from_copy do |_copy, given|
            [1, 2, 3].each_byte.with_index { |byte, n| given[:out][n] = byte }
          end
        end
        out = table :out, pack[:out]
        total = 0
        game_loop { total = out[0] }
      end
      refused("each_byte of a Hash", /`each_byte`/, on: :compiled) do
        pack = data_pack(from: from, version: "1") do |slots|
          slots.numbers :out, count: 8, width: :byte, signed: false
          slots.fill_from_copy do |_copy, given|
            UnpackingShapes::STARTS.each_byte.with_index { |byte, n| given[:out][n] = byte }
          end
        end
        out = table :out, pack[:out]
        total = 0
        game_loop { total = out[0] }
      end
    end
  end

  # A `private` or `protected` method is not one a routine may call on an object it made.
  def test_a_private_method_given_a_block_on_an_object_the_routine_made_is_a_stop_as_the_routine_runs
    Dir.mktmpdir do |folder|
      from = original(folder)
      error = assert_raises(ArgumentError) do
        VBlank::Cartridge::EvaluatedGame.new(game_block_for(:compiled, proc do
          pack = data_pack(from: from, version: "1") do |slots|
            slots.numbers :out, count: 8, width: :byte, signed: false
            slots.fill_from_copy do |copy, given|
              UnpackingShapes::Lines.new(self, copy, given).secret { given[:out][0] = 1 }
            end
          end
          out = table :out, pack[:out]
          total = 0
          game_loop { total = out[0] }
        end)).made_data_pack_file
      end

      assert_match(/private method 'secret' called for an instance of/, error.message)
    end
  end

  # Given only numbers, a method that pushes onto its rest is run while the game
  # builds: Ruby's own answer.
  def test_a_push_to_a_rest_given_only_numbers_is_run_while_building
    Dir.mktmpdir do |folder|
      from = original(folder)
      _packs, player = packs_and_player do
        pack = data_pack(from: from, version: "1") do |slots|
          slots.numbers :out, count: 8, width: :byte, signed: false
          slots.fill_from_copy { |_copy, given| given[:out][0] = UnpackingShapes.pushed(1, 2) }
        end
        out = table :out, pack[:out]
        total = 0
        game_loop { total = out[0] }
      end

      assert_equal 2, player[:total]
    end
  end

  # What a method's `*rest` holds is its own Array, which a line cannot change.
  def test_a_change_to_a_rest_parameter_is_refused_naming_the_parameter
    Dir.mktmpdir do |folder|
      from = original(folder)
      refused("push to a rest", /`\*names`, a method's rest parameter/, on: :compiled) do
        pack = data_pack(from: from, version: "1") do |slots|
          slots.numbers :out, count: 8, width: :byte, signed: false
          slots.fill_from_copy { |copy, given| given[:out][0] = UnpackingShapes.pushed(copy, 2) }
        end
        out = table :out, pack[:out]
        total = 0
        game_loop { total = out[0] }
      end
    end
  end

  private

  # The pack file the compiler makes of +game+, by front end, and the compiled game played for two
  # passes.
  def packs_and_player(&game)
    packs = %i[compiled].to_h do |front_end|
      [front_end, VBlank::Cartridge::EvaluatedGame.new(game_block_for(front_end, game)).made_data_pack_file]
    end
    [packs, played_game(2, :compiled, &game)]
  end
end
