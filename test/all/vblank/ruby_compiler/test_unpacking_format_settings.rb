# frozen_string_literal: true

require "test_helper"
require "tmpdir"
require "fileutils"
require "ruby_answers"
require "made_up_original"

VBlank.require_game_file "../../../limited_formats"
VBlank.require_game_file "../../../masked_streams_format"

# A format's routine that tests one of its settings: the fault is made only where the test is true, and the pack
# the compiler makes is the one today's front end makes.
#
# A game on the compiler brings its files in with Ruby's own `require`, and the compiler walks a format's routine from
# the file's tree. Today's front end brings them in rewritten (`VBlank.require_game_file`). So each front end is given
# the format from its own load of the same file.
class TestUnpackingFormatSettings < Minitest::Test
  include RubyAnswers
  include MadeUpOriginal

  # Each file loaded as Ruby loads it, when this file loads (a Ractor cannot declare a module). It is a copy at a path
  # of its own, since the compiler walks a format that today's front end has not read from that path, and its modules
  # are named with a Plain in front, so they are not the rewritten file's.
  PLAIN_FORMATS = begin
    folder = Dir.mktmpdir("plain_formats")
    %w[limited_formats masked_streams_format].each do |name|
      copy = File.join(folder, "#{name}.rb")
      text = File.read(File.expand_path("../../../#{name}.rb", __dir__))
      File.write(copy, text.gsub(/\b(LimitedCopy|LimitedStream|MaskedStreams)\b/) { "Plain#{Regexp.last_match(1)}" })
      load copy
    end
    true
  end

  def test_a_fault_under_a_false_test_on_a_setting_is_not_made
    Dir.mktmpdir do |folder|
      from = original(folder)
      packs = packs_of(:limited, "LimitedCopy") { |format| limited_copy_game(from, format, 100) }

      assert_equal packs.fetch(:rewritten), packs.fetch(:compiled)
    end
  end

  def test_a_fault_under_a_true_test_on_a_setting_is_made
    Dir.mktmpdir do |folder|
      from = original(folder)
      BOTH.each do |front_end|
        assert_raises(VBlank::Original::WrongCopy, "on #{front_end}") do
          packs_of(:limited, "LimitedCopy", [front_end]) { |format| limited_copy_game(from, format, 200) }
        end
      end
    end
  end

  def test_a_setting_read_in_the_routines_loop_gives_the_same_pack
    Dir.mktmpdir do |folder|
      from = original(folder)
      packs = packs_of(:limited, "LimitedStream") { |format| limited_stream_game(from, format, 40) }

      assert_equal packs.fetch(:rewritten), packs.fetch(:compiled)
      assert_includes packs.fetch(:compiled).bytes.join(","), "10,30,0,0"
    end
  end

  # Two masked streams read at the limit's default: a test on the setting at the routine's start and the stream
  # loops' stop on it, in the shape the real formats have. The pack is the sixteen bytes the streams make, interleaved.
  def test_a_masked_stream_format_with_a_limit_makes_the_same_pack
    Dir.mktmpdir do |folder|
      from = copy_of(folder, [0xA0, 1, 2, 0x81, 0xAA, 0, 0x80, 9, 0x81, 0xAA, 0].pack("C*"))
      packs = packs_of(:streams, "MaskedStreams::Interleaved") { |format| masked_streams_game(from, format) }

      assert_equal packs.fetch(:rewritten), packs.fetch(:compiled)
      assert_includes packs.fetch(:compiled).bytes.join(","), "1,9,1,9,2,9,2,9,2,9,2,9,2,9,2,9"
    end
  end

  # The same streams with no end mark and no setting, a fixed count of groups each, read by the same stream routine
  # with `ends: false`.
  def test_masked_streams_of_a_fixed_count_make_the_same_pack
    Dir.mktmpdir do |folder|
      from = copy_of(folder, [0x80, 1, 0x80, 2, 0x80, 3, 0x80, 4].pack("C*"))
      packs = packs_of(:streams, "MaskedStreams::Fixed") { |format| fixed_streams_game(from, format) }

      assert_equal packs.fetch(:rewritten), packs.fetch(:compiled)
      assert_includes packs.fetch(:compiled).bytes.join(","), "1,3,1,3,1,3,1,3,1,3,1,3,1,3,1,3,2,4"
    end
  end

  private

  # A game that unpacks four bytes of the speeds with +format+, LimitedCopy, given +limit+.
  def limited_copy_game(from, format, limit)
    proc do
      pack = data_pack(from: from, version: "1", formats: [format]) do |slots|
        slots.numbers :out, count: 4, width: :byte, signed: false
        slots.fill_from_copy { |copy, given| copy.unpack_limited at: SPEEDS_AT, into: given[:out], limit: limit }
      end
      out = table :out, pack[:out]
      m = 0
      game_loop { m = out[0] }
    end
  end

  # The same with LimitedStream.
  def limited_stream_game(from, format, limit)
    proc do
      pack = data_pack(from: from, version: "1", formats: [format]) do |slots|
        slots.numbers :out, count: 4, width: :byte, signed: false
        slots.fill_from_copy { |copy, given| copy.unpack_limited_stream at: SPEEDS_AT, into: given[:out], limit: limit }
      end
      out = table :out, pack[:out]
      m = 0
      game_loop { m = out[0] }
    end
  end

  # A game that unpacks the sixteen bytes of two masked streams at the start of +from+.
  def masked_streams_game(from, format)
    proc do
      pack = data_pack(from: from, version: "1", formats: [format]) do |slots|
        slots.numbers :out, count: 16, width: :byte, signed: false
        slots.fill_from_copy { |copy, given| copy.unpack_interleaved at: 0, into: given[:out] }
      end
      out = table :out, pack[:out]
      m = 0
      game_loop { m = out[0] }
    end
  end

  # A game that unpacks the thirty-two bytes of two streams of two groups at the start of +from+.
  def fixed_streams_game(from, format)
    proc do
      pack = data_pack(from: from, version: "1", formats: [format]) do |slots|
        slots.numbers :out, count: 32, width: :byte, signed: false
        slots.fill_from_copy { |copy, given| copy.unpack_fixed at: 0, into: given[:out] }
      end
      out = table :out, pack[:out]
      m = 0
      game_loop { m = out[0] }
    end
  end

  # The pack file of the game the block makes from a format, on each of +front_ends+, by front end. The format is the
  # module at +name+ of the +file+: as today's front end rewrote it for one front end, as Ruby loaded it for the other.
  def packs_of(file, name, front_ends = BOTH)
    front_ends.to_h do |front_end|
      game = yield format_of(file, name, front_end)
      [front_end, VBlank::Cartridge::EvaluatedGame.new(game_block_for(front_end, game)).made_data_pack_file]
    end
  end

  # The module at +name+ (a path of constants) of the file for +front_end+. The module Ruby loads is kept inside a
  # module of its own, so its constants are not the rewritten file's.
  def format_of(_file, name, front_end)
    return Object.const_get(name) if front_end == :rewritten

    Object.const_get("Plain#{name}")
  end
end
