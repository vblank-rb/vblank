# frozen_string_literal: true

require "test_helper"
require "place_games"
require "sound_moments_game"

VBlank::IR::Backends.console_build(:PS1, title: "PS1") # loads the PlayStation's own files

# The assembler's instructions for the maths chip (PS1::GTE): their words, what it refuses, and a
# program run in Beetle that must give what the Ruby model gives for the same numbers.
class TestPS1GTEInstructions < Minitest::Test
  PS1 = VBlank::IR::Backends::PS1
  R3000 = PS1::R3000
  GTE = PS1::GTE

  # Each word as the MIPS encoding gives it (psx-spx, "CPU Specifications", "Opcode/Parameter
  # Encoding"): COP2's moves name the processor's register in bits 16-20 and the chip's in bits
  # 11-15.
  ENCODINGS = [
    [0x48880000, ->(a) { a.mtc2(:t0, :vxy0) }],
    [0x4808F800, ->(a) { a.mfc2(:t0, :lzcr) }],
    [0x48C8F800, ->(a) { a.ctc2(:t0, :flag) }],
    [0x4848F800, ->(a) { a.cfc2(:t0, :flag) }],
    [0xCBA10004, ->(a) { a.lwc2(:vz0, 4, :sp) }],
    [0xE90EFFF8, ->(a) { a.swc2(:sxy2, -8, :t0) }],
    [0x4A080001, ->(a) { a.gte(GTE.command_word(:rtps)) }]
  ].freeze

  private def words(asm) = asm.section.bytes.unpack("V*")

  def test_each_instruction_for_the_chip_is_the_word_the_processor_reads
    ENCODINGS.each do |expected, build|
      asm = R3000.new("one")
      build.call(asm)

      assert_equal [expected], words(asm), format("expected %08X", expected)
    end
  end

  private def refused(phrase)
    error = assert_raises(R3000::Error) do
      asm = R3000.new("refused")
      yield asm
    end

    assert_includes error.message, phrase
  end

  def test_a_register_moved_from_the_chip_cannot_be_read_by_the_next_instruction
    refused("has not arrived") { |a| a.mfc2(:t0, :mac0); a.addu(:t1, :t0, :zero) }
    refused("has not arrived") { |a| a.cfc2(:t0, :flag); a.sw(:t0, 0, :sp) }
    refused("has not arrived") { |a| a.mfc2(:t0, :mac0); a.bne(:t0, :zero, "there") }
    refused("has not arrived") { |a| a.mfc2(:t0, :mac0); a.jr(:t0) }

    asm = R3000.new("apart")
    asm.mfc2(:t0, :mac0)
    asm.nop
    asm.addu(:t1, :t0, :zero)

    assert_equal 3, words(asm).size
  end

  def test_a_move_from_the_chip_into_the_zero_register_holds_nothing_back
    asm = R3000.new("zero")
    asm.mfc2(:zero, :mac0)
    asm.addu(:t1, :zero, :zero)
    asm.mfc2(:zero, :mac0)
    asm.label("there")

    assert_equal 3, words(asm).size
  end

  # The code a label is jumped to from cannot be seen, so the next instruction is made late enough.
  def test_a_label_after_a_move_from_the_chip_comes_a_nop_later
    asm = R3000.new("label")
    asm.mfc2(:t0, :mac0)
    asm.label("there")
    asm.addu(:t1, :t0, :zero)

    assert_equal 3, words(asm).size
    assert_equal 0, words(asm)[1]
  end

  # psx-spx, "IRGB": IR3 can be read two instructions after it is written, IR1 and IR2 three.
  def test_a_colour_written_to_irgb_needs_three_instructions_before_it_is_used
    uses = [->(a) { a.gte(GTE.command_word(:nclip)) }, ->(a) { a.mfc2(:t1, :ir1) }, ->(a) { a.swc2(:ir2, 0, :sp) }]
    [->(a) { a.mtc2(:t0, :irgb) }, ->(a) { a.lwc2(:irgb, 0, :sp) }].product(uses).each do |write, use|
      refused("too soon") do |a|
        write.call(a)
        a.nop
        a.nop
        use.call(a)
      end

      asm = R3000.new("apart")
      write.call(asm)
      3.times { asm.nop }
      use.call(asm)

      assert_equal 5, words(asm).size
    end
  end

  # The processor waits for a command before it reads the chip or starts another command; psx-spx
  # says nothing of a register written while one runs, so a read has to come first.
  def test_a_register_cannot_be_written_while_a_command_may_still_run
    nclip = GTE.command_word(:nclip)
    [->(a) { a.mtc2(:t0, :sxy0) }, ->(a) { a.ctc2(:t0, :trx) }, ->(a) { a.lwc2(:vxy0, 0, :sp) }].each do |write|
      refused("still run") do |a|
        a.gte(nclip)
        a.nop
        a.nop
        write.call(a)
      end

      [->(a) { a.mfc2(:t1, :mac0) }, ->(a) { a.cfc2(:t1, :flag) }, ->(a) { a.swc2(:mac0, 0, :sp) }].each do |read|
        asm = R3000.new("read first")
        asm.gte(nclip)
        read.call(asm)
        write.call(asm)

        assert_equal 3, words(asm).size
      end
    end
  end

  def test_a_command_needs_two_instructions_after_a_register_is_written
    writes = [->(a) { a.mtc2(:t0, :vxy0) }, ->(a) { a.ctc2(:t0, :trx) }, ->(a) { a.lwc2(:vxy0, 0, :sp) }]
    writes.each do |write|
      refused("too soon") { |a| write.call(a); a.gte(GTE.command_word(:rtps)) }
      refused("too soon") do |a|
        write.call(a)
        a.nop
        a.gte(GTE.command_word(:rtps))
      end

      asm = R3000.new("apart")
      write.call(asm)
      asm.nop
      asm.nop
      asm.gte(GTE.command_word(:rtps))

      assert_equal 4, words(asm).size
    end
  end

  def test_a_register_cannot_be_read_back_as_soon_as_it_is_written
    [->(a) { a.mfc2(:t1, :vxy0) }, ->(a) { a.cfc2(:t1, :trx) }, ->(a) { a.swc2(:vxy0, 0, :sp) }].each do |read|
      refused("too soon") do |a|
        a.mtc2(:t0, :lzcs)
        read.call(a)
      end
    end
  end

  # An interrupt that lands on a command in a branch's slot would look the same as one on the
  # branch, and a write there could stand one instruction before a command where the branch goes.
  def test_the_chip_takes_no_command_and_no_write_in_a_delay_slot
    refused("delay slot") { |a| a.beq(:t0, :zero, "x") { a.gte(GTE.command_word(:nclip)) } }
    refused("delay slot") { |a| a.jr(:ra) { a.mtc2(:t0, :vxy0) } }
    refused("delay slot") { |a| a.jr(:ra) { a.mfc2(:t0, :mac0) } }
  end

  # Moved into the slot, the instruction before the branch would leave the branch one instruction
  # after the move, and reading the register's old value.
  def test_a_branch_keeps_the_instruction_that_stands_between_it_and_a_move_it_reads
    moves = [->(a) { a.mfc2(:t0, :mac1) }, ->(a) { a.cfc2(:t0, :flag) }]
    branches = [->(a) { a.bne(:t0, :zero, "taken") }, ->(a) { a.bltz(:t0, "taken") }, ->(a) { a.jr(:t0) },
                ->(a) { a.jalr(:t0) }]
    moves.product(branches).each do |move, branch|
      asm = R3000.new("late")
      move.call(asm)
      asm.addiu(:t1, :t1, 1)
      branch.call(asm)

      assert_equal 4, words(asm).size
      assert_equal 0, words(asm).last
    end
  end

  # A branch with nothing for its slot takes the instruction before it, never one of the chip's.
  def test_a_branch_takes_none_of_the_chips_instructions_for_its_slot
    [->(a) { a.gte(GTE.command_word(:nclip)) }, ->(a) { a.mtc2(:t0, :vxy0) }, ->(a) { a.mfc2(:t1, :mac0) }].each do |instruction|
      asm = R3000.new("slot")
      instruction.call(asm)
      before = words(asm)
      asm.b("there")

      assert_equal before.first, words(asm).first
      assert_equal 0, words(asm).last
    end
  end
end

# The chip in Beetle against the model, over numbers drawn at random and picked at each limit: one
# program loads every register for a case, runs the case's command, and stores what is left.
class TestPS1GTEOnTheChip < Minitest::Test
  PS1 = VBlank::IR::Backends::PS1
  R3000 = PS1::R3000
  GTE = PS1::GTE
  HARDWARE = VBlank::Console::PS1Hardware

  # The registers each case writes, and those read back after its command.
  DATA_WRITTEN = %i[vxy0 vz0 vxy1 vz1 vxy2 vz2 rgbc otz ir0 ir1 ir2 ir3 sxy0 sxy1 sxy2 sz0 sz1 sz2 sz3
                    mac0 mac1 mac2 mac3].freeze
  CONTROL_WRITTEN = GTE::CONTROL_REGISTERS.keys - [:flag]
  DATA_READ = (DATA_WRITTEN + %i[sxyp]).freeze
  READ = (DATA_READ + %i[flag]).freeze

  CASE_WORDS = 1 + DATA_WRITTEN.size + CONTROL_WRITTEN.size # the command's routine first
  RESULTS = 0x8010_0000
  DONE = 0x801E_0000

  WORDS = ([[:rtps, {}], [:rtps, { lm: true }], [:rtps, { sf: false }], [:rtpt, {}], [:rtpt, { sf: false, lm: true }],
            [:nclip, {}], [:avsz3, {}], [:avsz4, {}]].map { |name, options| GTE.command_word(name, **options) } +
           GTE::MATRICES.product(GTE::VECTORS, GTE::TRANSLATIONS).each_with_index.map do |(matrix, vector, translation), i|
             GTE.command_word(:mvmva, matrix: matrix, vector: vector, translation: translation, sf: i.even?, lm: (i % 3).zero?)
           end).freeze

  EDGES16 = [0, 1, -1, 2, 0x7FFF, -0x8000, 0x7FFE, -0x7FFF, 0x1000, -0x1000, 0xFFF, 199, 200, 201].freeze
  EDGES32 = [0, 1, -1, 0x7FFF_FFFF, -0x8000_0000, 0x7FFF, -0x8000, 0x8000, -0x8001, 0xFFFF, 0x1_0000, 160 << 16].freeze

  # One case: a command and a word for every register it writes. Half are numbers a game would use
  # (a point in front of the viewer), half anything at all.
  def self.drawn(random, word)
    tame = random.rand < 0.5
    sixteen = lambda do
      next random.rand(-0x1000..0x1000) if tame

      random.rand < 0.4 ? EDGES16.sample(random: random) : random.rand(-0x8000..0x7FFF)
    end
    wide = lambda do
      next random.rand(-2000..4000) if tame

      random.rand < 0.4 ? EDGES32.sample(random: random) : random.rand(-0x8000_0000..0x7FFF_FFFF)
    end
    pair = -> { (sixteen.call & 0xFFFF) | ((sixteen.call & 0xFFFF) << 16) }
    values = DATA_WRITTEN.to_h do |name|
      [name, case name.to_s
             when /\Avxy|\Asxy/ then pair.call
             when /\Amac/, "rgbc" then wide.call
             else sixteen.call
             end]
    end
    CONTROL_WRITTEN.each do |name|
      values[name] = case name
                     when :trx, :try, :rbk, :gbk, :bbk, :rfc, :gfc, :bfc, :dqb then wide.call
                     when :trz then tame ? random.rand(0..4000) : wide.call
                     when :ofx, :ofy then tame ? random.rand(0..320) << 16 : wide.call
                     when :h then tame ? random.rand(100..400) : [0, 1, 0xFFFF, random.rand(0..0xFFFF)].sample(random: random)
                     when :rt33, :l33, :lb3, :dqa, :zsf3, :zsf4 then sixteen.call
                     else pair.call
                     end
    end
    [word, values]
  end

  # The cases worked by name: no depth, H at twice the depth and either side, a point behind, the
  # quotient held to its most, the reciprocal rounded up from a half, and a far colour cut to 32
  # bits.
  def self.picked
    straight = DATA_WRITTEN.to_h { |name| [name, 0] }.merge(CONTROL_WRITTEN.to_h { |name| [name, 0] })
    straight = straight.merge(rt11_12: 4096, rt22_23: 4096, rt33: 4096, ofx: 160 << 16, ofy: 120 << 16, h: 200)
    rtps = GTE.command_word(:rtps)
    far_color = GTE.command_word(:mvmva, translation: :far_color, sf: false)
    [{ vz0: 0 }, { vz0: 99 }, { vz0: 100 }, { vz0: 101 }, { vz0: -5 }, { vxy0: 0xFFFF, vz0: 1000 },
     { trz: 0x1_0000 }, { vxy0: 2000, vz0: 200 }, { h: 0xFE3F, vz0: 0x7F20 },
     { h: 100, vz0: 65, vxy0: 100 }].map { |point| [rtps, straight.merge(point)] } +
      [[far_color, straight.merge(rfc: 0x10_0000)]]
  end

  def self.cases
    random = Random.new(20_261_227)
    picked + WORDS.flat_map { |word| Array.new(word & 0x3F == 0x12 ? 16 : 200) { drawn(random, word) } }
  end

  private def program(cases)
    asm = R3000.new("gte cases")
    asm.label("start")
    asm.lui(:t0, HARDWARE::SR_GTE_ON >> 16)
    asm.mtc0(:t0, R3000::COP0_STATUS)
    asm.la(:s0, "cases")
    asm.li(:s1, RESULTS)
    asm.li(:s2, cases.size)
    asm.label("case")
    DATA_WRITTEN.each_with_index do |name, i|
      asm.lw(:t0, (1 + i) * 4, :s0)
      asm.mtc2(:t0, name)
    end
    CONTROL_WRITTEN.each_with_index do |name, i|
      asm.lw(:t0, (1 + DATA_WRITTEN.size + i) * 4, :s0)
      asm.ctc2(:t0, name)
    end
    asm.lw(:t9, 0, :s0)
    asm.jalr(:t9)
    READ.each_with_index do |name, i|
      name == :flag ? asm.cfc2(:t1, name) : asm.mfc2(:t1, name)
      asm.nop
      asm.sw(:t1, i * 4, :s1)
    end
    asm.addiu(:s0, :s0, CASE_WORDS * 4)
    asm.addiu(:s1, :s1, READ.size * 4)
    asm.addiu(:s2, :s2, -1)
    asm.bne(:s2, :zero, "case")
    asm.li(:t0, DONE)
    asm.li(:t1, cases.size)
    asm.sw(:t1, 0, :t0)
    asm.label("stop")
    asm.b("stop")
    cases.map(&:first).uniq.each do |word|
      asm.label("command #{word}")
      asm.gte(word)
      asm.jr(:ra)
    end
    asm
  end

  # What the model leaves in each register the program reads, for one case.
  private def modelled(word, values)
    chip = GTE.new
    values.each { |name, value| chip.write(name, value) }
    chip.execute(word)
    READ.map { |name| chip.read(name) }
  end

  # The words Beetle's program stores, READ.size for each case.
  private def played(cases)
    asm = program(cases)
    asm.label("cases")
    cases.each do |word, values|
      asm.data_words("command #{word}", (DATA_WRITTEN + CONTROL_WRITTEN).map { |name| values.fetch(name) })
    end
    linked = PS1::Linker.new([asm.section]).link
    exe = VBlank::Cartridge::PS1EXE.new(linked.image, title: "GTE", entry: linked.address_of("start"),
                                                      load_at: PS1::Memory.new.program_at)
    path = File.join(Dir.mktmpdir("ps1-gte"), "gte.exe")
    exe.write(path)
    core = VBlank::Diagnostics::Emulator.open_ps1(path)
    begin
      600.times do
        core.run_frame
        break if core.ram_read32(DONE) == cases.size
      end
      assert_equal cases.size, core.ram_read32(DONE), "the program did not reach its end"
      core.ram_bytes(RESULTS, cases.size * READ.size * 4).unpack("V*").each_slice(READ.size).to_a
    ensure
      core.destroy
    end
  end

  def test_beetle_gives_what_the_model_gives
    cases = self.class.cases
    wrong = cases.zip(played(cases)).filter_map do |(word, values), chip|
      model = modelled(word, values)
      next if model == chip

      differing = READ.zip(model, chip).reject { |_, ours, its| ours == its }
      shown = differing.map { |name, ours, its| format("%s: model %08x, Beetle %08x", name, ours, its) }
      "command #{format('%08x', word)} on #{values.inspect}\n  #{shown.join("\n  ")}"
    end

    assert_empty wrong.first(3), "#{wrong.size} of #{cases.size} cases differ"
  end
end

# What a program that uses the maths chip does so the chip stays usable: every write of the status
# register keeps it on, and the interrupt's handler steps past a command it landed on.
class TestPS1GTEAroundTheProgram < Minitest::Test
  PS1 = VBlank::IR::Backends::PS1
  R3000 = PS1::R3000
  GTE = PS1::GTE
  HARDWARE = VBlank::Console::PS1Hardware

  TARGETS = 0x8010_0000

  # Words an interrupt can find at the address it stopped at, and whether the handler goes back past
  # them: only a command of the chip has run already.
  AT_THE_ADDRESS = {
    "a command that turns a point" => [GTE.command_word(:rtps), true],
    "a command with no fraction taken off" => [GTE.command_word(:nclip), true],
    "a command with its bit 24 set" => [0x4B00_0006, true],
    "a move to the chip" => [0x4888_0000, false],
    "a move from the chip" => [0x4808_F800, false],
    "a move to a control register" => [0x48C8_F800, false],
    "a load of a register of the chip" => [0xCBA1_0004, false],
    "a store of a register of the chip" => [0xE90E_FFF8, false],
    "an addition" => [0x0085_1021, false],
    "a branch" => [0x1000_FFFF, false],
    "a return from an exception" => [0x4200_0010, false]
  }.freeze

  private def played(asm, frames: 5)
    linked = PS1::Linker.new([asm.section]).link
    exe = VBlank::Cartridge::PS1EXE.new(linked.image, title: "STEP", entry: linked.address_of("start"),
                                                      load_at: PS1::Memory.new.program_at)
    path = File.join(Dir.mktmpdir("ps1-step"), "step.exe")
    exe.write(path)
    core = VBlank::Diagnostics::Emulator.open_ps1(path)
    begin
      frames.times { core.run_frame }
      yield core, linked
    ensure
      core.destroy
    end
  end

  def test_the_handler_goes_back_past_a_command_of_the_chip_and_nothing_else
    asm = R3000.new("step")
    asm.label("start")
    asm.mtc0(:zero, R3000::COP0_STATUS)
    asm.li(:s0, TARGETS)
    AT_THE_ADDRESS.each_key.with_index do |_, i|
      asm.la(:k0, "word #{i}")
      PS1::Runtime::Frame.emit_step_past_gte_command(asm, :t0)
      asm.sw(:k0, i * 4, :s0)
    end
    asm.label("stop")
    asm.b("stop")
    AT_THE_ADDRESS.values.each_with_index do |(word, _), i|
      asm.label("word #{i}")
      asm.data_words(word)
    end

    played(asm) do |core, linked|
      AT_THE_ADDRESS.each_with_index do |(what, (_, stepped)), i|
        address = linked.address_of("word #{i}")

        assert_equal address + (stepped ? 4 : 0), core.ram_read32(TARGETS + (i * 4)), what
      end
    end
  end

  # A game with all that writes the status register: setting up counted, a sound driver on its
  # timer, and a place.
  private def game_with_a_place
    builder = VBlank::Builder.new(options: VBlank::Cartridge::Options.new(console: :ps1))
    tune = SoundMomentsGame.tune
    chime = SoundMomentsGame.chime
    builder.instance_eval do
      screen :bitmap, tear_free: true
      image :tile, width: 8, height: 8, data: PlaceGames::TILE
      place(:wall) do
        face point(-1.0, 1.0, 2.0), point(1.0, 1.0, 2.0), point(1.0, -1.0, 2.0), point(-1.0, -1.0, 2.0),
             picture: :tile, on_picture: [[0, 0], [8, 0], [8, 8], [0, 8]]
      end
      eye = viewer :eye, at: [0.0, 0.0, 0.0], facing: { right: [1, 0, 0], up: [0, 1, 0], ahead: [0, 0, 1] }
      sound_driver(interrupts_per_second: SoundMomentsGame::WAKES)
      effects = sound_effects :sfx, { chime: chime }
      tunes = songs :music, [tune]
      seen = 0
      game_loop do
        clear_screen :black
        draw_place :wall, seen_by: eye
        tunes.play 0
        effects.play :chime
        seen = frames_since_power_on
      end
    end
    builder.finalize_program
    builder.program
  end

  # The registers each write of the status register takes its value from, and what last filled each:
  # the chip's bit set by LUI, or the whole of a value read back from the register.
  private def writes_of_status(exe)
    words = exe.bytes.byteslice(VBlank::Cartridge::PS1EXE::HEADER_SIZE..).unpack("V*")
    words.each_index.select { |at| (words[at] & 0xFFE0_FFFF) == 0x4080_6000 }.map do |at|
      register = (words[at] >> 16) & 31
      [at, register != 0 && filled_with_the_chip_on?(words, at, register)]
    end
  end

  private def filled_with_the_chip_on?(words, at, register)
    (at - 1).downto(0) do |earlier|
      word = words[earlier]
      opcode = word >> 26
      target = (word >> 16) & 31
      return word.anybits?(0x4000) if opcode == 0x0F && target == register
      return true if (word & 0xFFE0_FFFF) == 0x4000_6000 && target == register
      next if opcode == 0x0D && target == register # ORI, adding the low half to what LUI put there
      return false if [0x08, 0x09, 0x20, 0x21, 0x23, 0x24, 0x25].include?(opcode) && target == register
      return false if opcode.zero? && ((word >> 11) & 31) == register
    end
    false
  end

  # How many times the handler's step past a command stands in a program's code.
  private def steps_past_a_command(exe)
    asm = R3000.new("step")
    PS1::Runtime::Frame.emit_step_past_gte_command(asm, :t0)
    step = asm.section.bytes.unpack("V*")
    exe.bytes.byteslice(VBlank::Cartridge::PS1EXE::HEADER_SIZE..).unpack("V*").each_cons(step.size).count(step)
  end

  # Both of them: the whole handler, and the one that only counts while setting up runs.
  def test_a_program_that_draws_a_place_has_the_step_in_both_its_handlers
    exe = PS1.new.build(game_with_a_place, title: "STATUS")

    assert_equal 2, steps_past_a_command(exe)
  end

  def test_a_program_that_draws_no_place_is_spared_the_step_and_the_chip
    program = VBlank.game("FLAT", consoles: %i[ps1]) do
      passes = 0
      game_loop { passes += frames_since_power_on }
    end.program(console: :ps1)
    exe = PS1.new.build(program, title: "FLAT")

    assert_equal 0, steps_past_a_command(exe)
    assert writes_of_status(exe).none?(&:last), "a program with no place turns the chip on"
  end

  def test_every_write_of_the_status_register_keeps_the_chip_on
    exe = PS1.new.build(game_with_a_place, title: "STATUS")
    writes = writes_of_status(exe)

    assert_operator writes.size, :>, 8
    assert_empty writes.reject(&:last).map(&:first), "these words write the status register with the chip off"
  end
end
