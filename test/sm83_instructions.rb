# frozen_string_literal: true

# The SM83's instructions read out of the bytes of a built cartridge, one at a time, for the tests
# that pin the order of a few instructions no run can be made to stop between (an interrupt taken
# between two of them). An operand byte that looks like a DI is not one, so the bytes are decoded.
module SM83Instructions
  DI = 0xF3
  EI = 0xFB
  RET = 0xC9
  LD_A_FROM_ADDRESS = 0xFA
  LD_ADDRESS_FROM_A = 0xEA

  # How many bytes each opcode takes, with its operands (Pan Docs, "CPU Instruction Set"): one
  # unless listed; the prefix 0xCB takes the opcode after it too.
  TWO_BYTE_OPCODES = [0x06, 0x0E, 0x16, 0x1E, 0x26, 0x2E, 0x3E, 0x10, 0x18, 0x20, 0x28, 0x30, 0x38, 0xC6, 0xCE, 0xD6, 0xDE,
                      0xE6, 0xEE, 0xF6, 0xFE, 0xE0, 0xF0, 0xE8, 0xF8, 0xCB].freeze
  THREE_BYTE_OPCODES = [0x01, 0x11, 0x21, 0x31, 0x08, 0xC2, 0xC3, 0xCA, 0xD2, 0xDA, 0xC4, 0xCC, 0xCD, 0xD4, 0xDC, 0xEA, 0xFA].freeze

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
      length = if THREE_BYTE_OPCODES.include?(opcode) then 3
               elsif TWO_BYTE_OPCODES.include?(opcode) then 2
               else 1
               end
      instructions << Instruction.new(opcode: opcode, operands: bytes[at + 1, length - 1])
      break if stops.include?(opcode)

      at += length
    end
    instructions
  end

  # Where in +instructions+ an instruction with +opcode+ and the address +address+ is.
  def self.positions_addressing(instructions, opcode, address)
    instructions.each_index.select { |at| instructions[at].opcode == opcode && instructions[at].operands == [address & 0xFF, address >> 8] }
  end
end
