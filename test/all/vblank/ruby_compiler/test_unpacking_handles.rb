# frozen_string_literal: true

require "test_helper"
require "tmpdir"
require "ruby_answers"
require "made_up_original"
require "handed_unpacking"

# What a data pack's unpacking routine on the compiler may ask of the copy and the pack it is handed
# (RubyCompiler::UnpackingHandles), and what is refused in words.
class TestUnpackingHandles < Minitest::Test
  include RubyAnswers
  include MadeUpOriginal

  HANDLES = VBlank::RubyCompiler::UnpackingHandles

  def test_each_public_method_of_a_handle_is_on_one_list
    HANDLES::GAME_METHODS.each_key do |name|
      kind = Object.const_get(name)
      own = kind.public_instance_methods(false)
      listed = HANDLES::GAME_METHODS.fetch(name) + HANDLES::LIBRARY_METHODS.fetch(name)
      above = kind.ancestors.drop(1).flat_map { |each| [*HANDLES::GAME_METHODS[each.name], *HANDLES::LIBRARY_METHODS[each.name]] }

      assert_empty own - listed - above, "say in UnpackingHandles whether a routine calls each method of #{name}"
      assert_empty listed - own, "UnpackingHandles lists a method #{name} does not have"
    end
  end

  # Ruby takes a test as true, so the half would be read high byte first whatever the test answered.
  def test_a_test_the_routine_works_out_handed_as_a_setting_is_refused
    Dir.mktmpdir do |folder|
      from = original(folder)
      refused("big_endian: given a test", /A test the game works out, handed to `half`/, on: :compiled) do
        data_pack(from: from, version: "1") do |slots|
          slots.numbers :out, count: 2, width: :half, signed: false
          slots.fill_from_copy { |copy, given| given[:out][0] = copy.half(SPEEDS_AT, big_endian: copy.byte(0) == 1) }
        end
        game_loop { wait_vblank }
      end
    end
  end

  def test_a_method_of_a_handle_on_no_list_is_refused
    Dir.mktmpdir do |folder|
      from = original(folder)
      refused("a library's own method", /`hold_place`/, on: :compiled) do
        data_pack(from: from, version: "1") do |slots|
          slots.numbers :out, count: 1, width: :byte, signed: false
          slots.fill_from_copy { |copy, given| given[:out][0] = copy.hold_place(0) }
        end
        game_loop { wait_vblank }
      end
    end
  end

  # One program holds every part, so a pack whose parts are declared in two places (one in a file of
  # the game's, one in the game block) fills both.
  def test_parts_declared_in_two_places_are_both_filled
    Dir.mktmpdir do |folder|
      from = original(folder)
      player = played_game(2, :compiled) do
        pack = TwoReadingsUnpacking.declare(self, from) do |slots|
          slots.fill_from_copy(:second) { |_copy, given| given[:out][1] = 2 }
        end
        out = table :out, pack[:out]
        first = second = 0
        game_loop do
          first = out[0]
          second = out[1]
        end
      end

      assert_equal [1, 2], [player[:first], player[:second]]
    end
  end
end
