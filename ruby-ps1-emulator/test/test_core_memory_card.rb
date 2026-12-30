# frozen_string_literal: true

require_relative "test_helper"
require_relative "card_asking_program"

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

  # The start of a card read (52h): the card answers the second byte with its FLAG, then 5Ah 5Dh.
  READ = [0x81, 0x52, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0].freeze
  PAD = [0x01, 0x42, 0, 0, 0].freeze
  NEW_CARD = 0x08
  WRITTEN_CARD = 0x00
  SILENT = 0xFF
  GOOD_END = 0x47 # 'G'

  def test_a_cards_flag_says_it_is_new_until_it_is_written_to
    with_console do |core|
      assert_equal [NEW_CARD, 0x5A, 0x5D], ask(core, READ)[1, 3]
      assert_equal GOOD_END, ask(core, write_frame(5, 0x33)).last
      assert_equal WRITTEN_CARD, ask(core, READ)[1]
    end
  end

  def test_a_card_taken_out_answers_nothing_and_the_pad_still_answers
    with_console do |core|
      core.take_memory_card_out

      # psx-spx gives the first byte of an answer no value. This console reads nought for the first
      # byte after power-on, card in or not, since it receives only once the program has read the
      # data register.
      assert_equal [SILENT] * (READ.size - 1), ask(core, READ).drop(1)
      assert_equal [0x41, 0x5A], ask(core, PAD)[1, 2]
    end
  end

  def test_a_card_put_in_answers_the_first_command_it_is_sent
    with_console do |core|
      ask(core, write_frame(5, 0x33))
      core.take_memory_card_out
      ask(core, READ)
      core.put_memory_card_in

      assert_equal [NEW_CARD, 0x5A, 0x5D], ask(core, READ)[1, 3]
    end
  end

  def test_a_card_put_in_part_way_through_a_command_is_silent_until_the_next_one
    with_console do |core|
      core.take_memory_card_out
      CardAskingProgram.start(core, READ, pause: CardAskingProgram::LONG_PAUSE)
      2.times { core.run_frame }
      core.put_memory_card_in

      assert_equal [SILENT] * (READ.size - 1), CardAskingProgram.answers(core, READ.size).drop(1)
      assert_equal NEW_CARD, ask(core, READ)[1]
    end
  end

  def test_a_card_swapped_in_the_middle_of_a_command_is_silent_for_the_rest_of_it
    with_console do |core|
      CardAskingProgram.start(core, READ, pause: CardAskingProgram::LONG_PAUSE)
      frames = 0
      until core.ram_read32(CardAskingProgram::GOT_AT + 8) == 0x5A
        core.run_frame
        assert_operator frames += 1, :<, 60, "the card did not answer"
      end
      core.take_memory_card_out
      core.put_memory_card_in("\xAA".b * (128 * 1024))
      refute_equal 0, core.ram_read32(CardAskingProgram::COUNT_AT), "the command is still under way"
      got = CardAskingProgram.answers(core, READ.size)

      assert_equal [NEW_CARD, 0x5A], got[1, 2]
      assert_equal [SILENT] * (READ.size - 3), got.drop(3)
      assert_equal NEW_CARD, ask(core, READ)[1]
    end
  end

  def test_a_saved_state_carries_the_card_a_test_put_in
    with_console do |core|
      first = "\xAA".b * (128 * 1024)
      core.put_memory_card_in(first)
      state = core.serialize
      core.put_memory_card_in("\xBB".b * (128 * 1024))
      core.unserialize(state)

      assert_equal first, core.memory_card
    end
  end

  def test_a_saved_state_carries_whether_a_card_is_in_the_slot
    with_console do |core|
      with_a_card = core.serialize
      core.take_memory_card_out
      without = core.serialize

      core.unserialize(with_a_card)
      assert_equal NEW_CARD, ask(core, READ)[1]
      core.unserialize(without)
      assert_equal SILENT, ask(core, READ)[1]
    end
  end

  def test_a_card_stays_out_when_a_multitap_is_plugged_in
    with_console(frames: 0) do |core|
      core.take_memory_card_out
      core.plug_in_multitap
      5.times { core.run_frame }

      assert_equal SILENT, ask(core, READ)[1]
    end
  end

  def test_a_card_that_is_not_a_cards_size_is_refused
    with_console do |core|
      error = assert_raises(ArgumentError) { core.put_memory_card_in("\x01".b * 4) }

      assert_includes error.message, "131072 bytes"
      assert_equal "MC", core.memory_card.byteslice(0, 2)
    end
  end

  def test_a_save_folders_file_that_is_not_a_cards_size_is_refused_and_left_as_it_is
    with_program do |dir, program|
      file = File.join(dir, "test.srm")
      File.binwrite(file, "\x07".b * 200)

      error = assert_raises(ArgumentError) { RubyPS1Emulator::Core.new(program, save_dir: dir) }

      assert_includes error.message, "is 200"
      assert_equal "\x07".b * 200, File.binread(file)
    end
  end

  # The save folder gone: the card cannot be written, and the console is shut all the same, so a
  # second destroy has nothing to do.
  def test_a_console_is_shut_though_its_card_cannot_be_written
    with_program do |dir, program|
      folder = File.join(dir, "saves")
      Dir.mkdir(folder)
      core = RubyPS1Emulator::Core.new(program, save_dir: folder)
      core.memory_card = "\x01".b
      Dir.rmdir(folder)

      assert_raises(SystemCallError) { core.destroy }
      assert_nil core.destroy
    end
  end

  private

  def ask(core, bytes) = CardAskingProgram.ask(core, bytes)

  # The write command (57h) of a frame of +byte+, with the check byte the card wants after it.
  def write_frame(frame, byte)
    data = [byte] * 128
    number = [frame >> 8, frame & 0xFF]
    [0x81, 0x57, 0, 0, *number, *data, (number + data).inject(:^), 0, 0, 0]
  end

  # A console playing the program that asks what it is told, +frames+ played.
  def with_console(frames: 5)
    Dir.mktmpdir do |dir|
      core = RubyPS1Emulator::Core.new(CardAskingProgram.write(dir))
      begin
        frames.times { core.run_frame }
        yield core
      ensure
        core.destroy
      end
    end
  end

  def with_program
    Dir.mktmpdir do |dir|
      yield dir, HandMadeProgram.write(dir, SPIN)
    end
  end
end
