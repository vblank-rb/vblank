# frozen_string_literal: true

# The SM83's instructions read out of the bytes of a built cartridge, one at a time, for the tests
# that pin the order of a few instructions no run can be made to stop between (an interrupt taken
# between two of them). An operand byte that looks like a DI is not one, so the bytes are decoded.
module SM83Instructions
  DI = 0xF3
  EI = 0xFB
  RET = 0xC9
  CALL = 0xCD
  JR = 0x18
  JR_Z = 0x28
  JP = 0xC3
  LD_A_FROM_ADDRESS = 0xFA
  LD_ADDRESS_FROM_A = 0xEA

  # How many bytes each of the 256 first opcodes takes with its operands, a row of sixteen for each
  # high nibble (Pan Docs, "CPU Instruction Set": the opcode tables). The prefix 0xCB takes the
  # opcode after it too, so it is two bytes; the opcodes the processor does not have take one.
  LENGTHS = [
    1, 3, 1, 1, 1, 1, 2, 1, 3, 1, 1, 1, 1, 1, 2, 1,
    2, 3, 1, 1, 1, 1, 2, 1, 2, 1, 1, 1, 1, 1, 2, 1,
    2, 3, 1, 1, 1, 1, 2, 1, 2, 1, 1, 1, 1, 1, 2, 1,
    2, 3, 1, 1, 1, 1, 2, 1, 2, 1, 1, 1, 1, 1, 2, 1,
    1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1,
    1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1,
    1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1,
    1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1,
    1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1,
    1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1,
    1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1,
    1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1,
    1, 1, 3, 3, 3, 1, 2, 1, 1, 1, 3, 2, 3, 3, 2, 1,
    1, 1, 3, 1, 3, 1, 2, 1, 1, 1, 3, 1, 3, 1, 2, 1,
    2, 1, 1, 1, 1, 1, 2, 1, 2, 1, 3, 1, 1, 1, 2, 1,
    2, 1, 1, 1, 1, 1, 2, 1, 2, 1, 3, 1, 1, 1, 2, 1
  ].freeze

  # The opcodes the SM83 does not have: decoding one means the bytes are not code.
  ILLEGAL_OPCODES = [0xD3, 0xDB, 0xDD, 0xE3, 0xE4, 0xEB, 0xEC, 0xED, 0xF4, 0xFC, 0xFD].freeze

  Instruction = Data.define(:opcode, :operands)

  # The built cartridge's bytes from the label +label+, +count+ of them.
  def self.bytes_at(cartridge, label, count = 4_096)
    start = cartridge.built.code.fetch(label)
    offset = start.bank.zero? ? start.address : (start.bank * 0x4000) + (start.address - 0x4000)
    cartridge.bytes.byteslice(offset, count).bytes
  end

  # The instructions of +bytes+ from the first, up to and including the first with an opcode in
  # +stops+.
  def self.decode(bytes, stops: [RET])
    instructions = []
    at = 0
    loop do
      opcode = bytes.fetch(at)
      raise ArgumentError, format("opcode 0x%02X is not an SM83 instruction", opcode) if ILLEGAL_OPCODES.include?(opcode)

      length = LENGTHS.fetch(opcode)
      instructions << Instruction.new(opcode: opcode, operands: bytes[at + 1, length - 1])
      break if stops.include?(opcode)

      at += length
    end
    instructions
  end

  # Where in +instructions+ an instruction with +opcode+ and the address +address+ is.
  def self.positions_addressing(instructions, opcode, address)
    instructions.each_index.select do |at|
      instructions[at].opcode == opcode && instructions[at].operands == [address & 0xFF, address >> 8]
    end
  end
end
