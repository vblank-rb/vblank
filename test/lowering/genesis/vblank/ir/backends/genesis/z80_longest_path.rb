# frozen_string_literal: true

# The longest the sound processor's program can take between two places, counted from its bytes,
# in its own cycles (T-states), by the Zilog manual's figure for each instruction.
# Only the instructions on the paths walked are known; any other raises, so a changed program is
# read again rather than miscounted.
class Z80LongestPath
  Recordings = VBlank::IR::Backends::Genesis::Runtime::Recordings
  # A cartridge byte read through the window waits for the 68000's bus, about 3.3 T-states
  # (SpritesMind's measurements of the Z80's window), counted as 4.
  CARTRIDGE_WAIT = 4
  # How often a walk passes a place that loops, at most. The bytes a copy past an end has left are
  # seven at most, two a turn. The FM chip is busy for about 90 T-states after a write, five turns
  # of the wait. The second timer comes round once in 256 ticks.
  #
  # A chunk runs past two ends at most, a bank's and the recording's, where the recording goes
  # round in FIFO_CHUNK samples or more. A shorter one can go round more than once inside a chunk.
  # That does not change the longest time with UNSAFE up (ControllerRead::LONGEST_UNSAFE_CYCLES):
  # the copy looks at BLOCK before each end it handles and again before it goes on from there, so
  # no stretch between two looks holds more than one of them.
  BOUNDS = { entry: 1, copy_rest: 4, entry_busy: 5, copy_past_end: 2, second_timer: 1 }.freeze
  CALL_TAKEN_MORE = 7
  DEAD = -Float::INFINITY
  # A state of the walk: where it is, the routine returns, what A holds of BLOCK, the zero flag
  # where it follows from BLOCK, the tick's way back to the copy, HL where it is a constant, and
  # how often each bounded place was passed.
  State = Data.define(:pc, :stack, :a_block, :zero, :tick_fill, :hl, :passed)

  def initialize(z80)
    @code = z80.code
    @at = ->(name) { z80.address_of(name) }
    @at_known = z80.label_addresses
    @block = Recordings::MAILBOX + Recordings::BLOCK
    @unsafe = Recordings::MAILBOX + Recordings::UNSAFE
  end

  # The longest from +from+ to the first of +ends+, BLOCK read as +reads+ on the way. A tick
  # looked for inside a chunk is not taken here (#with_ticks adds them by time).
  def longest(from:, ends:, reads:, ends_at_unsafe: false, **state)
    @ends = ends
    @ends_at_unsafe = ends_at_unsafe
    @reads = reads
    @memo = {}
    @start = State.new(pc: from, stack: [], a_block: nil, zero: nil, tick_fill: nil, hl: nil, passed: {}, **state)
    walk(@start)
  end

  # The longest a tick sounded inside a chunk takes (:chunk_tick and the call's own taking), with
  # the second timer come round or not.
  def chunk_tick(second_timer:)
    passed = second_timer ? {} : { second_timer: 1 }
    @tick ||= {}
    @tick[second_timer] ||= CALL_TAKEN_MORE + longest(from: @at.call(:chunk_tick), ends: ->(*) { false }, reads: :clear, passed: passed)
  end

  private

  def walk(state)
    return 0 if @ends.call(state.pc, state)

    found = @memo[state]
    raise unbounded_loop_message(state.pc) if found == :walking
    return found unless found.nil?

    @memo[state] = :walking
    ways = step(state).map { |cycles, after| [after == :end ? cycles : cycles + walk(after), after] }
    @memo[state] = ways.map(&:first).max || DEAD
  end

  def unbounded_loop_message(pc)
    label, = @at_known.to_h.select { |_, at| at <= pc }.max_by { |_, at| at }
    "The walk found a loop with no bound at Z80 address #{pc}, at or after the label #{label}. " \
      "Add the place to BOUNDS, with the most times a walk can pass it."
  end

  def word(at) = @code[at] | (@code[at + 1] << 8)

  # [cycles, the state after] for each way the instruction at +state+ can go, none where the way
  # is one the walk leaves: a new play, the reader waiting with its read-ahead full, the sound
  # processor gone quiet, a glide that goes over to reading straight from the cartridge.
  def step(state)
    pc = state.pc
    return [] if %i[new_play idle full entry_play glide_waits direct_loop].any? { |label| @at_known[label] == pc }

    BOUNDS.each do |label, most|
      next unless @at_known[label] == pc

      passed = state.passed.fetch(label, 0)
      return [] if passed >= most

      state = state.with(passed: state.passed.merge(label => passed + 1))
    end
    return patched(state) if [@at_known[:entry_looked_for], @at_known[:owed_looked_for]].include?(pc)

    decode(state)
  end

  # A byte the 68000 or the program writes: a NOP, or the one-byte call.
  def patched(state)
    to = state.pc == @at_known[:entry_looked_for] ? Recordings::ENTRY_CALL_AT : Recordings::ENTRY_OWED_AT
    [[4, state.with(pc: state.pc + 1)], [11, state.with(pc: to, stack: [*state.stack, state.pc + 1])]]
  end

  # The state with A or the flags written by something else.
  def forget(state, pc, a: true, flags: true)
    state.with(pc: pc, a_block: a ? nil : state.a_block, zero: flags ? nil : state.zero)
  end

  def decode(state)
    pc = state.pc
    op = @code[pc]
    plain = ->(cycles, size, **lost) { [[cycles, forget(state, pc + size, **{ a: false, flags: false }.merge(lost))]] }
    case op
    when 0x00 then plain.call(4, 1)
    when 0x01, 0x11, 0x31 then plain.call(10, 3)
    when 0x21 then [[10, state.with(pc: pc + 3, hl: word(pc + 1))]]
    when 0x23, 0x2B then [[6, state.with(pc: pc + 1, hl: nil)]]
    when 0x03, 0x13, 0x0B, 0x1B then plain.call(6, 1)
    when 0x04, 0x05, 0x0C, 0x0D, 0x14, 0x15, 0x1C, 0x1D then plain.call(4, 1, flags: true)
    when 0x24, 0x25, 0x2C, 0x2D then [[4, forget(state, pc + 1, a: false).with(hl: nil)]]
    when 0x3C, 0x3D, 0x0F, 0x07, 0x2F then plain.call(4, 1, a: true, flags: true)
    when 0x37 then plain.call(4, 1, flags: true)
    when 0x08 then plain.call(4, 1, a: true, flags: true)
    when 0xD9, 0xEB then [[4, state.with(pc: pc + 1, hl: nil)]]
    when 0xE3 then [[19, state.with(pc: pc + 1, hl: nil)]]
    when 0x09, 0x19, 0x29, 0x39 then [[11, forget(state, pc + 1, a: false).with(hl: nil)]]
    when 0x34, 0x35 then plain.call(11, 1, flags: true)
    when 0x1A then plain.call(7, 1, a: true)
    when 0x02, 0x12 then plain.call(7, 1)
    when 0x3A
      address = word(pc + 1)
      [[13, state.with(pc: pc + 3, a_block: address == @block ? @reads : nil)]]
    when 0x32 then store(state)
    when 0x22 then [[16, state.with(pc: pc + 3, tick_fill: word(pc + 1) == @at_known[:tick_fill] ? state.hl : state.tick_fill)]]
    when 0x2A then [[16, state.with(pc: pc + 3, hl: nil)]]
    when 0x06, 0x0E, 0x16, 0x1E, 0x26, 0x2E then plain.call(7, 2)
    when 0x3E then plain.call(7, 2, a: true)
    when 0x40..0x7F then move(state)
    when 0x80..0xBF then arithmetic(state, (op & 7) == 6 ? 7 : 4, 1)
    when 0xC6, 0xCE, 0xD6, 0xDE, 0xE6, 0xEE, 0xF6, 0xFE then arithmetic(state, 7, 2)
    when 0xC5, 0xD5, 0xE5, 0xF5 then plain.call(11, 1)
    when 0xC1, 0xD1 then plain.call(10, 1)
    when 0xE1 then [[10, state.with(pc: pc + 1, hl: nil)]]
    when 0xF1 then plain.call(10, 1, a: true, flags: true)
    when 0xC3 then [[10, state.with(pc: target(state))]]
    when 0xC2, 0xCA, 0xD2, 0xDA, 0xE2, 0xEA, 0xF2, 0xFA then jump(state, (op >> 3) & 7, 3, 10, 10)
    when 0x18 then [[12, state.with(pc: relative(pc))]]
    when 0x20, 0x28, 0x30, 0x38 then jump(state, (op >> 3) & 3, 2, 12, 7)
    when 0xCD then [[17, state.with(pc: word(pc + 1), stack: [*state.stack, pc + 3])]]
    when 0xC4, 0xCC, 0xD4, 0xDC, 0xE4, 0xEC, 0xF4, 0xFC then call_if(state, (op >> 3) & 7)
    when 0xC9 then returned(state, 10)
    when 0xC0, 0xC8, 0xD0, 0xD8, 0xE0, 0xE8, 0xF0, 0xF8
      ways = taken(state, (op >> 3) & 7)
      [*(returned(state, 11) if ways.include?(true)), *([[5, state.with(pc: pc + 1)]] if ways.include?(false))]
    when 0xED then extended(state)
    else
      raise "an instruction this walk does not know at #{pc}: #{op.to_s(16)}"
    end
  end

  def returned(state, cycles)
    return [[cycles, :end]] if state.stack.empty?

    [[cycles, state.with(pc: state.stack.last, stack: state.stack[0...-1])]]
  end

  def arithmetic(state, cycles, size)
    op = @code[state.pc]
    zero = op == 0xB7 && state.a_block ? state.a_block == :clear : nil
    a = [0xB7, 0xFE].include?(op) || (0xB8..0xBF).cover?(op) ? state.a_block : nil
    [[cycles, state.with(pc: state.pc + size, a_block: a, zero: zero)]]
  end

  def move(state)
    op = @code[state.pc]
    cycles = (op & 7) == 6 || ((op >> 3) & 7) == 6 ? 7 : 4
    into = (op >> 3) & 7
    [[cycles, state.with(pc: state.pc + 1, a_block: into == 7 ? nil : state.a_block,
                         hl: [4, 5].include?(into) ? nil : state.hl)]]
  end

  # A write to memory. The first of UNSAFE ends a walk that asks for it.
  def store(state)
    after = state.with(pc: state.pc + 3)
    return [[13, :end]] if word(state.pc + 1) == @unsafe && @ends_at_unsafe

    [[13, after]]
  end

  def extended(state)
    pc = state.pc
    case @code[pc + 1]
    when 0xA0 then [[16 + CARTRIDGE_WAIT, forget(state, pc + 2, a: false).with(hl: nil)]]
    when 0x42, 0x52, 0x62, 0x72 then [[15, forget(state, pc + 2, a: false).with(hl: nil)]]
    when 0x4B, 0x5B then [[20, state.with(pc: pc + 4)]]
    else
      raise "an instruction this walk does not know at #{pc}: ed #{@code[pc + 1].to_s(16)}"
    end
  end

  def relative(pc) = pc + 2 + (@code[pc + 1] > 127 ? @code[pc + 1] - 256 : @code[pc + 1])

  # Where a jump goes: the one the program writes into, where it has written one.
  def target(state)
    return state.tick_fill if state.pc + 1 == @at_known[:tick_fill] && state.tick_fill

    word(state.pc + 1)
  end

  # Which of taken and not a condition can be.
  def taken(state, condition)
    return [true, false] if condition > 1 || state.zero.nil?

    [state.zero == (condition == 1)]
  end

  def jump(state, condition, size, cycles_taken, cycles_passed)
    to = size == 2 ? relative(state.pc) : target(state)
    ways = taken(state, condition)
    [*([[cycles_taken, state.with(pc: to)]] if ways.include?(true)),
     *([[cycles_passed, state.with(pc: state.pc + size)]] if ways.include?(false))]
  end

  # A tick looked for inside a chunk is passed over here: #chunk_tick counts it.
  def call_if(state, condition)
    to = word(state.pc + 1)
    passed = [10, state.with(pc: state.pc + 3)]
    return [passed] if to == @at_known[:chunk_tick]

    ways = taken(state, condition)
    [*([[17, state.with(pc: to, stack: [*state.stack, state.pc + 3])]] if ways.include?(true)),
     *([passed] if ways.include?(false))]
  end
end
