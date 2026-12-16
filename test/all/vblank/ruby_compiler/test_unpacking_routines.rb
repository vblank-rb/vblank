# frozen_string_literal: true

require "test_helper"
require "tmpdir"
require "ruby_answers"
require "made_up_original"
require "handed_unpacking"
require "unpacking_builders"

# A packed format of the port's own, written in this file, which the compiler reads: a flag, a count, and that many
# bytes, each doubled where the flag is 1 and written as it is where it is not.
module DoubledWhereFlagged
  extend VBlank::Original::Packing::Format
  unpacks :doubled_where_flagged

  def self.routine(block)
    at = block.from
    count = block.byte(at + 1)
    block.expect_size(count)
    if block.byte(at) == 1
      block.repeat(count, stop_when: block.finished) { |i| block.write(block.byte(at + 2 + i) * 2) }
    else
      block.repeat(count, stop_when: block.finished) { |i| block.write(block.byte(at + 2 + i)) }
    end
  end
end

# A packed format of the port's own whose routine keeps a test of `ended` in a local, hands it to a
# loop as its stop test, and sets `ended` in the loop's body after three bytes.
module StoppedByKeptTest
  extend VBlank::Original::Packing::Format
  unpacks :stopped_by_kept_test

  def self.routine(block)
    at = block.variable(:at)
    written = block.variable(:written)
    ended = block.variable(:ended)
    at.write_value(block.from)
    written.write_value(0)
    ended.write_value(0)
    block.expect_size(3)
    stop = ended == 1
    block.repeat(8, stop_when: stop) do
      block.write(block.byte(at))
      at.write_increase(1)
      written.write_increase(1)
      ended.write_value(1) if written >= 3
    end
  end
end

# The same with the test worked out as `ended % 2 == 1`.
module StoppedByKeptModulo
  extend VBlank::Original::Packing::Format
  unpacks :stopped_by_kept_modulo

  def self.routine(block)
    at = block.variable(:at)
    written = block.variable(:written)
    ended = block.variable(:ended)
    at.write_value(block.from)
    written.write_value(0)
    ended.write_value(0)
    block.expect_size(3)
    stop = ended % 2 == 1
    block.repeat(8, stop_when: stop) do
      block.write(block.byte(at))
      at.write_increase(1)
      written.write_increase(1)
      ended.write_value(1) if written >= 3
    end
  end
end

# The same with the test worked out as `ended / 1 == 1`.
module StoppedByKeptDivision
  extend VBlank::Original::Packing::Format
  unpacks :stopped_by_kept_division

  def self.routine(block)
    at = block.variable(:at)
    written = block.variable(:written)
    ended = block.variable(:ended)
    at.write_value(block.from)
    written.write_value(0)
    ended.write_value(0)
    block.expect_size(3)
    stop = ended / 1 == 1
    block.repeat(8, stop_when: stop) do
      block.write(block.byte(at))
      at.write_increase(1)
      written.write_increase(1)
      ended.write_value(1) if written >= 3
    end
  end
end

# The same with the test worked out as `(-ended) == -1`.
module StoppedByKeptNegation
  extend VBlank::Original::Packing::Format
  unpacks :stopped_by_kept_negation

  def self.routine(block)
    at = block.variable(:at)
    written = block.variable(:written)
    ended = block.variable(:ended)
    at.write_value(block.from)
    written.write_value(0)
    ended.write_value(0)
    block.expect_size(3)
    stop = (-ended) == -1
    block.repeat(8, stop_when: stop) do
      block.write(block.byte(at))
      at.write_increase(1)
      written.write_increase(1)
      ended.write_value(1) if written >= 3
    end
  end
end

# The same with a test of the byte the routine is about to read, which the loop moves on.
# A packed format of the port's own whose routine keeps a test of the byte it is about to read in a
# local, hands it to a loop as its stop test, and moves on in the loop's body.
module StoppedByKeptByte
  extend VBlank::Original::Packing::Format
  unpacks :stopped_by_kept_byte

  def self.routine(block)
    at = block.variable(:at)
    at = block.from
    block.expect_size(3)
    stop = block.byte(at) == 4
    block.repeat(8, stop_when: stop) do
      block.write(block.byte(at))
      at += 1
    end
  end
end

# A packed format of the port's own whose routine keeps four variables in an Array, sets each to 0
# and then to a byte of the copy, and writes them all out: a 16-bit mask, then for each bit from the
# top a new four-byte item where it is set or the last item again where it is clear.
module MaskedFourByteItems
  extend VBlank::Original::Packing::Format
  unpacks :masked_four_byte_items

  def self.routine(block)
    at = block.variable(:at)
    mask = block.variable(:mask)
    item = Array.new(4) { |place| block.variable(:"item_#{place}") }

    at = block.from
    block.expect_size(64)
    mask = block.byte(at) | (block.byte(at + 1) << 8)
    at += 2
    4.times { |place| item[place] = 0 }
    block.repeat(16) do
      if (mask & 0x8000) != 0
        4.times { |place| item[place] = block.byte(at + place) }
        at += 4
      end
      4.times { |place| block.write(item[place]) }
      mask = mask << 1
    end
  end
end

# Formats of the port's own whose routines hold their own variable in a Hash or a Struct, store to
# it, and write three bytes: read through the container, read as itself, and again after a write
# into the container. Ruby gives 0, 5, 12: the container holds the 0 the local had when it was made,
# and a write into the container replaces its entry only.
module HashHeldVariable
  extend VBlank::Original::Packing::Format
  unpacks :hash_held_variable

  def self.routine(block)
    v = block.variable(:v)
    v = 0
    box = { v: v }
    v = 5
    block.expect_size(3)
    block.write(box[:v])
    block.write(v)
    box[:v] = 12
    block.write(box[:v])
  end
end

module FetchedHeldVariable
  extend VBlank::Original::Packing::Format
  unpacks :fetched_held_variable

  def self.routine(block)
    v = block.variable(:v)
    v = 0
    box = { v: v }
    v = 5
    block.expect_size(3)
    block.write(box.fetch(:v))
    block.write(v)
    box[:v] = 12
    block.write(box.fetch(:v))
  end
end

module ValuesHeldVariable
  extend VBlank::Original::Packing::Format
  unpacks :values_held_variable

  def self.routine(block)
    v = block.variable(:v)
    v = 0
    box = { v: v }
    v = 5
    block.expect_size(3)
    block.write(box.values.first)
    block.write(v)
    box[:v] = 12
    block.write(box.values.first)
  end
end

module PairHeldVariable
  extend VBlank::Original::Packing::Format
  unpacks :pair_held_variable

  def self.routine(block)
    v = block.variable(:v)
    w = block.variable(:w)
    v = 0
    w = 0
    box = { pair: [v, w] }
    v = 5
    block.expect_size(3)
    block.write(box[:pair][0])
    block.write(v)
    box[:pair][0] = 12
    block.write(box[:pair][0])
  end
end

StructHoldingVariable = Struct.new(:v)

module StructHeldVariable
  extend VBlank::Original::Packing::Format
  unpacks :struct_held_variable

  def self.routine(block)
    v = block.variable(:v)
    v = 0
    box = StructHoldingVariable.new(v)
    v = 5
    block.expect_size(3)
    block.write(box.v)
    block.write(v)
    box.v = 12
    block.write(box.v)
  end
end

# A method a routine calls, which the routine's walk reads from its tree.
module Doubling
  def self.doubled(byte) = byte * 2

  # The same, kept in a local first.
  def self.doubled_kept(byte)
    doubled = byte * 2
    doubled
  end
end

# A port's facts, read from a method of a game module: the same on every build.
module PortFacts
  FOLDER = Dir.mktmpdir("port_facts")
  File.write(File.join(FOLDER, "art.yml"), "# How many pieces each frame links.\nlinked_pieces: [0, 0, 513, 0, 0, 1029]\n# Pieces by name.\nby_name:\n  first: 1\n")
  FACTS = VBlank::Original::Facts.new(FOLDER)

  def self.linked_pieces = FACTS.of(:art, :linked_pieces)
  def self.renumbered = FACTS.of(:art, :by_name).transform_keys { |name| name.to_s }
end

# A data pack's unpacking routine (`slots.fill_from_copy`) in a game on the compiler: walked from its tree as a
# program of its own, so a test on a byte of the copy is a test the routine makes as it runs. The answer key is the
# bytes of the made-up copy, worked out from Ruby's own answer.
class TestUnpackingRoutines < Minitest::Test
  include RubyAnswers
  include MadeUpOriginal

  # The first speed of the made-up copy is 10, so the test is false and the loop counts to 3.
  def test_a_test_on_a_byte_of_the_copy_is_made_as_the_routine_runs
    Dir.mktmpdir do |folder|
      from = original(folder)
      packs, player = packs_and_player do
        pack = data_pack(from: from, version: "1") do |slots|
          slots.numbers :out, count: 4, width: :byte, signed: false
          slots.fill_from_copy do |copy, given|
            n = 0
            n += 5 if copy.byte(SPEEDS_AT) == 99
            n += 1 while n < 3
            given[:out][0] = n
          end
        end
        out = table :out, pack[:out]
        m = 0
        game_loop { m = out[0] }
      end

      assert_equal 3, player[:m]
    end
  end

  # The speeds are 10, 30, 50, 70: two side by side first come to more than 100 at the third, so the loop stops with
  # `at` two on, its test made again before each round from the reads at the place `at` holds then.
  def test_a_stop_when_that_reads_the_copy_twice_is_made_before_each_round
    skip_when_shortcut_is_off(:copies_left_out, "it counts the reads a routine makes")
    Dir.mktmpdir do |folder|
      from = original(folder)
      packs, player = packs_and_player do
        pack = data_pack(from: from, version: "1") do |slots|
          slots.numbers :out, count: 4, width: :byte, signed: false
          slots.fill_from_copy do |copy, given|
            at = SPEEDS_AT
            repeat(8, stop_when: copy.byte(at) + copy.byte(at + 1) > 100) { at += 1 }
            given[:out][0] = at - SPEEDS_AT
          end
        end
        out = table :out, pack[:out]
        m = 0
        game_loop { m = out[0] }
      end

      assert_equal 2, player[:m]
    end
  end

  # A format of the port's own in a file the compiler reads: its routine is walked from its tree, so its `if` on the
  # flag is a test made as it runs. Run as Ruby once, the test would be true and every byte doubled.
  def test_a_formats_routine_the_compiler_reads_makes_its_tests_as_it_runs
    Dir.mktmpdir do |folder|
      from = copy_of(folder, [0xAA, 0, 3, 10, 200, 50].pack("C*"))
      player = played_game(2, :compiled) do
        pack = data_pack(from: from, version: "1", formats: [DoubledWhereFlagged]) do |slots|
          slots.numbers :out, count: 3, width: :byte, signed: false
          slots.fill_from_copy { |copy, given| copy.unpack_doubled_where_flagged at: 1, into: given[:out] }
        end
        out = table :out, pack[:out]
        first = 0
        second = 0
        third = 0
        game_loop do
          first = out[0]
          second = out[1]
          third = out[2]
        end
      end

      assert_equal [10, 200, 50], [player[:first], player[:second], player[:third]]
    end
  end

  # The routine's Array holds variables, objects to Ruby: `item[place] = ` changes the variable
  # it names, and the write after it reads that variable. The build used to keep a copy of each
  # variable when the Array was asked a question, and store into the copy, which stopped the build
  # as a copy written more than once.
  def test_variables_held_in_an_array_are_stored_to_and_written_out_as_they_are
    Dir.mktmpdir do |folder|
      bytes = [0x01, 0x80, 1, 2, 3, 4, 5, 6, 7, 8].pack("C*")
      from = copy_of(folder, bytes)
      _packs, player = packs_and_player do
        pack = data_pack(from: from, version: "1", formats: [MaskedFourByteItems]) do |slots|
          slots.numbers :out, count: 64, width: :byte, signed: false
          slots.fill_from_copy { |copy, given| copy.unpack_masked_four_byte_items at: 0, into: given[:out] }
        end
        out = table :out, pack[:out]
        first = 0
        fifteenth = 0
        last = 0
        game_loop do
          first = out[0]
          fifteenth = out[58]
          last = out[63]
        end
      end

      assert_equal 1, player[:first]
      assert_equal 3, player[:fifteenth], "the first item again, clear bits repeat it"
      assert_equal 8, player[:last], "the second item, where the last bit is set"
    end
  end

  # A Hash holds the routine's variable as Ruby does: a write into the Hash replaces its entry only.
  def test_a_variable_held_in_a_hash_reads_as_ruby_does
    Dir.mktmpdir do |folder|
      from = copy_of(folder, [0].pack("C*"))
      _packs, player = packs_and_player do
        pack = data_pack(from: from, version: "1", formats: [HashHeldVariable]) do |slots|
          slots.numbers :out, count: 3, width: :byte, signed: false
          slots.fill_from_copy { |copy, given| copy.unpack_hash_held_variable at: 0, into: given[:out] }
        end
        out = table :out, pack[:out]
        first = 0
        second = 0
        third = 0
        game_loop do
          first = out[0]
          second = out[1]
          third = out[2]
        end
      end

      assert_equal [0, 5, 12], [player[:first], player[:second], player[:third]]
    end
  end

  # `fetch` gives back what the Hash holds, so it sees the write into the Hash.
  def test_a_variable_fetched_from_a_hash_reads_as_ruby_does
    Dir.mktmpdir do |folder|
      from = copy_of(folder, [0].pack("C*"))
      _packs, player = packs_and_player do
        pack = data_pack(from: from, version: "1", formats: [FetchedHeldVariable]) do |slots|
          slots.numbers :out, count: 3, width: :byte, signed: false
          slots.fill_from_copy { |copy, given| copy.unpack_fetched_held_variable at: 0, into: given[:out] }
        end
        out = table :out, pack[:out]
        first = 0
        second = 0
        third = 0
        game_loop do
          first = out[0]
          second = out[1]
          third = out[2]
        end
      end

      assert_equal [0, 5, 12], [player[:first], player[:second], player[:third]]
    end
  end

  # `values` hands back a copy of each number the Hash holds, so a later change leaves it as it was.
  def test_a_variable_read_through_values_of_a_hash_reads_as_ruby_does
    Dir.mktmpdir do |folder|
      from = copy_of(folder, [0].pack("C*"))
      _packs, player = packs_and_player do
        pack = data_pack(from: from, version: "1", formats: [ValuesHeldVariable]) do |slots|
          slots.numbers :out, count: 3, width: :byte, signed: false
          slots.fill_from_copy { |copy, given| copy.unpack_values_held_variable at: 0, into: given[:out] }
        end
        out = table :out, pack[:out]
        first = 0
        second = 0
        third = 0
        game_loop do
          first = out[0]
          second = out[1]
          third = out[2]
        end
      end

      assert_equal [0, 5, 12], [player[:first], player[:second], player[:third]]
    end
  end

  # An Array inside a Hash holds the variables themselves.
  def test_a_variable_held_in_an_array_inside_a_hash_reads_as_ruby_does
    Dir.mktmpdir do |folder|
      from = copy_of(folder, [0].pack("C*"))
      _packs, player = packs_and_player do
        pack = data_pack(from: from, version: "1", formats: [PairHeldVariable]) do |slots|
          slots.numbers :out, count: 3, width: :byte, signed: false
          slots.fill_from_copy { |copy, given| copy.unpack_pair_held_variable at: 0, into: given[:out] }
        end
        out = table :out, pack[:out]
        first = 0
        second = 0
        third = 0
        game_loop do
          first = out[0]
          second = out[1]
          third = out[2]
        end
      end

      assert_equal [0, 5, 12], [player[:first], player[:second], player[:third]]
    end
  end

  # A Struct field holds the variable itself.
  def test_a_variable_held_in_a_struct_reads_as_ruby_does
    Dir.mktmpdir do |folder|
      from = copy_of(folder, [0].pack("C*"))
      _packs, player = packs_and_player do
        pack = data_pack(from: from, version: "1", formats: [StructHeldVariable]) do |slots|
          slots.numbers :out, count: 3, width: :byte, signed: false
          slots.fill_from_copy { |copy, given| copy.unpack_struct_held_variable at: 0, into: given[:out] }
        end
        out = table :out, pack[:out]
        first = 0
        second = 0
        third = 0
        game_loop do
          first = out[0]
          second = out[1]
          third = out[2]
        end
      end

      assert_equal [0, 5, 12], [player[:first], player[:second], player[:third]]
    end
  end

  # The routine keeps a test of `ended` in a local before the loop, and the loop's body sets
  # `ended` after three bytes. The test is asked of `ended` each round, as the DSL's lazy test
  # is, so the loop stops with three bytes written. A copy of `ended` made where the test was
  # kept would never see it change, and the loop would go on to read past the copy's end.
  def test_a_test_kept_in_a_local_is_asked_of_the_variable_each_round
    Dir.mktmpdir do |folder|
      from = copy_of(folder, [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11].pack("C*"))
      packs, player = packs_and_player do
        pack = data_pack(from: from, version: "1", formats: [StoppedByKeptTest]) do |slots|
          slots.numbers :out, count: 3, width: :byte, signed: false
          slots.fill_from_copy { |copy, given| copy.unpack_stopped_by_kept_test at: 0, into: given[:out] }
        end
        out = table :out, pack[:out]
        last = 0
        game_loop { last = out[2] }
      end

      assert_equal 3, player[:last]
    end
  end

  # The same kept test, worked out from a remainder of a variable: it is asked each round too.
  def test_a_remainder_test_kept_in_a_local_is_asked_each_round
    Dir.mktmpdir do |folder|
      from = copy_of(folder, [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11].pack("C*"))
      _packs, player = packs_and_player do
        pack = data_pack(from: from, version: "1", formats: [StoppedByKeptModulo]) do |slots|
          slots.numbers :out, count: 3, width: :byte, signed: false
          slots.fill_from_copy { |copy, given| copy.unpack_stopped_by_kept_modulo at: 0, into: given[:out] }
        end
        out = table :out, pack[:out]
        last = 0
        game_loop { last = out[2] }
      end

      assert_equal 3, player[:last]
    end
  end

  # The same kept test, worked out from a quotient of a variable: it is asked each round too.
  def test_a_quotient_test_kept_in_a_local_is_asked_each_round
    Dir.mktmpdir do |folder|
      from = copy_of(folder, [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11].pack("C*"))
      _packs, player = packs_and_player do
        pack = data_pack(from: from, version: "1", formats: [StoppedByKeptDivision]) do |slots|
          slots.numbers :out, count: 3, width: :byte, signed: false
          slots.fill_from_copy { |copy, given| copy.unpack_stopped_by_kept_division at: 0, into: given[:out] }
        end
        out = table :out, pack[:out]
        last = 0
        game_loop { last = out[2] }
      end

      assert_equal 3, player[:last]
    end
  end

  # The same kept test, worked out from a variable negated: it is asked each round too.
  def test_a_negation_test_kept_in_a_local_is_asked_each_round
    Dir.mktmpdir do |folder|
      from = copy_of(folder, [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11].pack("C*"))
      _packs, player = packs_and_player do
        pack = data_pack(from: from, version: "1", formats: [StoppedByKeptNegation]) do |slots|
          slots.numbers :out, count: 3, width: :byte, signed: false
          slots.fill_from_copy { |copy, given| copy.unpack_stopped_by_kept_negation at: 0, into: given[:out] }
        end
        out = table :out, pack[:out]
        last = 0
        game_loop { last = out[2] }
      end

      assert_equal 3, player[:last]
    end
  end

  # A test kept in a local, worked out from a byte of the copy at a place the loop moves.
  # It is asked each round too.
  def test_a_copy_byte_test_kept_in_a_local_is_asked_each_round
    Dir.mktmpdir do |folder|
      from = copy_of(folder, [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11].pack("C*"))
      _packs, player = packs_and_player do
        pack = data_pack(from: from, version: "1", formats: [StoppedByKeptByte]) do |slots|
          slots.numbers :out, count: 3, width: :byte, signed: false
          slots.fill_from_copy { |copy, given| copy.unpack_stopped_by_kept_byte at: 0, into: given[:out] }
        end
        out = table :out, pack[:out]
        last = 0
        game_loop { last = out[2] }
      end

      assert_equal 3, player[:last]
    end
  end

  # A block of the game's handed to a routine read from another file runs as the routine does, as
  # one written in the routine: the copy's first speed is 10, so the test is false and the loop
  # counts to 3, not to 5.
  def test_a_block_of_the_games_handed_to_a_routine_read_from_its_file_is_made_as_the_routine_runs
    Dir.mktmpdir do |folder|
      from = original(folder)
      packs, player = packs_and_player do
        pack = HandedUnpacking.declare(self, from) do |copy, given|
          n = 0
          n += 5 if copy.byte(SPEEDS_AT) == 99
          n += 1 while n < 3
          given[:out][0] = n
        end
        out = table :out, pack[:out]
        m = 0
        game_loop { m = out[0] }
      end

      assert_equal 3, player[:m]
    end
  end

  # A loop the walk goes round as Ruby while its count is known, until the count comes from the copy: what it built
  # for the rounds before is taken back, and the loop is the routine's. Each round copies one byte, so the slot holds
  # the bytes after the first, in order, with no copy left from the rounds taken back.
  def test_a_loop_of_copies_taken_back_part_way_copies_each_byte_once
    Dir.mktmpdir do |folder|
      from = copy_of(folder, [0, 10, 20, 30, 40].pack("C*"))
      packs, player = packs_and_player do
        pack = data_pack(from: from, version: "1") do |slots|
          slots.numbers :out, count: 4, width: :byte, signed: false
          slots.fill_from_copy do |copy, given|
            k = 0
            while k < 4
              copy.copy_bytes at: k + 1, count: 1, into: given[:out], start: k
              k += 1
              k += copy.byte(0) if k == 2
            end
          end
        end
        out = table :out, pack[:out]
        first = 0
        last = 0
        game_loop do
          first = out[0]
          last = out[3]
        end
      end

      assert_equal [10, 40], [player[:first], player[:last]]
    end
  end

  # A local of setup that one part writes and the next changes is the part's alone when each part is made on its own,
  # for the pack cache: the second part would start from setup's 0, not the first part's 10, and both made alone and
  # after the first it is the same program. It is refused.
  def test_a_local_of_setup_two_parts_use_is_refused
    Dir.mktmpdir do |folder|
      from = original(folder)
      refused("a local two parts use", /Part :second .* uses the game variable .* part :first made it/m, on: :compiled) do
        speed = 0
        data_pack(from: from, version: "1", cache: File.join(folder, "cache")) do |slots|
          slots.numbers :out, count: 2, width: :byte, signed: false
          slots.fill_from_copy(:first) { |copy, _given| speed = copy.byte(SPEEDS_AT) }
          slots.fill_from_copy(:second) do |_copy, given|
            speed += 1
            given[:out][1] = speed
          end
        end
        game_loop { wait_vblank }
      end
    end
  end

  # A slot kept in a local inside a loop's block, and what an assignment to an item gives: the number assigned, as
  # Ruby's `[]=` gives, not what the slot's method answers.
  def test_a_slot_kept_in_a_local_in_a_loop_writes_each_round
    Dir.mktmpdir do |folder|
      from = original(folder)
      packs, player = packs_and_player do
        pack = data_pack(from: from, version: "1") do |slots|
          slots.numbers :out, count: 3, width: :byte, signed: false
          slots.fill_from_copy do |copy, given|
            repeat(2) do |i|
              slot = given[:out]
              slot[i] = copy.byte(SPEEDS_AT + i)
            end
            given[:out][2] = (given[:out][1] = 5) + 1
          end
        end
        out = table :out, pack[:out]
        first = 0
        second = 0
        third = 0
        game_loop do
          first = out[0]
          second = out[1]
          third = out[2]
        end
      end

      assert_equal [10, 5, 6], [player[:first], player[:second], player[:third]]
    end
  end

  # Two parts that each call one method of the game's with a local of its own: each part made alone, for the cache, is
  # the program it is in the whole routine.
  def test_two_parts_calling_one_method_are_each_made_alone_as_in_the_whole
    Dir.mktmpdir do |folder|
      from = original(folder)
      packs, player = packs_and_player do
        pack = data_pack(from: from, version: "1", cache: File.join(folder, "cache")) do |slots|
          slots.numbers :out, count: 2, width: :byte, signed: false
          slots.fill_from_copy(:first) { |copy, given| given[:out][0] = Doubling.doubled_kept(copy.byte(SPEEDS_AT)) }
          slots.fill_from_copy(:second) { |copy, given| given[:out][1] = Doubling.doubled_kept(copy.byte(SPEEDS_AT + 1)) }
        end
        out = table :out, pack[:out]
        m = 0
        game_loop { m = out[1] }
      end

      assert_equal 60, player[:m]
    end
  end

  # An Array the routine makes of numbers it reads: the build learns how the Array is kept and is made again from the
  # start, as a game's is, and writes the same bytes.
  def test_an_array_the_routine_makes_is_built_again_until_settled
    Dir.mktmpdir do |folder|
      from = original(folder)
      packs, player = packs_and_player do
        pack = data_pack(from: from, version: "1") do |slots|
          slots.numbers :out, count: 2, width: :byte, signed: false
          slots.fill_from_copy do |copy, given|
            read = [copy.byte(SPEEDS_AT), copy.byte(SPEEDS_AT + 1)]
            read.each_with_index { |byte, at| given[:out][at] = byte }
          end
        end
        out = table :out, pack[:out]
        first = 0
        second = 0
        game_loop do
          first = out[0]
          second = out[1]
        end
      end

      assert_equal [10, 30], [player[:first], player[:second]]
    end
  end

  # A part in pieces that changes a local of setup: the whole routine adds each piece's speed to the last, and each
  # piece made on its own starts from setup's 0. It is refused.
  def test_a_local_of_setup_a_part_in_pieces_changes_is_refused
    skip_when_shortcut_is_off(:copies_left_out, "it holds the words of a refusal that rests on no copy")
    Dir.mktmpdir do |folder|
      from = original(folder)
      refused("a local a part in pieces changes", /Part :sums .* in pieces, and it changes `total`/m, on: :compiled) do
        total = 0
        data_pack(from: from, version: "1") do |slots|
          slots.numbers :out, count: 2, width: :byte, signed: false, pieces: 2
          slots.fill_from_copy(:sums, pieces: 2) do |copy, given, _release, number|
            total += copy.byte(SPEEDS_AT)
            given[:out].piece(number)[0] = total
          end
        end
        game_loop { wait_vblank }
      end
    end
  end

  # An unpacking built after its game's build, as a shell's is (the pack left out), asks the file system when each
  # file of the game's changed once in the build, however many trees it reads from it: four lines that each walk
  # the same method ask once.
  def test_an_unpacking_built_on_its_own_asks_when_a_file_changed_once
    Dir.mktmpdir do |folder|
      from = original(folder)
      builder = compiled_unpacking_builder
      builder.data_pack(from: from, version: "1") do |slots|
        slots.numbers :out, count: 4, width: :byte, signed: false
        slots.fill_from_copy do |copy, given|
          given[:out][0] = Doubling.doubled(copy.byte(SPEEDS_AT))
          given[:out][1] = Doubling.doubled(copy.byte(SPEEDS_AT + 1))
          given[:out][2] = Doubling.doubled(copy.byte(SPEEDS_AT + 2))
          given[:out][3] = Doubling.doubled(copy.byte(SPEEDS_AT + 3))
        end
      end
      release = VBlank::Original::Release.from("Test", { "sha1" => SHA1, "size" => COPY_SIZE })
      asked = []
      read = []
      watch = TracePoint.new(:c_call, :call) do |point|
        asked << point.method_id if point.event == :c_call && point.method_id == :mtime && point.self.equal?(File)
        read << point.binding.local_variable_get(:file) if point.event == :call && point.method_id == :openings_by_line
      end
      # This thread's calls alone: without Ractors the other tests run in threads beside it, and ask too.
      watch.enable(target_thread: Thread.current) { builder.declared_data_pack.unpacking(release: release) }

      assert_operator read.size, :>, read.uniq.size, "the walk reads one file's trees several times"
      assert_operator asked.size, :<=, read.uniq.size, "once for each file the walk reads"
    end
  end

  # `each_index` of a constant Array walks the places 0 to size - 1, as `length.times` does.
  def test_each_index_walks_the_places_of_an_array
    Dir.mktmpdir do |folder|
      from = original(folder)
      packs, player = packs_and_player do
        pack = data_pack(from: from, version: "1") do |slots|
          slots.numbers :out, count: 6, width: :byte, signed: false
          slots.fill_from_copy do |_copy, given|
            [7, 9, 11].each_index { |at| given[:out][at] = at + 4 }
          end
        end
        out = table :out, pack[:out]
        total = 0
        game_loop { total = out[0] + out[1] + out[2] }
      end

      assert_equal 15, player[:total]
    end
  end

  # A method of a game's module that reads the port's Facts, called by the routine, runs as Ruby while building: what it
  # answers is the same on every build.
  def test_a_module_method_that_reads_the_ports_facts_is_run_while_building
    Dir.mktmpdir do |folder|
      from = original(folder)
      _packs, player = packs_and_player do
        pack = data_pack(from: from, version: "1") do |slots|
          slots.numbers :out, count: 8, width: :byte, signed: false
          slots.fill_from_copy do |_copy, given|
            PortFacts.linked_pieces.each_with_index do |linked, frame|
              given[:out][frame] = linked >> 8
              given[:out][frame + 1] = linked & 0xFF
            end
          end
        end
        out = table :out, pack[:out]
        total = 0
        game_loop { total = out[2] * 1000 + out[3] * 100 + out[5] * 10 + out[6] }
      end

      # Each frame writes a byte pair, so frame 3's pair (0, 0) covers the second byte of frame 2's and frame 4's covers frame 5's first.
      assert_equal((2 * 1000) + (0 * 100) + (4 * 10) + 5, player[:total])
    end
  end

  # A block that builds a new Hash from the facts is not built: the refusal says to keep the Hash in a constant.
  def test_a_block_that_builds_a_hash_from_the_facts_is_refused_with_what_to_write
    Dir.mktmpdir do |folder|
      from = original(folder)
      refused("transform_keys of the facts", /`transform_keys` of a Hash.*constant above the game verbs/m, on: :compiled) do
        pack = data_pack(from: from, version: "1") do |slots|
          slots.numbers :out, count: 8, width: :byte, signed: false
          slots.fill_from_copy { |_copy, given| PortFacts.renumbered.each { |_name, linked| given[:out][0] = linked } }
        end
        out = table :out, pack[:out]
        game_loop { out[0] }
      end
    end
  end

# A routine walked from its tree knows the line it is walking, so a handle made on that line asks no Ruby stack for
# the author's line: the stack of a walk holds no frame of the author's file, and reading all of it finds nothing.
# The stack is read for what is declared before the walk, the same however long the routine is.
  def test_a_walked_routine_reads_the_ruby_stack_no_more_for_more_lines
    Dir.mktmpdir do |folder|
      from = original(folder)
      short = reads_of_the_stack_for_author_lines { built_pack_of(short_routine_game(from)) }
      long = reads_of_the_stack_for_author_lines { built_pack_of(long_routine_game(from)) }

      assert_equal short, long
    end
  end

private

  def built_pack_of(game) = VBlank::Cartridge::EvaluatedGame.new(game_block_for(:compiled, game)).made_data_pack_file

# How many times the author-line lookup reads the Ruby stack while the block runs.
  def reads_of_the_stack_for_author_lines
    reads = 0
    trace = TracePoint.new(:c_call) { |point| reads += 1 if point.method_id == :caller_locations && point.self.equal?(VBlank::Messages::AuthorSource) }
    trace.enable { yield }
    reads
  end

# A game whose routine is one line.
  def short_routine_game(from)
    proc do
      pack = data_pack(from: from, version: "1") do |slots|
        slots.numbers :out, count: 4, width: :byte, signed: false
        slots.fill_from_copy { |copy, given| given[:out][0] = copy.byte(SPEEDS_AT) }
      end
      out = table :out, pack[:out]
      m = 0
      game_loop { m = out[0] }
    end
  end

# A game whose routine is a loop of arithmetic, each line of it walked from its tree.
  def long_routine_game(from)
    proc do
      pack = data_pack(from: from, version: "1") do |slots|
        slots.numbers :out, count: 4, width: :byte, signed: false
        slots.fill_from_copy do |copy, given|
          total = 0
          repeat(8) do |i|
            total += (copy.byte(SPEEDS_AT + i) * 2) + 1
            total ^= i << 1
            total += copy.byte(SPEEDS_AT + 1) - (total >> 1)
            total &= 0xFFFF
          end
          given[:out][0] = total & 0xFF
        end
      end
      out = table :out, pack[:out]
      m = 0
      game_loop { m = out[0] }
    end
  end

  # A compiled builder whose pack is left out, so its unpacking is built when it is asked for, not in a game's build.
  def compiled_unpacking_builder
    holder = Object.new.extend(UnpackingBuilders)
    holder.instance_eval { unpacking_builder(options: VBlank::Cartridge::Options.new(for_computer: true, pack_at_start: true)) }
  end

  # The pack file the compiler makes of +game+, by front end, and the compiled game played for
  # two passes.
  def packs_and_player(&game)
    packs = %i[compiled].to_h do |front_end|
      [front_end, VBlank::Cartridge::EvaluatedGame.new(game_block_for(front_end, game)).made_data_pack_file]
    end
    [packs, played_game(2, :compiled, &game)]
  end
end
