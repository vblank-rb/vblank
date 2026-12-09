# frozen_string_literal: true

require "test_helper"
require "tmpdir"
require "fileutils"
require "made_up_original"

VBlank.require_game_file "../../../limited_formats"

# A game's test builds a data pack on a bare `VBlank::Builder.new`, with the formats of a game that is on the plain Ruby
# compiler. That game's files are loaded as Ruby loads them (`VBlank.require_game_file` is a plain `require` there), so a
# routine's `if` on a setting is Ruby's own. Run as it stands, a setting answers true each time, and the routine would
# fault where its test is false. The pack must be the one the game's own build makes: the unpacking is built on the
# compiler where a format is such a file's.
class TestUnpackingOnABareBuilder < Minitest::Test
  include MadeUpOriginal

  # The same file as Ruby loads it, at a path of its own and with its modules named Plain..., recorded as a file of a
  # game on the compiler (Game#require_game_file does that). Loaded when this file loads: a Ractor cannot declare a module.
  PLAIN_PATH = begin
    folder = Dir.mktmpdir("plain_limited")
    copy = File.join(folder, "limited_formats.rb")
    text = File.read(File.expand_path("../../../limited_formats.rb", __dir__))
    File.write(copy, text.gsub(/\b(LimitedCopy|LimitedStream)\b/) { "Plain#{Regexp.last_match(1)}" })
    load copy
    VBlank::DSL::PlainRuby::InstanceVariables.record_compiled_game_file(copy)
    copy
  end

  def test_a_fault_under_a_false_test_on_a_setting_is_not_made
    assert_equal limited_bytes(LimitedCopy, 100), limited_bytes(PlainLimitedCopy, 100)
    assert_equal [10, 30], limited_bytes(PlainLimitedCopy, 100).first(2)
  end

  def test_a_fault_under_a_true_test_on_a_setting_is_made
    assert_raises(VBlank::Original::WrongCopy) { limited_bytes(PlainLimitedCopy, 200) }
  end

  def test_a_setting_read_in_the_routines_loop_gives_the_same_bytes
    assert_equal limited_stream_bytes(LimitedStream, 40), limited_stream_bytes(PlainLimitedStream, 40)
  end

  private

  # The first four bytes the +format+'s limited unpacking writes, handed +limit+, on a bare Builder.
  def limited_bytes(format, limit)
    pack = VBlank::Builder.new.data_pack(from: original_in_folder, version: "1", formats: [format]) do |slots|
      slots.numbers :out, count: 4, width: :byte, signed: false
      slots.fill_from_copy { |copy, given| copy.unpack_limited at: SPEEDS_AT, into: given[:out], limit: limit }
    end
    bytes_written_by(pack)
  end

  # The same for the format that reads its setting in a loop.
  def limited_stream_bytes(format, limit)
    pack = VBlank::Builder.new.data_pack(from: original_in_folder, version: "1", formats: [format]) do |slots|
      slots.numbers :out, count: 4, width: :byte, signed: false
      slots.fill_from_copy { |copy, given| copy.unpack_limited_stream at: SPEEDS_AT, into: given[:out], limit: limit }
    end
    bytes_written_by(pack)
  end

  def original_in_folder
    @folder ||= Dir.mktmpdir
    original(@folder)
  end

  def bytes_written_by(pack)
    unpacking = pack.unpacking
    run = unpacking.run_on(VBlank::IR::Backends::Reference.new, frames: 20)
    fault = unpacking.fault_in(run)
    raise unpacking.fault_error(fault) if fault

    unpacking.slot_bytes_in(run).fetch(:out).bytes
  end

  def teardown = (FileUtils.rm_rf(@folder) if @folder)
end
