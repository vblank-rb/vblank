# frozen_string_literal: true

# DOS MADE SLOW, as a real DOS waits on a disk. DOSBox answers DOS's calls itself, so a timer
# interrupt never lands inside one, and a build that lost those would pass every other test. This
# puts a few instructions in front of DOS's INT 21h (in the interrupt table's free vectors 68h to
# 6Fh), which wait for timer interrupts before they go on to DOS's own. A test requires this.
module DOSSlowCalls
  SHIM_AT = 0x1A0
  DOS_VECTOR_AT = 0x21 * 4
  STI = 0xFB
  PUSH_CX = 0x51
  MOV_CX = 0xB9
  HLT = 0xF4
  LOOP_BACK_TO_HLT = [0xE2, 0xFD].freeze
  POP_CX = 0x59
  JMP_FAR = 0xEA

  # The routine: +halts+ timer interrupts waited for with interrupts on, then a far jump to
  # +dos_vector+, the offset and then the segment, as a vector holds them. CX is a number DOS is
  # given (a write's count), so it is kept.
  def self.shim_before(dos_vector, halts: 2)
    [STI, PUSH_CX, MOV_CX, halts & 0xFF, halts >> 8, HLT, *LOOP_BACK_TO_HLT, POP_CX, JMP_FAR].pack("C*") + dos_vector
  end

  def self.vector = [SHIM_AT, 0].pack("vv")

  # THE REGISTER CHECK: a DOS that spins with known values in every register, segment and flag
  # while interrupts land between any two of its instructions, and counts each round where one
  # came back changed. NT, DF and CF are set, as real mode's code may leave them. It is put in
  # the program's own memory, on a 16-byte bound, and INT 21h points at its first byte.
  CHECK_CALLS_AT = 4
  CHECK_ERRORS_AT = 8
  CHECK_LEFT_AT = 12
  CHECK_SP_AT = 16
  CHECK_SS_AT = 18
  CHECK_CODE_AT = 32
  CHECKED_FLAGS = 0x4603 # NT, DF, IF, CF and the one that always reads one
  FLAG_BITS = 0x4FD5
  CHECKED_REGISTERS = { eax: 0x11112222, ebx: 0x33334444, ecx: 0x55556666, edx: 0x77778888,
                        esi: 0x9999AAAA, edi: 0xBBBBCCCC, ebp: 0xDDDDEEEE }.freeze
  CHECKED_SEGMENTS = { ds: 0x1234, es: 0x2345, fs: 0x3456, gs: 0x4567 }.freeze

  # The routine's bytes: +rounds+ looks at each call, then a far jump to +dos_vector+.
  def self.register_check(dos_vector, rounds:)
    asm = VBlank::IR::Backends::DOS::X86.new
    cell = ->(at, size) { VBlank::IR::Backends::DOS::X86.mem(nil, at, seg: :cs, size: size) }
    asm.jmp("start")
    asm.bytes("\0" * (CHECK_CODE_AT - asm.here))
    asm.label("start")
    asm.sti
    asm.pushf
    asm.pushad
    CHECKED_SEGMENTS.each_key { |register| asm.push(register) }
    asm.inc(cell.call(CHECK_CALLS_AT, 32))
    asm.mov(cell.call(CHECK_SP_AT, 16), :sp)
    asm.mov(cell.call(CHECK_SS_AT, 16), :ss)
    asm.mov(cell.call(CHECK_LEFT_AT, 32), rounds)
    asm.label("again")
    asm.mov(:ax, CHECKED_FLAGS)
    asm.push(:ax)
    CHECKED_SEGMENTS.each do |register, value|
      asm.mov(:ax, value)
      asm.mov(register, :ax)
    end
    CHECKED_REGISTERS.each { |register, value| asm.mov(register, value) }
    asm.popf
    8.times { asm.nop }
    asm.pushf
    CHECKED_REGISTERS.each do |register, value|
      asm.cmp(register, value)
      asm.jne("changed")
    end
    CHECKED_SEGMENTS.each do |register, value|
      asm.mov(:ax, register)
      asm.cmp(:ax, value)
      asm.jne("changed")
    end
    asm.mov(:ax, :ss)
    asm.cmp(:ax, cell.call(CHECK_SS_AT, 16))
    asm.jne("changed")
    asm.mov(:ax, :sp)
    asm.inc(:ax) # the flags just pushed
    asm.inc(:ax)
    asm.cmp(:ax, cell.call(CHECK_SP_AT, 16))
    asm.jne("changed")
    asm.pop(:ax)
    asm.and(:ax, FLAG_BITS)
    asm.cmp(:ax, CHECKED_FLAGS & FLAG_BITS)
    asm.je("same")
    asm.jmp("counted")
    asm.label("changed")
    asm.pop(:ax)
    asm.label("counted")
    asm.inc(cell.call(CHECK_ERRORS_AT, 32))
    asm.label("same")
    asm.dec(cell.call(CHECK_LEFT_AT, 32))
    asm.jne("again")
    asm.cld
    CHECKED_SEGMENTS.keys.reverse_each { |register| asm.pop(register) }
    asm.popad
    asm.popf
    asm.byte(0xEA) # a far jump: the offset and then the segment, as a vector holds them
    asm.bytes(dos_vector)
    asm.assemble.bytes
  end

  # What a run needs to have DOS made slow from the first pass.
  module Run
    def initialize(halts: 2, **options)
      super(**options)
      @halts = halts
    end

    private

    def press_before_first_pass
      super
      @core.poke(DOSSlowCalls::SHIM_AT, DOSSlowCalls.shim_before(@core.peek(DOSSlowCalls::DOS_VECTOR_AT, 4), halts: @halts))
      @core.poke(DOSSlowCalls::DOS_VECTOR_AT, DOSSlowCalls.vector)
    end
  end
end
