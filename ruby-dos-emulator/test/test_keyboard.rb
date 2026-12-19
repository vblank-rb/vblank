# frozen_string_literal: true

require "test_helper"

# Every key of a PC keyboard can be pressed by name from Ruby, and a program that reads port 60h (the
# keyboard's) sees the key it is: a scan code of IBM's set 1.
class TestKeyboard < Minitest::Test
  include HandMadeProgram

  # The scan codes (set 1) of the keys a game is most likely to ask for.
  LETTERS = "qwertyuiop".chars.zip(0x10..0x19).to_h.merge("asdfghjkl".chars.zip(0x1E..0x26).to_h)
                        .merge("zxcvbnm".chars.zip(0x2C..0x32).to_h).freeze
  DIGITS = ("1".."9").zip(0x02..0x0A).to_h.merge("0" => 0x0B).freeze
  FUNCTION_KEYS = (1..10).to_h { |number| ["f#{number}", 0x3A + number] }.merge("f11" => 0x57, "f12" => 0x58).freeze

  Keyboard = RubyDOSEmulator::Keyboard

  private def scan_code_of(core, key)
    core.press([key])
    5.times { core.run_frame }
    code = core.peek(0x600, 1).getbyte(0)
    core.press([])
    5.times { core.run_frame }
    code
  end

  private def reading_keys
    written(copy_keyboard_port) do |path|
      core = RubyDOSEmulator::Core.new(path)
      5.times { core.run_frame }
      yield core
    ensure
      core&.destroy
    end
  end

  def test_a_program_reads_every_letter_pressed_from_ruby
    reading_keys do |core|
      LETTERS.each { |letter, code| assert_equal code, scan_code_of(core, :"key_#{letter}"), "key_#{letter}" }
    end
  end

  def test_a_program_reads_every_digit_and_function_key_pressed_from_ruby
    reading_keys do |core|
      DIGITS.merge(FUNCTION_KEYS).each { |name, code| assert_equal code, scan_code_of(core, :"key_#{name}"), "key_#{name}" }
    end
  end

  # The two a film of a program with a menu needs.
  def test_a_program_reads_escape_and_space
    reading_keys do |core|
      assert_equal 0x01, scan_code_of(core, :key_escape)
      assert_equal 0x39, scan_code_of(core, :key_space)
    end
  end

  def test_the_keys_the_game_pad_names_are_keys_of_the_keyboard_too
    reading_keys do |core|
      assert_equal LETTERS.fetch("z"), scan_code_of(core, :z)
      assert_equal scan_code_of(core, :key_enter), scan_code_of(core, :enter)
    end
  end

  # Counts the key events the machine is handed, for the test below. The core drops an event for a key already in
  # the state it asks for, so only the calls made show whether a key was handed over once.
  module KeyEventLog
    LOG = []

    def key_event(down, code)
      LOG << [down, code]
      super
    end
  end
  RubyDOSEmulator::Machine.prepend(KeyEventLog)

  def test_two_names_for_one_key_are_one_key_held_and_the_machine_is_told_once
    reading_keys do |core|
      KeyEventLog::LOG.clear
      core.press(%i[ctrl key_left_ctrl])
      core.press([])

      assert_equal Keyboard::KEYS.fetch(:key_left_ctrl), RubyDOSEmulator::Core::KEYS.fetch(:ctrl)
      assert_equal [[true, 306], [false, 306]], KeyEventLog::LOG
    end
  end

  def test_a_key_a_pc_keyboard_does_not_have_is_refused
    reading_keys { |core| assert_raises(ArgumentError) { core.press([:key_fire]) } }
  end

  def test_every_key_has_one_name_and_one_number_and_the_table_has_the_keys_of_a_101_key_board
    assert_equal 101, Keyboard::KEYS.size
    assert_equal Keyboard::KEYS.size, Keyboard::KEYS.values.uniq.size
    assert_equal Keyboard::KEYS.size, Keyboard::KEYS.keys.uniq.size
    assert(Keyboard::KEYS.keys.all? { |name| name.start_with?("key_") })
    assert_empty Keyboard::KEYS.keys - RubyDOSEmulator::Core::KEYS.keys
  end
end
