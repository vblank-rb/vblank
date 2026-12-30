# frozen_string_literal: true

require_relative "test_helper"

# The card in the first slot, as a frontend keeps it: a save folder's card read as the core starts
# and written back as it is destroyed, and none written where there is no folder or nothing changed.
class TestCoreMemoryCard < Minitest::Test
  # j to itself, at the load address
  SPIN = [0x0800_0000 | 0x4000, 0].freeze

  def test_a_new_console_has_a_formatted_card
    with_program do |dir, program|
      core = RubyPS1Emulator::Core.new(program)

      assert_equal "MC", core.memory_card.byteslice(0, 2)
      assert_equal 128 * 1024, core.memory_card.bytesize
      core.destroy
      assert_empty Dir.glob(File.join(dir, "*.srm")), "a core with no save folder writes no card"
    end
  end

  def test_a_save_folders_card_is_read_and_written_back_when_it_changed
    with_program do |dir, program|
      card = "\x07".b * (128 * 1024)
      File.binwrite(File.join(dir, "test.srm"), card)
      core = RubyPS1Emulator::Core.new(program, save_dir: dir)
      assert_equal card, core.memory_card
      core.memory_card = "\x09".b * 128
      core.destroy

      assert_equal ("\x09".b * 128) + card.byteslice(128, card.bytesize - 128), File.binread(File.join(dir, "test.srm"))
    end
  end

  def test_an_unchanged_card_is_left_alone
    with_program do |dir, program|
      core = RubyPS1Emulator::Core.new(program, save_dir: dir)
      core.run_frame
      core.destroy

      assert_empty Dir.glob(File.join(dir, "*.srm"))
    end
  end

  private

  def with_program
    Dir.mktmpdir do |dir|
      yield dir, HandMadeProgram.write(dir, SPIN)
    end
  end
end
