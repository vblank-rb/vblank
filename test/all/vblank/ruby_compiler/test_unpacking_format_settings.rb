# frozen_string_literal: true

require "test_helper"
require "tmpdir"
require "fileutils"
require "ruby_answers"
require "made_up_original"

# A format's routine that tests one of its settings: the fault is made only where the test is
# true, and the pack the compiler makes holds the bytes the routine's loops give.
#
# A game on the compiler brings its files in with Ruby's own `require`, and the compiler walks a
# format's routine from the file's tree, so each format here is loaded from a copy at a path of
# its own.
class TestUnpackingFormatSettings < Minitest::Test
  include RubyAnswers
  include MadeUpOriginal

  # Each file loaded as Ruby loads it, when this file loads (a Ractor cannot declare a module). It is a copy at a path
  # of its own, with its modules named with a Plain in front.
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
      pack = pack_of("LimitedCopy") { |format| limited_copy_game(from, format, 100) }

      assert_includes pack.bytes.join(","), "10,30,0,0"
    end
  end

  def test_a_fault_under_a_true_test_on_a_setting_is_made
    Dir.mktmpdir do |folder|
      from = original(folder)
      assert_raises(VBlank::Original::WrongCopy) do
        pack_of("LimitedCopy") { |format| limited_copy_game(from, format, 200) }
      end
    end
  end

  def test_a_setting_read_in_the_routines_loop_gives_its_bytes
    Dir.mktmpdir do |folder|
      from = original(folder)
      pack = pack_of("LimitedStream") { |format| limited_stream_game(from, format, 40) }

      assert_includes pack.bytes.join(","), "10,30,0,0"
    end
  end

  # Two masked streams read at the limit's default: a test on the setting at the routine's start and the stream
  # loops' stop on it, in the shape the real formats have. The pack is the sixteen bytes the streams make, interleaved.
  def test_a_masked_stream_format_with_a_limit_makes_its_bytes
    Dir.mktmpdir do |folder|
      from = copy_of(folder, [0xA0, 1, 2, 0x81, 0xAA, 0, 0x80, 9, 0x81, 0xAA, 0].pack("C*"))
      pack = pack_of("MaskedStreams::Interleaved") { |format| masked_streams_game(from, format) }

      assert_includes pack.bytes.join(","), "1,9,1,9,2,9,2,9,2,9,2,9,2,9,2,9"
    end
  end

  # The same streams with no end mark and no setting, a fixed count of groups each, read by the same stream routine
  # with `ends: false`.
  def test_masked_streams_of_a_fixed_count_make_their_bytes
    Dir.mktmpdir do |folder|
      from = copy_of(folder, [0x80, 1, 0x80, 2, 0x80, 3, 0x80, 4].pack("C*"))
      pack = pack_of("MaskedStreams::Fixed") { |format| fixed_streams_game(from, format) }

      assert_includes pack.bytes.join(","), "1,3,1,3,1,3,1,3,1,3,1,3,1,3,1,3,2,4"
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

  # The pack file of the game the block makes, built on the compiler, from the module at +name+ (a
  # path of constants) of the format files, loaded as Ruby loads them.
  def pack_of(name)
    game = yield Object.const_get("Plain#{name}")
    VBlank::Cartridge::EvaluatedGame.new(game_block_for(:compiled, game)).made_data_pack_file
  end
end
