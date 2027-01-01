# frozen_string_literal: true

require "test_helper"
require "securerandom"
require "tmpdir"
require "made_up_original"
require "vblank/live"
require "ractor_workers"

# The routines of TestPlainUnpacking: one that calls every verb the plain way stands in for, a part
# object as a port writes one, and routines whose numbers reach past 32 bits.
module PlainUnpackingRoutines
  # Four bytes of the made-up copy with the top bit set in the last, so a word of them is negative.
  NEGATIVE_AT = MadeUpOriginal::PALETTE_AT + 40

  BIG = 1 << 40

  # What a routine can reach that it did not make, for the routines that change it.
  Spot = Struct.new(:tag)
  module Tally
    class << self
      attr_accessor :count
    end
    self.count = 0
  end

  module Memo
    def self.table = @table ||= [1, 2, 3]
  end

  SIZES = Array.new(2, 0)

  class Sizes
    def from_yaml = YAML.load("- 4\n- 5").size
  end

  class Port
    attr_accessor :size

    def setter = ->(value) { @size = value }
  end

  # Constants of a game's own, public and private, declared by a file of a test's folder.
  HELD_CONSTANTS = <<~RUBY
    module PlainUnpackingHeld
      SIZES = [0, 0]
      BAG = { kept: [0] }.freeze
      CACHE = {}
      MARKS = [0]
      class Box
        class << self
          attr_accessor :count
        end
      end
      private_constant :CACHE, :MARKS, :Box
      def self.remember(value) = CACHE[:last] = value
      def self.mark(value) = MARKS[0] = value
      def self.tally(value) = Box.count = value
      def self.mark_top(value) = PLAIN_UNPACKING_TOP[0] = value
    end
    PLAIN_UNPACKING_TOP = [0]
    Object.send(:private_constant, :PLAIN_UNPACKING_TOP)
    class PlainUnpackingAbove; end
    class PlainUnpackingBelow < PlainUnpackingAbove; end
    PlainUnpackingBelow.class_variable_set(:@@over, 1)
    PlainUnpackingAbove.class_variable_set(:@@over, 2)
  RUBY

  # A game whose own setup sets `@size`, which its routine sets too.
  GAME_WITH_A_FIELD = <<~RUBY
    proc do |from|
      screen :bitmap
      clear_screen :black
      @size = 3
      data_pack(from: from, version: "1", cache: false) do |slots|
        slots.numbers :out, count: 1, width: :word, signed: true
        slots.fill_from_copy do |copy, pack|
          @size = copy.byte(1)
          pack[:out][0] = @size
        end
      end
    end
  RUBY

  # A generator of the machine's own, a lambda's way to a clock, and a file a constant holds.
  FILE_AT = __FILE__
  FIRST_BYTES = File.binread(__FILE__, 4).bytes.freeze

  # Methods one inside another, so a stop raised in the inner one unwinds through both.
  def self.inner_sum = 1 + 1
  def self.outer_sum = inner_sum

  # A method of the game's that asks whether the build is a shell's.
  def self.shell? = VBlank::Original.copies_hidden?

  # A generator of random numbers the game keeps, and a byte from it.
  GENERATOR = Random.new(5)
  def self.random_byte = GENERATOR.bytes(1).getbyte(0)

  # A number past 32 bits used where no operation's result shows it.
  PAST_32_BITS_ROUTINES = Ractor.make_shareable({
    remainder: ->(slots) { PlainUnpackingRoutines.one_word(slots) { |copy| copy.byte(1) % PlainUnpackingRoutines::BIG } },
    quotient: ->(slots) { PlainUnpackingRoutines.one_word(slots) { |copy| copy.byte(1) / PlainUnpackingRoutines::BIG } },
    mask: ->(slots) { PlainUnpackingRoutines.one_word(slots) { |copy| copy.byte(1) & (PlainUnpackingRoutines::BIG + 3) } },
    smaller: ->(slots) { PlainUnpackingRoutines.one_word(slots) { |copy| [copy.byte(1), PlainUnpackingRoutines::BIG].min } },
    shifted: ->(slots) { PlainUnpackingRoutines.one_word(slots) { |_copy| PlainUnpackingRoutines::BIG >> 20 } },
    written: ->(slots) { PlainUnpackingRoutines.one_word(slots) { |_copy| PlainUnpackingRoutines::BIG } },
    compared: ->(slots) { PlainUnpackingRoutines.one_word(slots) { |copy| copy.byte(1) < PlainUnpackingRoutines::BIG ? 1 : 2 } }
  })

  def self.one_word(slots, &value)
    slots.numbers :out, count: 1, width: :word, signed: true
    slots.fill_from_copy { |copy, pack| pack[:out][0] = value.call(copy) }
  end

  # A part written as a class of the game's, as a port writes one: its own tables, lists and
  # loops through the builder it is handed.
  Part = Struct.new(:builder, :copy, :pack) do
    def fill
      seen = builder.list(:seen, capacity: 4, width: :byte, full_of: 0)
      squares = builder.table(:squares, [0, 1, 4, 9, 16, 25, 36, 49], width: :byte)
      builder.repeat(4) { |i| seen[i] = squares[i + 2] + copy.byte(i) }
      builder.repeat(seen.length) { |i| pack[:from_part][i] = seen[i] }
    end
  end

  private def declare_every_stand_in_verb(slots)
    console = game_console
    slots.colors :copied, at: MadeUpOriginal::PALETTE_AT, count: 16
    slots.numbers :bytes, count: 8, width: :byte, signed: false
    slots.numbers :halves, count: 4, width: :half, signed: true
    slots.numbers :words, count: 4, width: :word, signed: true
    slots.colors :shades, count: 4
    slots.map_cells :cells, count: 3
    slots.numbers :done, count: 1, width: :word, signed: false
    slots.numbers :from_part, count: 4, width: :byte, signed: false
    slots.fill_from_copy(:numbers) do |copy, pack, release|
      at = release == "Test" ? PlainUnpackingRoutines::NEGATIVE_AT : 0
      pack[:halves][0] = copy.half(at + 2)
      pack[:halves][1] = copy.half(at, big_endian: true)
      pack[:words][0] = copy.word(at)
      pack[:words][1] = copy.word(at, big_endian: true)
      pack[:words][2] = pack[:words][0] + pack[:halves][0]
      pack[:words][3] = -pack[:words][1] / 7
      pack[:done][0] = copy.bytes_done
      pack[:shades].write_color(0, red: 1, green: 2, blue: 3, bits: 5)
      pack[:shades].write_color(1, red: copy.byte(at) & 31, green: 31, blue: 0, bits: 5)
      pack[:cells].write_cell(0, tile: 300, bank: 2, mirrored: true)
      pack[:cells].write_cell(1, tile: copy.byte(at), upside_down: copy.byte(at) & 1)
      pack[:cells].write_cell(2, tile: 5, mirrored: copy.byte(at), in_front: 2)
    end
    slots.fill_from_copy(:bytes) do |copy, pack|
      list = list(:kept, capacity: 6, full_of: 7)
      narrow = list(:narrow, capacity: 3, width: :byte)
      narrow.push(200)
      narrow.push(copy.byte(3))
      list[1] = narrow[0] + narrow.length
      list.fill(9, from: 2, count: 2)
      copy.copy_bytes at: MadeUpOriginal::SPEEDS_AT, count: 4, into: pack[:bytes]
      copy.count_written 12
      pack[:bytes][4] = list[1]
      pack[:bytes][5] = list[2] + list[5]
      pack[:bytes][6] = built_for?(console) ? 1 : 2
      pack[:bytes][7] = 3
      ramp = table(:ramp, [-3, -2, -1, 0, 1, 2])
      repeat(3) { |i| list[i] = ramp[i * 4] }
      pack[:done][0] = pack[:done][0] + list[0] - list[2] + pack[:bytes][5]
      PlainUnpackingRoutines::Part.new(self, copy, pack).fill
    end
  end
end

# A build with its data in it runs a data pack's unpacking routine as the plain Ruby it is
# (Original::PlainUnpacking), in a forked child, and compiles it only where the plain way
# cannot make the same pack. The answer key is the compiled way: the same game built with the
# plain way off.
class TestPlainUnpacking < Minitest::Test
  include MadeUpOriginal
  include PlainUnpackingRoutines
  include RactorWorkers

  # The plain way forks, which only the main Ractor can.
  runs_on_the_main_ractor!

  # Each trace switched on with no one method to watch, while #traces_without_a_target runs a block.
  module TraceRecorder
    def enable(**options, &block)
      Thread.current[:traces_without_a_target]&.push(caller_locations(1, 1).first.to_s) unless options[:target]
      super
    end
  end

  def setup
    super
    skip_for_machine "this test needs fork, which Windows has not" unless Process.respond_to?(:fork)
  end

  def test_a_routine_runs_as_plain_ruby_and_makes_the_compiled_packs_bytes
    in_folder do |folder|
      assert_plain_way(folder) { |slots| declare_every_stand_in_verb(slots) }
    end
  end

  # `division: :toward_zero` compiles `/` and `%` to round as C does, which answers as Ruby does
  # until a number below nought is divided.
  def test_a_game_that_divides_toward_zero_runs_as_plain_ruby_while_nothing_is_below_nought
    in_folder do |folder|
      assert_plain_way(folder, division: :toward_zero) do |slots|
        slots.numbers :out, count: 3, width: :word, signed: true
        slots.fill_from_copy do |copy, pack|
          pack[:out][0] = (copy.byte(1) + 100) / 7
          pack[:out][1] = (copy.byte(1) + 100) % 7
          pack[:out][2] = -14 % 7
        end
      end
    end
  end

  def test_a_game_that_divides_toward_zero_compiles_a_division_of_a_number_below_nought
    in_folder do |folder|
      assert_compiled_way(folder, "`/`", division: :toward_zero) do |slots|
        slots.numbers :out, count: 1, width: :word, signed: true
        slots.fill_from_copy { |copy, pack| pack[:out][0] = (-copy.byte(1) - 2) / 7 }
      end
      assert_compiled_way(folder, "`%`", division: :toward_zero) do |slots|
        slots.numbers :out, count: 1, width: :word, signed: true
        slots.fill_from_copy { |copy, pack| pack[:out][0] = (-copy.byte(1) - 2) % 7 }
      end
      assert_compiled_way(folder, "`divmod`", division: :toward_zero) do |slots|
        slots.numbers :out, count: 1, width: :word, signed: true
        slots.fill_from_copy do |copy, pack|
          quotient, = (-copy.byte(1) - 2).divmod(7)
          pack[:out][0] = quotient
        end
      end
    end
  end

  def test_a_number_past_32_bits_compiles_the_routine
    in_folder do |folder|
      assert_compiled_way(folder, "past 32 bits") do |slots|
        slots.numbers :out, count: 1, width: :word, signed: true
        slots.fill_from_copy { |copy, pack| pack[:out][0] = (copy.word(PlainUnpackingRoutines::NEGATIVE_AT) * 65_536) >> 8 }
      end
    end
  end

  def test_a_shift_with_a_count_below_nought_compiles_the_routine
    in_folder do |folder|
      %i[<< >>].each do |shift|
        assert_compiled_way(folder, "shift count below 0") do |slots|
          slots.numbers :out, count: 1, width: :word, signed: true
          if shift == :<<
            slots.fill_from_copy { |copy, pack| pack[:out][0] = copy.byte(1) << ((copy.byte(0) & 3) - 4) }
          else
            slots.fill_from_copy { |copy, pack| pack[:out][0] = copy.byte(1) >> ((copy.byte(0) & 3) - 4) }
          end
        end
      end
    end
  end

  def test_a_number_with_a_fraction_compiles_the_routine
    in_folder do |folder|
      assert_compiled_way(folder, "not a whole number") do |slots|
        slots.numbers :out, count: 1, width: :word, signed: true
        slots.fill_from_copy { |copy, pack| pack[:out][0] = (copy.byte(1) * 1.5).to_i }
      end
    end
  end

  def test_a_verb_only_the_compiled_way_offers_compiles_the_routine
    in_folder do |folder|
      assert_compiled_way(folder, "`var`") do |slots|
        slots.numbers :out, count: 1, width: :byte, signed: false
        slots.fill_from_copy do |copy, pack|
          total = var(:total, 0)
          total += copy.byte(1)
          pack[:out][0] = total
        end
      end
    end
  end

  def test_a_loop_with_stop_when_compiles_the_routine
    in_folder do |folder|
      assert_compiled_way(folder, "stop_when:") do |slots|
        slots.numbers :out, count: 4, width: :byte, signed: false
        slots.fill_from_copy do |copy, pack|
          repeat(4, stop_when: copy.byte(0) == 0) { |i| pack[:out][i] = copy.byte(i) }
        end
      end
    end
  end

  def test_a_packed_format_compiles_the_routine
    in_folder do |folder|
      assert_compiled_way(folder, "packed format") do |slots|
        slots.numbers :heights, count: HEIGHTS.length, width: :byte, signed: false
        slots.fill_from_copy { |copy, pack| copy.unpack_rle at: RLE_AT, into: pack[:heights] }
      end
    end
  end

  def test_parts_in_pieces_compile_the_routine
    in_folder do |folder|
      assert_compiled_way(folder, "pieces:") do |slots|
        slots.numbers :music, count: 2, width: :byte, signed: false, pieces: 2
        slots.fill_from_copy(:music, pieces: 2) { |copy, pack, _release, piece| pack[:music].piece(piece)[0] = copy.byte(piece) }
      end
    end
  end

  # A routine that reads something of the machine is refused by the compiled way in its own words,
  # so the plain way must not make a pack from it.
  def test_a_read_of_the_machine_is_refused_as_the_compiled_way_refuses_it
    # `vblank run` wraps the environment's reads in methods of VBlank's own, to learn what a build
    # read, and they stay on for the process.
    VBlank::Live::BuildInputs.recording { nil }

    in_folder do |folder|
      reads = [
        lambda do |slots|
          slots.numbers :out, count: 1, width: :byte, signed: false
          slots.fill_from_copy { |_copy, pack| pack[:out][0] = ENV.fetch("HOME", "").length & 0xFF }
        end,
        lambda do |slots|
          slots.numbers :out, count: 1, width: :byte, signed: false
          slots.fill_from_copy { |_copy, pack| pack[:out][0] = PlainUnpackingRoutines.shell? ? 1 : 2 }
        end,
        lambda do |slots|
          slots.numbers :out, count: 1, width: :byte, signed: false
          slots.fill_from_copy { |_copy, pack| pack[:out][0] = PlainUnpackingRoutines.random_byte }
        end
      ]

      reads.each_with_index do |declare, read|
        refusals = [true, false].map do |compiled|
          assert_raises(StandardError, "read #{read} built #{compiled ? 'compiled' : 'plain'} was not refused") do
            pack_bytes(folder, compiled: compiled, &declare)
          end.message
        end

        assert_equal refusals.first, refusals.last
      end
    end
  end

  # A fault is the compiled way's, in its words.
  def test_a_read_past_the_end_of_the_copy_stops_the_build_as_the_compiled_way_does
    in_folder do |folder|
      declare = lambda do |slots|
        slots.numbers :out, count: 1, width: :byte, signed: false
        slots.fill_from_copy { |copy, pack| pack[:out][0] = copy.byte(copy.byte(PlainUnpackingRoutines::NEGATIVE_AT) * 1000) }
      end

      refusals = [true, false].map { |compiled| assert_raises(StandardError) { pack_bytes(folder, compiled: compiled, &declare) }.message }

      assert_equal refusals.first, refusals.last
    end
  end

  # A list's item and a slot's byte keep the low bits of what they are written, at each side of
  # where the plain way's quick path ends.
  def test_a_list_and_a_slot_keep_the_low_bits_of_a_number_that_does_not_fit
    in_folder do |folder|
      assert_plain_way(folder) do |slots|
        slots.numbers :kept, count: 12, width: :half, signed: true
        slots.numbers :bytes, count: 4, width: :byte, signed: false
        slots.fill_from_copy do |_copy, pack|
          narrow = list(:narrow, capacity: 6, width: :byte, full_of: 0)
          [127, 128, -128, -129, 200, -1].each_with_index { |number, i| narrow[i] = number }
          repeat(6) { |i| pack[:kept][i] = narrow[i] }
          wide = list(:wide, capacity: 6, width: :half, full_of: 0)
          [32_767, 32_768, -32_768, -32_769, 70_000, -1].each_with_index { |number, i| wide[i] = number }
          repeat(6) { |i| pack[:kept][i + 6] = wide[i] }
          [-1, 255, 256, 511].each_with_index { |number, i| pack[:bytes][i] = number }
          pack[:bytes][0] = pack[:bytes][3] + pack[:bytes][1]
        end
      end
    end
  end

  # One place past each end of a list and of a slot, which only the compiled way words.
  def test_a_place_outside_a_list_or_a_slot_stops_the_build_as_the_compiled_way_does
    in_folder do |folder|
      edges = [
        ->(pack, list) { pack[:out][0] = list[4] },
        ->(pack, list) { pack[:out][0] = list[-1] },
        ->(_pack, list) { list[4] = 1 },
        ->(_pack, list) { list[-1] = 1 },
        ->(pack, _list) { pack[:out][4] = 1 },
        ->(pack, _list) { pack[:out][-1] = 1 },
        ->(pack, _list) { pack[:out][0] = pack[:out][4] },
        ->(pack, _list) { pack[:out][0] = pack[:out][-1] }
      ]

      edges.each_with_index do |edge, number|
        declare = one_edge(edge)
        refusals = [true, false].map { |compiled| pack_or_refusal(folder, compiled: compiled, &declare) }

        assert_equal refusals.first, refusals.last, "edge #{number}"
      end
    end
  end

  # A number past 32 bits that no operation gives (a constant, a literal) reaches the pack only
  # through a verb or an operation, and each must give the compiled way's pack or compile.
  def test_a_constant_past_32_bits_gives_no_other_pack
    in_folder do |folder|
      PAST_32_BITS_ROUTINES.each do |name, declare|
        compiled = pack_or_refusal(folder, compiled: true, &declare)
        plain = pack_or_refusal(folder, compiled: false, &declare)
        # A routine the compiled way refuses has no pack to differ from.
        next if compiled.is_a?(Refusal)

        assert_equal compiled, plain, "#{name} made another pack as plain Ruby"
      end
    end
  end

  # What the routine changed outside itself is put back, so each build starts where the first did.
  def test_the_routine_leaves_what_the_game_keeps_as_it_was
    in_folder do |folder|
      tally = []
      declare = lambda do |slots|
        slots.numbers :out, count: 2, width: :byte, signed: false
        slots.fill_from_copy do |copy, pack|
          tally << copy.byte(1)
          pack[:out][0] = tally.length
          pack[:out][1] = tally.first
        end
      end

      first, lines = logged { pack_bytes(folder, compiled: false, &declare) }
      again, = logged { pack_bytes(folder, compiled: false, &declare) }

      assert_match(/ran as plain Ruby/, lines)
      assert_empty tally
      assert_equal again, first
      assert_equal [1, COPY.getbyte(1)], VBlank::Original::Pack.from_bytes(first).bytes_of(:out).bytes
    end
  end

  # The compiled way refuses a routine that changes something made outside it, and the plain
  # way's change would be lost with its process, so it gives the run up.
  def test_a_change_to_what_was_made_outside_the_routine_compiles_the_routine
    in_folder do |folder|
      with_constants_to_change(folder) do
        outside_changes.each do |shape, declare|
          plain, lines = logged { pack_or_refusal(folder, compiled: false, &declare) }
          compiled = pack_or_refusal(folder, compiled: true, &declare)

          assert_instance_of Refusal, compiled, "#{shape} built compiled"
          assert_equal compiled, plain, shape
          assert_includes lines, "which was made outside it", shape
        end
      end
    end
  end

  # What a local of setup holds in an Array or a Hash is the compiled way's to change too.
  def test_a_change_to_a_local_array_or_hash_still_runs_as_plain_ruby
    in_folder do |folder|
      nested = [[0], [0]]
      held = { kept: [0] }
      assert_plain_way(folder) do |slots|
        slots.numbers :out, count: 2, width: :byte, signed: false
        slots.fill_from_copy do |copy, pack|
          nested[0][0] = copy.byte(1)
          held[:kept][0] = copy.byte(2)
          pack[:out][0] = nested[0][0]
          pack[:out][1] = held[:kept][0] + PlainUnpackingRoutines::FIRST_BYTES[0] + PlainUnpackingRoutines::SIZES[1]
        end
      end
    end
  end

  # Ruby raises on a read of a class variable the superclass's took over, so no routine reads it.
  def test_a_game_with_an_overtaken_class_variable_still_runs_as_plain_ruby
    in_folder do |folder|
      with_constants_to_change(folder) do
        assert_plain_way(folder) do |slots|
          slots.numbers :out, count: 1, width: :byte, signed: false
          slots.fill_from_copy { |copy, pack| pack[:out][0] = copy.byte(1) }
        end
      end
    end
  end

  # The compiled way divides as `(number - number % divisor) / divisor`, which wraps within one
  # divisor of either end of 32 bits, where Ruby does not.
  # Ruby works a `ceildiv` out as a `div` of a negated number, which the compiled way does not.
  def test_a_ceildiv_of_a_number_below_the_divisor_runs_as_plain_ruby
    in_folder do |folder|
      assert_plain_way(folder, &one_word(->(copy) { copy.byte(1).ceildiv(1000) + (copy.byte(1) - 5000).ceildiv(7) }))
    end
  end

  # The compiler's watch of setup asks after each variable game code writes, the routine's too.
  def test_a_field_the_game_also_sets_is_the_routines_own
    in_folder do |folder|
      path = File.join(folder, "sized.rb")
      File.write(path, GAME_WITH_A_FIELD)
      block = eval(GAME_WITH_A_FIELD, TOPLEVEL_BINDING.dup, path, 1) # rubocop:disable Security/Eval -- a game file
      from = original(folder)
      build = lambda do
        game = VBlank.game("PLAIN", consoles: [game_console]) { instance_exec(from, &block) }
        game.program(console: game_console) && game.data_pack_file
      end
      plain, lines = logged(&build)

      assert_match(/ran as plain Ruby/, lines)
      assert_equal VBlank::Original::PlainUnpacking.turned_off(&build), plain
    end
  end

  def test_a_division_near_either_end_of_32_bits_compiles_the_routine
    in_folder do |folder|
      low = ->(copy) { copy.byte(1) - copy.byte(1) - 2_147_483_647 }
      high = ->(copy) { copy.byte(1) - copy.byte(1) + 2_147_483_647 }
      quotients = {
        "/" => ->(copy) { low.call(copy) / 1000 }, "div" => ->(copy) { low.call(copy).div(1000) },
        "divmod" => ->(copy) { low.call(copy).divmod(1000)[0] }, "a divisor below 0" => ->(copy) { high.call(copy) / -1000 },
        "ceildiv" => ->(copy) { high.call(copy).ceildiv(1000) }, "ceildiv below 0" => ->(copy) { low.call(copy).ceildiv(-1000) }
      }
      %i[floor toward_zero].each do |division|
        quotients.each do |name, quotient|
          # `/` is C's division under toward_zero, which wraps nowhere the watch can see it run.
          next if division == :toward_zero && ["/", "a divisor below 0"].include?(name)

          declare = one_word(quotient)
          plain, lines = logged { pack_bytes(folder, compiled: false, division: division, &declare) }

          assert_includes lines, "near the end of 32 bits", "#{name} under #{division}"
          assert_equal pack_bytes(folder, compiled: true, division: division, &declare), plain, "#{name} under #{division}"
        end
      end
    end
  end

  # Each asks something of the machine the build runs on, which another build can answer otherwise.
  def test_a_read_of_the_machine_gives_the_plain_run_up
    require "date"
    in_folder do |folder|
      machine_reads.each do |name, read|
        declare = one_word(read)
        _, lines = logged { pack_or_refusal(folder, compiled: false, &declare) }

        assert_match(/reads the machine/, lines, name)
        refute_includes lines, "ran as plain Ruby", name
      end
    end
  end

  # The stand-in's own names are none a routine would write.
  def test_an_instance_variable_of_the_routines_is_its_own
    in_folder do |folder|
      %i[lists tables game].each do |name|
        read_back = lambda do |slots|
          slots.numbers :out, count: 1, width: :word, signed: true
          case name
          when :lists then slots.fill_from_copy { |_copy, pack| pack[:out][0] = (@lists ||= 9) == 9 ? 1 : 2 }
          when :tables then slots.fill_from_copy { |_copy, pack| pack[:out][0] = (@tables ||= 9) == 9 ? 1 : 2 }
          else slots.fill_from_copy { |_copy, pack| pack[:out][0] = (@game ||= 9) == 9 ? 1 : 2 }
          end
        end

        assert_plain_way(folder, &read_back)
      end
    end
  end

  # Ruby's YAML library keeps a cache in its Ractor's store, which is no read of the game's.
  def test_a_routine_that_reads_yaml_builds_both_ways
    in_folder do |folder|
      declare = one_word(->(copy) { PlainUnpackingRoutines::Sizes.new.from_yaml + copy.byte(1) })

      assert_plain_way(folder, &declare)
    end
  end

  # A routine can rescue what a stand-in raises to stop the run, or return from an `ensure`.
  def test_a_stop_the_routine_rescues_still_gives_the_run_up
    in_folder do |folder|
      declare = lambda do |slots|
        slots.numbers :out, count: 2, width: :word, signed: true
        slots.fill_from_copy do |_copy, pack|
          begin
            pack[:out][0] = PlainUnpackingRoutines::BIG
          rescue Exception # rubocop:disable Lint/RescueException -- the stop of a run is one
            pack[:out][1] = 3
          end
        end
      end

      compiled = pack_or_refusal(folder, compiled: true, &declare)
      plain, lines = logged { pack_or_refusal(folder, compiled: false, &declare) }

      assert_equal compiled, plain
      refute_includes lines, "ran as plain Ruby"
    end
  end

  # A pack kept for one way of dividing is not the other's.
  def test_a_kept_pack_is_for_one_way_of_dividing
    in_folder do |folder|
      cache = File.join(folder, "packs")
      declare = one_word(->(copy) { (copy.byte(1) - 100) / 7 })

      floor = logged { pack_bytes(folder, compiled: false, cache: cache, division: :floor, &declare) }.first
      toward_zero = logged { pack_bytes(folder, compiled: false, cache: cache, division: :toward_zero, &declare) }.first

      assert_equal pack_bytes(folder, compiled: true, division: :toward_zero, &declare), toward_zero
      refute_equal floor, toward_zero
    end
  end

  def test_a_kept_pack_is_read_without_running_the_routine
    in_folder do |folder|
      cache = File.join(folder, "packs")
      declare = four_bytes_copied

      first, = logged { pack_bytes(folder, compiled: false, cache: cache, &declare) }
      played = VBlank::Original::RoutineBuild.packs_played
      again, lines = logged { pack_bytes(folder, compiled: false, cache: cache, &declare) }

      assert_equal first, again
      assert_equal played, VBlank::Original::RoutineBuild.packs_played
      assert_match(/kept/, lines)
    end
  end

  # A routine the plain way gave up on is not tried again while its files are as they were.
  def test_a_routine_that_gave_up_compiles_at_once_next_time
    in_folder do |folder|
      cache = File.join(folder, "packs")
      declare = heights_unpacked

      first, = logged { pack_bytes(folder, compiled: false, cache: cache, &declare) }
      played = VBlank::Original::RoutineBuild.packs_played
      again, lines = logged { pack_bytes(folder, compiled: false, cache: cache, &declare) }

      assert_equal first, again
      assert_equal played, VBlank::Original::RoutineBuild.packs_played
      assert_match(/gave up before/, lines)
    end
  end

  # Running out of time tells nothing of the next build, on a machine less busy, so nothing is kept
  # of it. A routine in two parts has no compiled pack to read unbuilt, so it shows the retry.
  def test_a_run_given_up_for_time_is_tried_again_next_build
    in_folder do |folder|
      cache = File.join(folder, "packs")
      declare = many_steps_in_two_parts

      slow, lines = logged { with_no_time_to_run { pack_bytes(folder, compiled: false, cache: cache, &declare) } }
      again, after = logged { pack_bytes(folder, compiled: false, cache: cache, &declare) }

      assert_includes lines, "it ran for more than"
      assert_equal pack_bytes(folder, compiled: true, &declare), slow
      assert_equal slow, again
      assert_match(/ran as plain Ruby/, after)
    end
  end

  # The watch goes on seeing methods give back while its stop unwinds them, and each must leave
  # the run marked as stopped for time: a run not so marked is kept against the routine.
  def test_a_stop_for_time_stays_one_for_time_as_it_unwinds
    stopped_for_time = VBlank::Original::ForkedRun.call(seconds: 60) do
      watch = VBlank::Original::NumberWatch.new(seconds: -1)
      begin
        watch.watching { PlainUnpackingRoutines.outer_sum }
      rescue VBlank::Original::PlainUnpacking::GiveUp
        watch.out_of_time?
      end
    end

    assert_equal true, stopped_for_time
  end

  # The compiled way kept its pack, so while its files are as they were it is read, and a routine
  # too slow to run as Ruby does not spend its time again every build.
  def test_a_pack_a_compiled_build_kept_is_read_before_the_routine_is_run_again
    in_folder do |folder|
      cache = File.join(folder, "packs")
      declare = many_steps

      slow, = logged { with_no_time_to_run { pack_bytes(folder, compiled: false, cache: cache, &declare) } }
      built = VBlank::Original::RoutineBuild.builds_made
      again, lines = logged { pack_bytes(folder, compiled: false, cache: cache, &declare) }

      assert_equal slow, again
      assert_equal built, VBlank::Original::RoutineBuild.builds_made
      refute_match(/plain run/, lines)
    end
  end

  # A trace with no one target stops Ruby's JIT helping the whole process from then on, so the
  # run's own must be in its child.
  def test_the_plain_way_sets_no_trace_without_a_target_in_the_builds_process
    # The recorder is a method put over TracePoint's, which would stay on for every test after
    # this one, its frame in each of their calls. So the build runs in a child of the test's own.
    seen = VBlank::Original::ForkedRun.call(seconds: 200) { traces_of_a_plain_build }

    assert_instance_of Recorded, seen, seen.to_s
    assert_equal 1, seen.of_a_trace_of_its_own.length
    assert_match(/ran as plain Ruby/, seen.log)
    assert_empty seen.of_the_build
  end

  def test_a_child_that_is_killed_compiles_the_routine_and_keeps_nothing_of_it
    in_folder do |folder|
      cache = File.join(folder, "packs")
      # In two parts, so no compiled pack is read unbuilt in place of a second try.
      declare = many_steps_in_two_parts
      # The child names itself with `$$`: a call that asks for its number gives the run up first.
      kill = Ractor.shareable_proc { |_value| Process.kill(:KILL, $$) } # rubocop:disable Style/SpecialGlobalVars

      killed, lines = logged do
        while_swapped(VBlank::Original::PlainUnpacking, :check_number, kill) { pack_bytes(folder, compiled: false, cache: cache, &declare) }
      end

      assert_includes lines, "its process ended with no answer"
      assert_equal pack_bytes(folder, compiled: true, &declare), killed
      _, lines = logged { pack_bytes(folder, compiled: false, cache: cache, &declare) }
      assert_match(/ran as plain Ruby/, lines)
    end
  end

  def test_where_no_process_can_be_forked_the_routine_is_compiled
    in_folder do |folder|
      no = Ractor.shareable_proc { false }

      while_swapped(VBlank::Original::ForkedRun, :possible?, no) do
        # A routine of its own: one another test compiled in this process is not compiled again.
        assert_compiled_way(folder, "no process can be forked here") do |slots|
          slots.numbers :out, count: 2, width: :byte, signed: false
          slots.fill_from_copy { |copy, pack| repeat(2) { |i| pack[:out][i] = copy.byte(i) } }
        end
      end
    end
  end

  # What a build says where it refuses.
  Refusal = Data.define(:words)
  # What TraceRecorder saw: of one trace set to show it sees them, and of a build.
  Recorded = Data.define(:of_a_trace_of_its_own, :of_the_build, :log)

  private

  # Routines declared from a method of their own: what a block can see around it is part of the
  # pack cache's key, and a test's locals change between its two builds.
  def four_bytes_copied
    lambda do |slots|
      slots.numbers :out, count: 4, width: :byte, signed: false
      slots.fill_from_copy { |copy, pack| repeat(4) { |i| pack[:out][i] = copy.byte(i) } }
    end
  end

  # Enough answers for the watch to look at the clock (NumberWatch::CLOCK_EVERY_MASK).
  def many_steps(part = nil)
    lambda do |slots|
      slots.numbers :out, count: 4, width: :byte, signed: false
      slots.fill_from_copy(part) { |copy, pack| repeat(3000) { |i| pack[:out][i % 4] = copy.byte(i % 4) } }
    end
  end

  def many_steps_in_two_parts
    first = many_steps(:first)
    lambda do |slots|
      first.call(slots)
      slots.numbers :last, count: 1, width: :byte, signed: false
      slots.fill_from_copy(:second) { |copy, pack| pack[:last][0] = copy.byte(4) }
    end
  end

  # Runs the block with a watch that finds the run's time gone the first time it looks.
  def with_no_time_to_run(&)
    none = Ractor.shareable_proc { |division:, **| __real_new(seconds: -1, division: division) }
    while_swapped(VBlank::Original::NumberWatch, :new, none, &)
  end

  # A routine that writes what +value+ makes of the copy to a word.
  def one_word(value)
    lambda do |slots|
      slots.numbers :out, count: 1, width: :word, signed: true
      slots.fill_from_copy { |copy, pack| pack[:out][0] = value.call(copy) }
    end
  end

  # Constants of a game's own that nothing freezes: the tests freeze every constant a file of
  # theirs declares, so these are declared by a file of the folder's.
  def with_constants_to_change(folder)
    file = File.join(folder, "held.rb")
    File.write(file, HELD_CONSTANTS)
    load file
    yield
  ensure
    Object.class_exec do
      %i[PlainUnpackingHeld PLAIN_UNPACKING_TOP PlainUnpackingBelow PlainUnpackingAbove].each do |name|
        remove_const(name) if const_defined?(name)
      end
    end
  end

  # Routines that change something made outside them, each a shape the compiled way refuses. The
  # changes are written out in each routine, since the compiled way reads them there.
  def outside_changes
    spot = Spot.new(0)
    rows = [Spot.new(0)]
    {
      "a member of a Struct a local holds" => changing { |copy| spot.tag = copy.byte(1) },
      "a member of a Struct in a local Array" => changing { |copy| rows[0].tag = copy.byte(1) },
      "a module's own field" => changing { |copy| PlainUnpackingRoutines::Tally.count = copy.byte(1) },
      "an Array in a constant" => changing { |copy| PlainUnpackingHeld::SIZES[0] = copy.byte(1) },
      "an Array in a constant Hash" => changing { |copy| PlainUnpackingHeld::BAG[:kept][0] = copy.byte(1) },
      "a memo of a module's" => changing { |_copy| PlainUnpackingRoutines::Memo.table },
      "a private constant Hash" => changing { |copy| PlainUnpackingHeld.remember(copy.byte(1)) },
      "a private constant Array" => changing { |copy| PlainUnpackingHeld.mark(copy.byte(1)) },
      "a field of a private class" => changing { |copy| PlainUnpackingHeld.tally(copy.byte(1)) },
      "a private top-level constant" => changing { |copy| PlainUnpackingHeld.mark_top(copy.byte(1)) },
      **changes_through_an_object_held_by_a_call
    }
  end

  # An object nothing names but what calls it: a lambda made on it, and a Method of it.
  def changes_through_an_object_held_by_a_call
    write = Port.new.setter
    resize = Port.new.method(:size=) # rubocop:disable VBlank/ReachAround -- a Method a local holds is the case
    {
      "a field of the object a lambda was made on" => changing { |copy| write.call(copy.byte(1)) },
      "a field of a Method's receiver" => changing { |copy| resize.call(copy.byte(1)) }
    }
  end

  def changing(&change)
    lambda do |slots|
      slots.numbers :out, count: 1, width: :byte, signed: false
      slots.fill_from_copy do |copy, pack|
        change.call(copy)
        pack[:out][0] = 1
      end
    end
  end

  # A routine of one reach for +edge+, with a slot and a list of four.
  def one_edge(edge)
    lambda do |slots|
      slots.numbers :out, count: 4, width: :byte, signed: false
      slots.fill_from_copy do |_copy, pack|
        list = list(:four, capacity: 4, width: :byte, full_of: 0)
        edge.call(pack, list)
      end
    end
  end

  def machine_reads
    {
      "Kernel.rand" => ->(_) { Kernel.rand(50) }, "Kernel.srand" => ->(_) { Kernel.srand(3) && 1 },
      "Kernel.sleep" => ->(_) { Kernel.sleep(0) }, "Date.today" => ->(_) { Date.today.year },
      "DateTime.now" => ->(_) { DateTime.now.year }, "File.exist?" => ->(_) { File.exist?(PlainUnpackingRoutines::FILE_AT) ? 1 : 2 },
      "File.binread" => ->(_) { File.binread(PlainUnpackingRoutines::FILE_AT, 4).getbyte(0) },
      "IO.binread" => ->(_) { IO.binread(PlainUnpackingRoutines::FILE_AT, 4).getbyte(0) },
      "Dir.pwd" => ->(_) { Dir.pwd.length }, "Dir.children" => ->(_) { Dir.children(__dir__).length },
      "FileTest" => ->(_) { FileTest.file?(PlainUnpackingRoutines::FILE_AT) ? 1 : 2 },
      "Process.pid" => ->(_) { Process.pid & 7 }, "GC.count" => ->(_) { GC.count },
      "Thread.current" => ->(_) { Thread.current.object_id & 7 }, "Thread.new" => ->(_) { Thread.new { 1 }.value },
      "Ractor.current[]" => ->(_) { Ractor.current[:vblank_test_plain_unpacking] ? 1 : 2 },
      "Ractor.current[]=" => ->(_) { Ractor.current[:vblank_test_plain_unpacking] = 1 }, "Ractor.new" => ->(_) { Ractor.new { 1 }.value },
      "object_id" => ->(_) { Object.new.object_id & 7 }, "hash" => ->(_) { "abc".hash & 7 },
      "shuffle" => ->(_) { [1, 2, 3].shuffle[0] }, "sample" => ->(_) { [1, 2, 3].sample },
      "ARGV" => ->(_) { ARGV.length }, "ObjectSpace" => ->(_) { ObjectSpace.count_objects[:TOTAL] & 7 },
      "Time.new" => ->(_) { Time.new.min }, "Time.at" => ->(copy) { Time.at(copy.byte(1)).year },
      "Time.utc" => ->(_) { Time.utc(2000).year }, "Date.parse" => ->(_) { Date.parse("2000-01-02").day },
      "SecureRandom" => ->(_) { SecureRandom.random_number(8) }
    }
  end

  def heights_unpacked
    lambda do |slots|
      slots.numbers :heights, count: HEIGHTS.length, width: :byte, signed: false
      slots.fill_from_copy { |copy, pack| copy.unpack_rle at: RLE_AT, into: pack[:heights] }
    end
  end

  def in_folder = Dir.mktmpdir { |folder| yield folder }

  def traces_of_a_plain_build
    TracePoint.prepend(TraceRecorder)
    of_its_own = traces_without_a_target { TracePoint.new(:line) { nil }.enable { nil } }

    in_folder do |folder|
      declare = four_bytes_copied
      log = nil
      of_the_build = traces_without_a_target { _, log = logged { pack_bytes(folder, compiled: false, &declare) } }
      Recorded.new(of_its_own, of_the_build, log)
    end
  end

  # Where each trace with no one target was switched on while the block ran.
  def traces_without_a_target
    Thread.current[:traces_without_a_target] = []
    yield
    Thread.current[:traces_without_a_target]
  ensure
    Thread.current[:traces_without_a_target] = nil
  end

  # The pack file a build of a game reading the made-up original makes, its routine declared by
  # +declare+. +compiled+ turns the plain way off.
  def pack_bytes(folder, compiled:, cache: false, division: :floor, &declare)
    from = original(folder)
    game = VBlank.game("PLAIN", consoles: [game_console], division: division) do
      screen :bitmap
      clear_screen :black
      data_pack(from: from, version: "1", cache: cache, &declare)
    end
    build = -> { game.program(console: game_console) && game.data_pack_file }
    # A routine another test compiled has the same words as this one, and other values in its
    # blocks' locals.
    VBlank::Original::RoutineBuild.forget_built
    compiled ? VBlank::Original::PlainUnpacking.turned_off(&build) : build.call
  end

  def pack_or_refusal(folder, compiled:, &declare)
    pack_bytes(folder, compiled: compiled, &declare)
  rescue StandardError => e
    Refusal.new(words: e.message)
  end

  # What the block gives, and the info lines logged while it ran.
  def logged
    before = VBlank.logger
    lines = StringIO.new
    VBlank.logger = VBlank::Logger.new(lines, level: :info)
    [yield, lines.string]
  ensure
    VBlank.logger = before
  end

  def assert_plain_way(folder, division: :floor, &declare)
    built = VBlank::Original::RoutineBuild.builds_made
    plain, lines = logged { pack_bytes(folder, compiled: false, division: division, &declare) }

    assert_equal built, VBlank::Original::RoutineBuild.builds_made, "the routine was compiled: #{lines}"
    assert_match(/ran as plain Ruby/, lines)
    assert_equal pack_bytes(folder, compiled: true, division: division, &declare), plain
  end

  def assert_compiled_way(folder, why, division: :floor, &declare)
    built = VBlank::Original::RoutineBuild.builds_made
    plain, lines = logged { pack_bytes(folder, compiled: false, division: division, &declare) }

    assert_operator VBlank::Original::RoutineBuild.builds_made, :>, built, "the routine was not compiled: #{lines}"
    assert_includes lines, why
    assert_equal pack_bytes(folder, compiled: true, division: division, &declare), plain
  end
end
