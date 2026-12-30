# frozen_string_literal: true

require_relative "test_helper"

# A program made by hand that asks the first port what a test tells it to, over the console's serial
# line, and keeps what each byte got back (psx-spx, "Controllers and Memory Cards"). The test writes
# the bytes to send into main RAM and their count last; the program sends them in one command, with
# the port selected from before the first to after the last, then sets the count back to nought.
module CardAskingProgram
  COUNT_AT = 0x8002_0000  # how many bytes to send, nought once they are sent
  PAUSE_AT = 0x8002_0004  # how long the program waits after each byte, as turns of an empty loop
  SENT_AT = 0x8002_0100   # the bytes to send, a word each
  GOT_AT = 0x8002_1000    # what each got back, a word each

  SHORT_PAUSE = 400
  LONG_PAUSE = 200_000    # about a frame of the console

  # The serial port's registers, from 1F800000h.
  DATA = 0x1040
  STATUS = 0x1044
  MODE = 0x1048
  CONTROL = 0x104A
  BAUD = 0x104E

  SELECT = 0x1003         # the port selected, sending enabled
  RECEIVED = 2            # STATUS: a byte has come in

  # MIPS words with branches to names (psx-spx, "CPU Specifications"), every load and branch
  # followed by a NOP in its delay slot.
  class Words
    attr_reader :words

    def initialize
      @words = []
      @labels = {}
      @branches = []
    end

    def label(name) = @labels[name] = @words.size

    def load_upper(target, value) = @words << (0x3C00_0000 | (target << 16) | value)
    def or_immediate(target, source, value) = immediate(0x3400_0000, target, source, value: value)
    def and_immediate(target, source, value) = immediate(0x3000_0000, target, source, value: value)
    def add_immediate(target, source, value) = immediate(0x2400_0000, target, source, value: value)
    def load_word(target, offset, base) = load(0x8C00_0000, target, offset: offset, base: base)
    def load_half(target, offset, base) = load(0x9400_0000, target, offset: offset, base: base)
    def load_byte(target, offset, base) = load(0x9000_0000, target, offset: offset, base: base)
    def store_word(source, offset, base) = immediate(0xAC00_0000, source, base, value: offset)
    def store_half(source, offset, base) = immediate(0xA400_0000, source, base, value: offset)
    def store_byte(source, offset, base) = immediate(0xA000_0000, source, base, value: offset)
    def branch_if_equal(left, right, name) = branch(0x1000_0000, left, right, to: name)
    def branch_unless_equal(left, right, name) = branch(0x1400_0000, left, right, to: name)

    def resolve
      @branches.each { |at, name| @words[at] |= (@labels.fetch(name) - at - 1) & 0xFFFF }
      @words
    end

    private

    def immediate(operation, target, source, value:)
      @words << (operation | (source << 21) | (target << 16) | (value & 0xFFFF))
    end

    def load(operation, target, offset:, base:)
      immediate(operation, target, base, value: offset)
      @words << 0
    end

    def branch(operation, left, right, to:)
      @branches << [@words.size, to]
      @words << (operation | (left << 21) | (right << 16))
      @words << 0
    end
  end

  ZERO, TEMP, TURNS, LIMIT, IO, BOX, LEFT, FROM, TO = 0, 9, 10, 11, 16, 17, 18, 19, 20

  module_function

  def words
    code = Words.new
    code.load_upper(IO, 0x1F80)
    code.load_upper(BOX, 0x8002)
    code.or_immediate(TEMP, ZERO, 0x0D)
    code.store_half(TEMP, MODE, IO)
    code.or_immediate(TEMP, ZERO, 0x88)
    code.store_half(TEMP, BAUD, IO)
    code.label(:idle)
    code.load_word(LEFT, 0, BOX)
    code.branch_if_equal(LEFT, ZERO, :idle)
    code.or_immediate(TEMP, ZERO, SELECT)
    code.store_half(TEMP, CONTROL, IO)
    pause(code, :selected, turns: SHORT_PAUSE)
    code.add_immediate(FROM, BOX, SENT_AT - COUNT_AT)
    code.add_immediate(TO, BOX, GOT_AT - COUNT_AT)
    send_bytes(code)
    code.store_half(ZERO, CONTROL, IO)
    pause(code, :released, turns: SHORT_PAUSE)
    code.store_word(ZERO, 0, BOX)
    code.branch_if_equal(ZERO, ZERO, :idle)
    code.resolve
  end

  def send_bytes(code)
    code.label(:next)
    code.load_word(TEMP, 0, FROM)
    code.store_byte(TEMP, DATA, IO)
    code.or_immediate(LIMIT, ZERO, 5000)
    code.label(:waiting)
    code.load_half(TEMP, STATUS, IO)
    code.and_immediate(TEMP, TEMP, RECEIVED)
    code.branch_unless_equal(TEMP, ZERO, :got)
    code.add_immediate(LIMIT, LIMIT, -1)
    code.branch_unless_equal(LIMIT, ZERO, :waiting)
    code.label(:got)
    code.load_byte(TEMP, DATA, IO)
    code.store_word(TEMP, 0, TO)
    code.load_word(TURNS, PAUSE_AT - COUNT_AT, BOX)
    turn_down(code, :between)
    code.add_immediate(FROM, FROM, 4)
    code.add_immediate(TO, TO, 4)
    code.add_immediate(LEFT, LEFT, -1)
    code.branch_unless_equal(LEFT, ZERO, :next)
  end

  def pause(code, name, turns:)
    code.or_immediate(TURNS, ZERO, turns)
    turn_down(code, name)
  end

  # Counts TURNS down to nought.
  def turn_down(code, name)
    code.label(name)
    code.add_immediate(TURNS, TURNS, -1)
    code.branch_unless_equal(TURNS, ZERO, name)
  end

  def write(dir) = HandMadeProgram.write(dir, words)

  # Sets +bytes+ going as one command; #answers reads what they got back once it is over.
  def start(core, bytes, pause: SHORT_PAUSE)
    bytes.each_with_index { |byte, i| core.ram_write32(SENT_AT + (i * 4), byte) }
    core.ram_write32(PAUSE_AT, pause)
    core.ram_write32(COUNT_AT, bytes.size)
  end

  def answers(core, count)
    frames = 0
    until core.ram_read32(COUNT_AT).zero?
      core.run_frame
      frames += 1
      raise "the program did not send its bytes" if frames > 600
    end
    Array.new(count) { |i| core.ram_read32(GOT_AT + (i * 4)) & 0xFF }
  end

  # Sends +bytes+ as one command and returns what each got back.
  def ask(core, bytes)
    start(core, bytes)
    answers(core, bytes.size)
  end
end
