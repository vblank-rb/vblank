# frozen_string_literal: true

require "test_helper"
require "stringio"
require "tmpdir"

# Which shape a `repeat` gets, and that both shapes count right.
#
# A loop has to keep two numbers: how many passes it has made and how many it will make. Kept
# in memory, every pass loads both, compares, loads the counter again, adds one and stores it
# back — sixteen instructions, twelve of them reaching memory. Kept in registers it is a
# compare, a branch, an add and a branch.
#
# Registers are only safe when nothing in the body can land on them, so the build looks at the
# body and decides. The author writes `repeat` either way.
#
# The first half of this file is about which shape a body earns. The second half is the half
# that matters: a loop that got the fast shape has to produce exactly what the slow one would,
# and that is asserted against the reference interpreter and against the console.
class TestLoopForm < Minitest::Test
  LoopForm = VBlank::IR::Backends::GBA::LoopForm
  Build = VBlank::IR::Build

  private def program_with(&block)
    b = VBlank::Builder.new
    b.instance_eval(&block)
    b.finalize_program
    b.program
  end

  # A cartridge for a program the block records on the builder it is given, by calling its
  # verbs. The loop tests below record statements by hand (b.record_statement) and keep bodies in a
  # table, which is the library's own code and no game's, so the block is not run as game code.
  private def rom_built_by_hand(name)
    b = VBlank::Builder.new
    yield b
    b.finalize_program
    assemble_rom(b.program, name: name)
  end

  # An `if` recorded step by step, as the compiler records one: +then_body+ runs when +test+ holds
  # and +else_body+ when it does not.
  private def branch_on(test, then_body, else_body = nil)
    if_node = test.open_branch
    then_body.call
    test.close_branch
    return unless else_body

    test.open_other_branch(if_node)
    else_body.call
    test.close_branch
  end

  private def shapes_of(&block)
    rom = VBlank.build("LOOPS", console: :gba, err: StringIO.new,
                                 out: StringIO.new, &block)
    [rom, rom.loop_shapes]
  end

  # --- which shape a body earns ---

  # Plain statements — arithmetic, list reads, a branch — leave the registers alone, and that
  # is what most loop bodies are.
  def test_a_plain_body_keeps_its_counter_in_a_register
    _, shapes = shapes_of do
      screen :bitmap
      xs = list :xs, capacity: 8
      8.times { |i| xs << i }
      total = 0
      b = self
      game_loop { b.repeat(8) { |i| total += xs[i] if xs[i] > 2 } }
    end

    assert_equal 1, shapes.length
    assert shapes.values.first.counter_held?, "nothing in that body can touch a register the loop needs"
  end

  # A call is the plainest reason it cannot: the routine may use any register it likes, and
  # this loop does not get to see inside it.
  def test_a_body_that_calls_keeps_the_registers_by_saving_them_around_the_call
    _, shapes = shapes_of do
      screen :bitmap
      moved = 0
      b = self
      func(:bump) { moved += 1 }
      game_loop { b.repeat(4) { b.call :bump } }
    end
    shape = shapes.values.first

    assert_equal :spilled, shape.shape, "one statement to save around is worth saving around"
    assert_equal 1, shape.spills
    assert_equal "the body calls :bump", shape.blocked_by, "and it says which call"
  end

  # ...but only while saving is the cheaper of the two. Each save costs, so a body with enough
  # of them to cost more than it saves goes through memory after all — the build works out
  # which side of that line the loop is on, and the author writes the same `repeat` either way.
  def test_a_body_with_too_much_to_save_around_goes_through_memory
    _, shapes = shapes_of do
      screen :bitmap
      moved = 0
      b = self
      func(:bump) { moved += 1 }
      game_loop { b.repeat(4) { 3.times { b.call :bump } } }
    end
    shape = shapes.values.first

    assert_equal :memory, shape.shape
    refute shape.counter_held?
    assert_equal "the body calls :bump", shape.blocked_by
  end

  # The other blockers, each for its own reason: a divide the game works out reaches the
  # console's own routine, and a drawn image clips each row in the high registers.
  def test_the_other_bodies_that_go_through_memory
    _, shapes = shapes_of do
      screen :bitmap
      image(:dot, "#" => :red, "." => :blue) { "#.\n.#" }
      n = 1
      d = 3
      out = 0
      bx = 8
      b = self
      game_loop do
        n += 1 if pressed(:a) # a write, so that n is a number the game keeps
        d += 1 if pressed(:a) # a write, so that d is a number the game keeps
        bx += 1 if pressed(:a) # a write, so that bx is a number the game keeps
        b.repeat(4) { out = n / d }
        b.repeat(4) { b.blit :dot, bx, 8 }
        b.repeat(4) { b.draw_number :n, 0, 40, :white }
      end
    end
    reasons = shapes.values.map(&:blocked_by)

    assert_includes reasons, "a divide the game works out"
    assert_includes reasons, "the body draws an image"
    assert_includes reasons, "the body draws a live number"
  end

  # ...and blocking a drawn image is LOAD-BEARING, not caution. The row clipper works in the
  # very registers a held loop counts in, so a loop that kept its counter around one would
  # count in a number the clipper had just overwritten and run away entirely.
  def test_a_loop_around_a_drawn_image_counts_right_on_the_console
    rom = VBlank.build("LOOPBLIT", console: :gba, code: "BLBL", maker: "01", err: StringIO.new, out: StringIO.new) do
      screen :bitmap
      image(:dot, "#" => :red, "." => :blue) { "#.\n.#" }
      bx = 2
      passes = 0
      b = self
      game_loop do
        bx += 1 if pressed(:a) # a write, so that bx is a number the game keeps
        passes = 0
        b.repeat(7) do
          b.blit :dot, bx, 60
          passes += 1
        end
      end
    end

    assert_equal 7, read_var(rom, :passes)
  end

  # ...and a live number is the same shape: the shared glyph routine it calls (see
  # Drawing#emit_digit_routines) holds its own x/y/color in the very registers a held loop
  # counts in, so a loop drawing one inside itself has to give the registers up too.
  def test_a_loop_around_a_live_number_counts_right_on_the_console
    rom = VBlank.build("LOOPDGT", console: :gba, code: "BLDG", maker: "01", err: StringIO.new, out: StringIO.new) do
      screen :bitmap
      n = 4
      passes = 0
      b = self
      game_loop do
        n += 1 if pressed(:a) # a write, so that n is a number the game keeps
        passes = 0
        b.repeat(7) do
          b.draw_number :n, 0, 40, :white
          passes += 1
        end
      end
    end

    assert_equal 7, read_var(rom, :passes)
  end

  # ...and a background painted on a screen with no tile layers is stamped picture by picture
  # through the same routine a blit calls.
  def test_a_loop_around_a_painted_background_counts_right_on_the_console
    rom = VBlank.build("LOOPBG", console: :gba, code: "BLBG", maker: "01", err: StringIO.new, out: StringIO.new) do
      screen :bitmap, tear_free: true
      image(:dot, "#" => :red, "." => :blue) { "#.\n.#" }
      tiles :set, "#" => :dot
      passes = 0
      b = self
      game_loop do
        passes = 0
        b.repeat(7) do
          b.background :board, tiles: :set, map: ["##"]
          passes += 1
        end
      end
    end

    assert_equal 7, read_var(rom, :passes)
  end

  # A blocker hidden down a branch still blocks. The body of a loop is a tree, and a call can
  # sit anywhere in it — under an `if`, or under its `else`, which an IR node keeps somewhere
  # different from the rest of its body. Missing one is not a wrong price, it is a wrong
  # answer: the call would land on the register the loop is counting in.
  def test_a_blocker_buried_in_a_branch_is_still_found
    _, shapes = shapes_of do
      screen :bitmap
      n = 0
      b = self
      func(:bump) { n += 1 }
      game_loop do
        b.repeat(4) { |i| if i > 2 then n += 1 else b.call :bump end }
      end
    end
    shape = shapes.values.first

    refute_equal :registers, shape.shape,
                 "the call is in the else branch, and it still owns the registers while it runs"
    assert_equal :spilled, shape.shape, "so the pair is saved around the branch holding it"
    assert_equal "the body calls :bump", shape.blocked_by
  end

  # ...and the console proves what missing one costs. A loop down the else branch is the
  # sharpest case, because a loop is the one thing that certainly does take those registers:
  # the inner one would count in the outer one's counter, and the outer would never reach four.
  def test_a_loop_down_an_else_branch_counts_right_on_the_console
    rom = VBlank.build("LOOPELSE", console: :gba, code: "BLEL", maker: "01", err: StringIO.new, out: StringIO.new) do
      screen :bitmap
      total = 0
      b = self
      game_loop do
        total = 0
        b.repeat(4) { |i| if i > 1 then total += 100 else b.repeat(3) { total += 1 } end }
      end
    end

    assert_equal 206, read_var(rom, :total), "i of 0 and 1 add three each, i of 2 and 3 add a hundred"
  end

  # The escape hatch is instructions the author wrote, which may use any register — so a loop
  # around one keeps its counter where nothing can reach it.
  def test_a_body_holding_raw_instructions_goes_through_memory
    node = VBlank::IR::Build.repeat(VBlank::IR::Build.int(4), :i, VBlank::IR::Build.raw(""))

    refute LoopForm.counter_in_registers?(node)
  end

  # The invariant the whole thing rests on: every statement kind not named as a blocker really
  # does leave the two registers alone. The blocker list is a claim about the rest of the
  # lowering, and a claim like that rots the moment someone emits a new statement that happens
  # to work in a high register — the loop around it would then count in a register somebody
  # else is using, and nothing would say so.
  #
  # So each kind is run inside a held loop that counts its own passes. A statement that landed
  # on the counter would leave a tally that is not seven. One ROM holds all of them, so the
  # sweep is a single boot however many kinds it grows to.
  SWEEP_PASSES = 7

  def test_no_other_statement_kind_lands_on_the_registers_a_held_loop_uses
    kinds = nil
    rom = rom_built_by_hand("LOOPSWEEP") do |b|
      b.screen :bitmap
      b.enable_sound
      b.define_sound :hit, frequency: 400, duty: :quarter, decay: :fast
      xs = b.list :xs, capacity: 8
      8.times { |i| xs << (i + 1) }
      curve = b.table :curve, (0...8).map { |i| i * 3 }
      # `var`: the statements below are built by writing through the handles.
      n = b.var :n, 5
      other = b.var :other, 2

      bodies = {
        set: ->(_i) { n.write_value 3 },
        add: ->(_i) { n.write_increase 1 },
        sub: ->(_i) { n.write_decrease 1 },
        copy: ->(_i) { b.copy_variable! :n, :other },
        clamp: ->(_i) { b.clamp_variable!(:n, 0, 9) },
        branch: ->(_i) { branch_on(n > 2, -> { n.write_value 1 }, -> { n.write_value 8 }) },
        multiply: ->(_i) { n.write_value(other * 3) },
        divide_by_a_fixed_number: ->(_i) { n.write_value(other / 3) },
        divide_by_a_power_of_two: ->(_i) { n.write_value(other / 4) },
        list_read: ->(i) { n.write_value(xs[i]) },
        list_write: ->(i) { xs[i] = 2 },
        list_fill: ->(_i) { b.record_statement(VBlank::IR::Build.list_fill(:xs, from: 1, count: 5, value: 2)) },
        table_read: ->(i) { n.write_value(curve[i]) },
        pixel: ->(_i) { b.pixel 4, 4, :red },
        fill_rect: ->(_i) { b.fill_rect 0, 0, 2, 2, :blue },
        draw_rect_at: ->(_i) { b.draw_rect_at other, 20, 4, 4, :green },
        random: ->(_i) { b.roll :n, 1..6 },
        beep: ->(_i) { b.beep :hit },
      }
      kinds = bodies.keys

      counts = kinds.to_h { |kind| [kind, b.var(:"count_#{kind}", 0)] }
      b.game_loop do
        bodies.each do |kind, body|
          count = counts[kind]
          count.write_value 0
          # The loop runs the statement and counts its own pass. A statement that landed on the
          # counter leaves this reading something other than SWEEP_PASSES.
          b.repeat(SWEEP_PASSES) do |i|
            body.call(i)
            count.write_increase 1
          end
        end
      end
    end

    # Every loop in the sweep must have taken the fast shape, or it proves nothing about it.
    through_memory = rom.loop_shapes.reject { |_, shape| shape.counter_held? }
    assert_empty through_memory.transform_values(&:blocked_by),
                 "a body in this sweep is a blocker — either it belongs in the blocked list, or " \
                 "the sweep needs a different statement to stand for that kind"

    wrong = kinds.reject { |kind| read_var(rom, :"count_#{kind}") == SWEEP_PASSES }
    assert_empty wrong, "these statement kinds left the loop around them counting wrong"
  end

  # The same kind of claim for the registers a held loop keeps its stepped numbers in
  # (LoopForm::STEP_REGISTERS): every kind LoopForm::KEEPS_STEP_REGISTERS names leaves them alone.
  # Each body is a held loop alone in a routine of its own, and the routine's instructions are
  # read for any that writes r4 to r8 or reaches other code (a write of the link register). A
  # rectangle drawn at a place the game works out, which keeps its corners in r4 to r7, is read
  # too, to show the reading finds one. No body multiplies the count, so no loop here keeps a
  # number of its own in them.
  def test_the_kinds_that_keep_step_registers_write_none_of_them
    bodies = step_sweep_bodies
    rom = rom_built_by_hand("STEPSWEEP") do |b|
      b.screen :bitmap
      xs = b.list :xs, capacity: 8
      bytes = b.list :bytes, capacity: 8, width: :byte
      8.times { |i| xs << (i + 1) }
      8.times { |i| bytes << i }
      curve = b.table :curve, (0...8).map { |i| i * 3 }
      # `var`: the statements below are built by writing through the handles.
      n = b.var :n, 5
      other = b.var :other, 2
      made = {
        set: ->(_i) { n.write_value 3 },
        add: ->(_i) { n.write_increase 1 },
        sub: ->(_i) { n.write_decrease 1 },
        copy: ->(_i) { b.copy_variable! :n, :other },
        clamp: ->(_i) { b.clamp_variable!(:n, 0, 9) },
        branch: ->(_i) { branch_on(n > 2, -> { n.write_value 1 }, -> { n.write_value 8 }) },
        arithmetic: ->(i) { n.write_value(((other * 3) + (n * 5) - (n * other)) ^ (i << 2)) },
        bits: ->(i) { n.write_value(~other & ((i | 3) >> 1)) },
        negative: ->(_i) { n.write_value(-other) },
        divides: ->(i) { n.write_value((other / 4) + (i % 8) + (other / 3) + (n % 5)) },
        list_read: ->(i) { n.write_value(xs[i] + bytes[i]) },
        list_write: ->(i) { xs[i] = 2; bytes[i] = n },
        table_read: ->(i) { n.write_value(curve[i]) },
        jumps: ->(i) { branch_on(i == 2, -> { b.record_statement(Build.next_repeat) }); branch_on(n > 50, -> { b.record_statement(Build.break_repeat) }); n.write_increase 1 },
        draw_rect_at: ->(_i) { b.draw_rect_at other, 20, 4, 4, :green },
      }
      made.each_key { |kind| b.func(:"body_#{kind}") { b.repeat(7) { |i| made[kind].call(i) } } }
      b.game_loop { made.each_key { |kind| b.call :"body_#{kind}" } }
    end
    program = rom.built.source_program
    backend = GBA.new
    code = backend.lower(program)
    loops = program.walk.select { |node| node.kind == :func && node.name.start_with?("body_") }
                   .to_h { |func| [func.name.to_s.delete_prefix("body_").to_sym, func.children.find { |each| each.kind == :repeat }] }

    assert_equal bodies, loops.keys
    kept = loops.select { |_, loop| LoopForm.keeps_step_registers?(loop) }.keys
    assert_equal bodies - [:draw_rect_at], kept, "every body but the rectangle is made of kinds that keep them"
    covered = loops.values.flat_map { |loop| loop.children.flat_map { |statement| statement.walk.map(&:kind) } }.uniq
    assert_empty LoopForm::KEEPS_STEP_REGISTERS - covered, "a kind said to keep the step registers that no body here holds"

    touching = bodies.select do |kind|
      span = backend.func_ranges.fetch(:"body_#{kind}")
      table = backend.number_tables[:"body_#{kind}"]
      instructions = table ? (span.begin...table.begin) : span
      instructions.step(4).any? { |at| touches_step_registers?(code.byteslice(at, 4).unpack1("V")) }
    end
    assert_equal [:draw_rect_at], touching
  end

  private def step_sweep_bodies
    %i[set add sub copy clamp branch arithmetic bits negative divides
       list_read list_write table_read jumps draw_rect_at]
  end

  # Whether one ARM instruction writes r4 to r8 or the link register, as a call does (GBATEK,
  # "ARM Instruction Summary"): a branch with link or a software interrupt, a multiply's
  # destination, a load's register or a write-back base, a block load's list, or a data
  # processing destination other than a compare's.
  private def touches_step_registers?(word)
    written =
      if (word & 0x0F000000) == 0x0B000000 || (word & 0x0F000000) == 0x0F000000 then [14]
      elsif (word & 0x0FFFFFF0) == 0x012FFF10 || (word & 0x0E000000) == 0x0A000000 then []
      elsif (word & 0x0FC000F0) == 0x00000090 then [(word >> 16) & 0xF]
      elsif (word & 0x0F8000F0) == 0x00800090 then [(word >> 16) & 0xF, (word >> 12) & 0xF]
      elsif ((word & 0x0E000090) == 0x00000090 && (word & 0x60) != 0) || (word & 0x0C000000) == 0x04000000
        transferred_registers(word)
      elsif (word & 0x0E000000) == 0x08000000
        (word[20] == 1 ? (0..15).select { |reg| word[reg] == 1 } : []) + (word[21] == 1 ? [(word >> 16) & 0xF] : [])
      elsif (word & 0x0C000000).zero?
        (8..11).cover?((word >> 21) & 0xF) && word[20] == 1 ? [] : [(word >> 12) & 0xF]
      else [14]
      end
    written.any? { |reg| LoopForm::STEP_REGISTERS.include?(reg) || reg == 14 }
  end

  # A single load or store: its register when it loads, and its base when the base is written back.
  private def transferred_registers(word)
    (word[20] == 1 ? [(word >> 12) & 0xF] : []) + (word[24].zero? || word[21] == 1 ? [(word >> 16) & 0xF] : [])
  end

  # --- and both shapes count right, which is the half that matters ---

  # The same program either way: one loop the build can hold, one it cannot, both summing a
  # list. The reference interpreter says what the answers are; the lowering has to agree.
  def test_a_held_loop_counts_exactly_what_a_memory_loop_would
    program = program_with do
      screen :bitmap
      xs = list :xs, capacity: 8
      8.times { |i| xs << (i + 1) }
      held_total = 0
      memory_total = 0
      b = self
      func(:add_one) { memory_total += 1 }
      game_loop do
        b.repeat(8) { |i| held_total += xs[i] } # plain body — in registers
        b.repeat(5) { b.call :add_one }          # calls out — through memory
        b.halt
      end
    end

    run = Reference.new.run(program)
    assert_equal 36, run[:held_total], "1 through 8 summed, by the loop that kept its counter"
    assert_equal 5, run[:memory_total]
  end

  # ...and the console agrees, which is the only place a clobbered register would show. Read
  # back out of memory rather than off the screen: the number is the answer here.
  def test_the_console_agrees_about_both_shapes
    rom = VBlank.build("LOOPSUM", console: :gba, code: "BLSM", maker: "01", err: StringIO.new, out: StringIO.new) do
      screen :bitmap
      xs = list :xs, capacity: 8
      8.times { |i| xs << (i + 1) }
      held_total = 0
      memory_total = 0
      b = self
      func(:add_one) { memory_total += 1 }
      game_loop do
        held_total = 0
        memory_total = 0
        b.repeat(8) { |i| held_total += xs[i] }
        b.repeat(5) { b.call :add_one }
      end
    end

    assert_equal 36, read_var(rom, :held_total)
    assert_equal 5, read_var(rom, :memory_total)
  end

  # A loop nested inside another still counts right, which is the case where the outer loop
  # cannot hold its counter and the inner one can.
  def test_a_nested_loop_counts_right_on_the_console
    rom = VBlank.build("LOOPNEST", console: :gba, code: "BLNS", maker: "01", err: StringIO.new, out: StringIO.new) do
      screen :bitmap
      total = 0
      b = self
      game_loop do
        total = 0
        b.repeat(4) { b.repeat(5) { total += 1 } }
      end
    end

    assert_equal 20, read_var(rom, :total)
  end

  # The read the saving exists for. A spilled loop lends its counter register out for the
  # length of one statement, so a body that reads the loop's index inside that statement
  # cannot read it from the register — the count is written out to its variable first and the
  # read comes from there. Get it wrong and the index reads as whatever the borrower left in
  # the register, which is a wrong answer rather than a slow one.
  def test_a_spilled_loop_reads_its_index_inside_the_saved_statement
    rom = VBlank.build("LOOPIDX", console: :gba, code: "BLIX", maker: "01", err: StringIO.new, out: StringIO.new) do
      screen :bitmap
      seen = 0
      hits = 0
      b = self
      func(:bump) { hits += 1 }
      game_loop do
        seen = 0
        hits = 0
        b.repeat(10) do |i|
          if i > 5
            seen += i     # read while the register is lent out
            b.call :bump
            seen += i     # and again before it comes back
          end
        end
      end
    end

    assert_equal :spilled, rom.loop_shapes.values.first.shape
    assert_equal 4, read_var(rom, :hits), "the loop still runs its ten passes"
    assert_equal 60, read_var(rom, :seen), "6+7+8+9, read twice a pass"
    assert_equal 60, VBlank::IR::Backends::Reference.new.run(rom.source_program)[:seen],
                 "and the interpreter says the same"
  end

  # A `break` or `next` out of the statement a spilled loop saves its registers around takes them
  # off the stack before it jumps. Left there, the loop would count on in whatever the call left in
  # the registers, and the stack would grow by two words a jump.
  def test_a_jump_out_of_a_saved_statement_takes_the_saved_registers_back
    rom = VBlank.build("LOOPJUMP", console: :gba, err: StringIO.new, out: StringIO.new) do
      screen :bitmap
      turns = 10
      hits = 0
      seen = 0
      b = self
      func(:bump) { hits += 1 }
      game_loop do
        turns += 1 if pressed(:a) # a write, so that turns is a number the game keeps
        hits = 0
        seen = 0
        turns.times do |i|
          if i == 2 || i > 6
            b.call :bump
            next if i == 2

            break
          end
          seen += i
        end
      end
    end

    assert_equal :spilled, rom.loop_shapes.values.first.shape
    assert_equal 2, read_var(rom, :hits), "a call on the turn that went on and on the turn that left"
    assert_equal 19, read_var(rom, :seen), "0+1+3+4+5+6: turn 2 went on to the next, turn 7 left"
    assert_equal 19, VBlank::IR::Backends::Reference.new.run(rom.source_program)[:seen]
  end

  # ...and a `break` out of a loop holding its count in registers writes the count back on the way.
  def test_a_break_out_of_a_held_loop_leaves_its_index_at_the_turn_it_left_on
    rom = VBlank.build("LOOPLEFT", console: :gba, err: StringIO.new, out: StringIO.new) do
      screen :bitmap
      turns = 10
      seen = 0
      at = 0
      game_loop do
        turns += 1 if pressed(:a) # a write, so that turns is a number the game keeps
        seen = 0
        turns.times do |i|
          at = i
          break if i == 3

          seen += i
        end
      end
    end

    assert_equal :registers, rom.loop_shapes.values.first.shape
    assert_equal 3, read_var(rom, :seen)
    assert_equal 3, read_var(rom, :at)
  end

  # The saving is really in the emitted code, both halves of it. A loop that reported the fast
  # shape without them would count in a register the call had already written. A loop that
  # reads its index counts up against a limit and saves both; one that does not counts down and
  # has only its counter to save.
  def test_a_spilled_loop_emits_the_save_and_the_restore
    rom = VBlank.build("LOOPSAVE", console: :gba, code: "BLSV", maker: "01", err: StringIO.new, out: StringIO.new) do
      screen :bitmap
      n = 0
      b = self
      func(:bump) { n += 1 }
      game_loop do
        b.repeat(4) do |i|
          n += i
          b.call :bump
        end
        b.repeat(4) { b.call :bump }
      end
    end
    pair = [LoopForm::COUNTER, LoopForm::LIMIT]

    assert_includes rom.buffer, VBlank::IR::Backends::GBA::ASM.push(*pair), "the pair is saved"
    assert_includes rom.buffer, VBlank::IR::Backends::GBA::ASM.pop(*pair), "and put back"
    assert_includes rom.buffer, VBlank::IR::Backends::GBA::ASM.push(LoopForm::COUNTER), "the counter alone is saved"
    assert_includes rom.buffer, VBlank::IR::Backends::GBA::ASM.pop(LoopForm::COUNTER), "and put back"
  end

  # A timer's handler runs from the interrupt, which can land anywhere in the loop. A count held
  # in a register would show the handler an `i` the loop has not written back, and the handler's
  # own write to `i` or `n` would be overwritten as the loop ends. So a counted while the handler
  # (or a routine it calls) names keeps its count in memory.
  private def counted_while_shape(handler: nil)
    rom = VBlank.build("WHILEIRQ", console: :gba, err: StringIO.new, out: StringIO.new) do
      screen :bitmap
      i = 0
      n = 6
      total = 0
      seen = 0
      func(:note_the_count) { seen = i }
      func(:cut_the_limit) { n = 3 }
      tick = timer :tick, per_second: 1000
      case handler
      when :reads then tick.on_tick { seen = i }
      when :reads_through_a_routine then tick.on_tick { call :note_the_count }
      when :writes_the_limit then tick.on_tick { n = 3 }
      when :writes_through_a_routine then tick.on_tick { call :cut_the_limit }
      when :other then tick.on_tick { seen += 1 }
      end
      game_loop do
        i = 0
        total = 0
        while i < n
          total += i
          i += 1
        end
      end
    end
    rom.loop_shapes.values.first.shape
  end

  def test_a_counted_while_no_timer_handler_names_keeps_its_count_in_a_register
    assert_equal :registers, counted_while_shape
    assert_equal :registers, counted_while_shape(handler: :other)
  end

  def test_a_counted_while_a_timer_handler_reads_or_writes_keeps_its_count_in_memory
    %i[reads reads_through_a_routine writes_the_limit writes_through_a_routine].each do |handler|
      assert_equal :memory, counted_while_shape(handler: handler), "a handler that #{handler.to_s.tr('_', ' ')}"
    end
  end

  # --- what a pass of the loop itself costs ---
  #
  # A body that never reads its index does not care which way the count runs, and counting
  # DOWN is cheaper: taking one off a number already says whether it reached nought, so the
  # test at the end of the pass is the subtract and a branch. Counting up has to compare against
  # the limit as an instruction of its own.
  #
  # Measured on the console, as the instructions a loop of PASSES runs beyond the same body
  # written out PASSES times with no loop at all — so what is left is the loop and nothing else.
  PASSES = 200

  # The third instruction is not the counting: the top of a pass can be reached from two places,
  # so the body finds the base of the variable memory again there, where written out in a row it
  # would still be sitting in its register from the statement before.
  def test_a_held_pass_that_ignores_its_index_is_a_subtract_and_a_branch
    overhead = loop_overhead { |_index| [Build.add(:n, 1)] }

    assert_equal 3, overhead
  end

  # The same count down in a loop that lends its registers out around a call. The index is
  # not read, so nothing has to be written out to its variable before the call — the bracket is
  # the save and the restore.
  def test_a_spilled_pass_that_ignores_its_index_is_the_save_the_restore_and_the_count
    overhead = loop_overhead { |_index| [Build.call(:bump)] }

    assert_equal 4, overhead
  end

  # Through memory, the count is kept in the index's own variable, so there is no limit to
  # load: load it, take one off, store it back, and branch while it is not yet nought. The load
  # is two instructions, because the calls in the body have left the base of the variable
  # memory somewhere else by then.
  def test_a_pass_through_memory_that_ignores_its_index_loads_takes_one_off_and_stores
    overhead = loop_overhead { |_index| Array.new(3) { Build.call(:bump) } }

    assert_equal 5, overhead
  end

  # A body that reads its index has to be handed 0, 1, 2, so its loop counts up — but it can
  # still test at the end of a pass rather than the start. Tested first, a pass is a compare, a
  # branch out, the body, an add and a branch back; tested last it is the body, an add, a compare
  # and a branch back, which is one branch fewer. The fourth instruction is the body finding the
  # variable memory again, as above.
  #
  # Written out with no loop, the body reads an ordinary variable instead of the index, which is
  # the same one instruction as reading the index out of its register.
  def test_a_held_pass_that_reads_its_index_is_an_add_a_compare_and_a_branch
    overhead = loop_overhead { |index| [Build.set(:n, index)] }

    assert_equal 4, overhead
  end

  # A body reading its index times a number the processor cannot multiply by in one instruction,
  # `i * 12 + 3`, would load the twelve and multiply every pass. The loop keeps i * 12 in a
  # register of its own instead, adding twelve as each pass ends, so the read is one ADD of the
  # three (or 15, 27, 39: a turn runs four copies of the body, LoopForm.unrolled_copies). Written
  # out, the stand-in variable is loaded, the twelve loaded, multiplied and added to: four
  # instructions where the loop's read is one. A turn's add of 48, its add, compare and branch,
  # and the first copy finding the variable memory again are five shared by four passes, so a
  # pass is a quarter of five less three: -1.75. One copy a turn it was two more than written
  # out, and multiplying from the count four.
  def test_a_held_pass_that_reads_its_index_times_twelve_adds_twelve_as_it_ends
    overhead = loop_overhead { |index| [Build.set(:n, Build.binop(:+, Build.binop(:*, index, Build.int(12)), Build.int(3)))] }

    assert_in_delta(-1.75, overhead)
  end

  # ...and what such a loop works out is what the interpreter works out: two numbers stepped in
  # registers of their own, one of them read twice a pass, falling and rising, read under a test
  # and past a `next`, and the loop's count written back as it ends.
  def test_numbers_stepped_in_registers_read_what_the_count_would_give
    rom = VBlank.build("LOOPSTEPS", console: :gba, err: StringIO.new, out: StringIO.new) do
      screen :bitmap
      rising = 0
      falling = 0
      twice = 0
      last = 0
      game_loop do
        rising = 0
        falling = 0
        twice = 0
        repeat(10) do |i|
          rising += (i * 12) + 3
          next if i == 4

          falling += 1000 + (i * -7)
          twice += (i * 12) - (i * -7) if i > 2
          last = i
        end
      end
    end

    assert_equal (0...10).sum { |i| (i * 12) + 3 }, read_var(rom, :rising)
    assert_equal (0...10).reject { |i| i == 4 }.sum { |i| 1000 - (i * 7) }, read_var(rom, :falling)
    assert_equal (3...10).reject { |i| i == 4 }.sum { |i| i * 19 }, read_var(rom, :twice)
    assert_equal 9, read_var(rom, :last)
  end

  # A held loop of a count written in the program runs four copies of its body a turn, each
  # reading the count a round further on, and the two rounds past the last whole turn of ten after
  # it. Every way a body reads its count reads what that round's count gives: alone, plus and
  # less a number, a number less it, times a number, and as a list's index; and the count is ten
  # once the loop is done.
  def test_a_loop_run_four_rounds_a_turn_reads_each_rounds_count
    rom = VBlank.build("LOOPCOPIES", console: :gba, err: StringIO.new, out: StringIO.new) do
      screen :bitmap
      xs = list :xs, capacity: 10
      10.times { |i| xs << (i * i) }
      plain = 0
      shifted = 0
      falling = 0
      stepped = 0
      listed = 0
      after = 0
      b = self
      game_loop do
        plain = 0
        shifted = 0
        falling = 0
        stepped = 0
        listed = 0
        b.repeat(10) do |i|
          plain += i
          shifted += (i + 5) * (i - 1)
          falling += 1000 - i
          stepped += (i * 12) + 3 + (i * 6)
          listed += xs[i]
          after = i
        end
      end
    end

    assert_equal 45, read_var(rom, :plain)
    assert_equal (0...10).sum { |i| (i + 5) * (i - 1) }, read_var(rom, :shifted)
    assert_equal (0...10).sum { |i| 1000 - i }, read_var(rom, :falling)
    assert_equal (0...10).sum { |i| (i * 18) + 3 }, read_var(rom, :stepped)
    assert_equal (0...10).sum { |i| i * i }, read_var(rom, :listed)
    assert_equal 9, read_var(rom, :after)
  end

  # ...and the same around a call, where the index is also written out to its variable before
  # the call, and the pair saved and restored around it.
  def test_a_spilled_pass_that_reads_its_index_is_the_write_the_save_the_restore_and_the_count
    overhead = loop_overhead { |index| [Build.set(:n, index), Build.call(:bump)] }

    assert_equal 6, overhead
  end

  # Through memory, tested at the end, a pass loads the index, adds one, stores it, loads the
  # limit, compares and branches back. Tested first it loads the index twice — once to compare
  # and once to add — and spends a branch out and a branch back.
  def test_a_pass_through_memory_that_reads_its_index_loads_it_once
    overhead = loop_overhead { |index| [Build.set(:n, index), *Array.new(3) { Build.call(:bump) }] }

    assert_equal 7, overhead
  end

  # Where saving stops paying. Each statement saved around costs its own save and restore, and
  # through memory a pass costs the same however many calls the body makes — so there is a
  # number of calls past which memory is the cheaper shape, and the build has to pick the
  # cheaper of the two there, whether the loop reads its index or not. Three calls is past
  # any limit, so it stands for what memory costs.
  def test_a_loop_gets_whichever_shape_is_cheaper_for_the_calls_in_its_body
    [true, false].each do |reads|
      costs = (1..3).to_h do |calls|
        [calls, loop_overhead do |index|
          [*(Build.set(:n, index) if reads), *Array.new(calls) { Build.call(:bump) }]
        end]
      end

      assert_operator costs[1], :<, costs[3], "saving around one call beats memory (reads its index: #{reads})"
      assert_operator costs[2], :<=, costs[3], "two calls cost #{costs[2]} a pass where memory costs " \
                                               "#{costs[3]} (reads its index: #{reads})"
    end
  end

  # A count that runs no passes — nought, or below it — must still run none. A loop that tests
  # at the END of a pass has to make its first test before the first pass instead.
  def test_a_loop_counted_nought_or_below_runs_no_passes_on_the_console
    rom = VBlank.build("LOOPNONE", console: :gba, code: "BLNO", maker: "01", err: StringIO.new, out: StringIO.new) do
      screen :bitmap
      none = 0
      below = -3
      hit = 0
      passes = 0
      b = self
      func(:bump) { passes += 1 }
      game_loop do
        below += 1 if pressed(:a) # a write, so that below is a number the game keeps
        hit += 1 if pressed(:a) # a write, so that hit is a number the game keeps
        none += 1 if pressed(:a) # a write, so that none is a number the game keeps
        passes = 0
        [none, below].each do |count|
          b.repeat(count) { passes += 1 }                        # held
          b.repeat(count) { b.call :bump }                         # spilled
          b.repeat(count) { 3.times { b.call :bump } }             # through memory
          b.repeat(count, stop_when: hit == 1) { passes += 1 }   # stops early
          b.repeat(count) { |i| passes += i + 1 }                # ...and each reading its index
          b.repeat(count) do |i|
            passes += i + 1
            b.call :bump
          end
          b.repeat(count) do |i|
            passes += i + 1
            3.times { b.call :bump }
          end
          b.repeat(count, stop_when: hit == 1) { |i| passes += i + 1 }
        end
        b.repeat(3, stop_when: hit == 1) { passes += 100 }
      end
    end

    assert_equal 300, read_var(rom, :passes), "only the loop counted three ran, three times"
  end

  # A loop through memory that reads its index hands the body 0, 1, 2 and stops where it is
  # told, on the console as in the interpreter — once running its whole count, once stopped
  # partway by what the body read.
  def test_a_loop_through_memory_reads_its_index_and_stops_where_told
    rom = VBlank.build("LOOPMEMI", console: :gba, code: "BLMI", maker: "01", err: StringIO.new, out: StringIO.new) do
      screen :bitmap
      whole = 0
      stopped = 0
      calls = 0
      found = 0
      b = self
      func(:bump) { calls += 1 }
      game_loop do
        whole = 0
        stopped = 0
        found = 0
        b.repeat(5) do |i|
          whole += i * 10 + 1
          2.times { b.call :bump }
        end
        b.repeat(9, stop_when: found == 1) do |i|
          stopped += i * 10 + 1
          found = 1 if i == 3
          2.times { b.call :bump }
        end
      end
    end
    reference = VBlank::IR::Backends::Reference.new.run(rom.source_program)

    assert(rom.loop_shapes.values.none?(&:counter_held?), "both loops go through memory")
    assert_equal 105, reference[:whole], "passes 0 to 4, each adding ten times its number and one"
    assert_equal 64, reference[:stopped], "passes 0 to 3, and the stop is seen before pass 4"
    assert_equal 105, read_var(rom, :whole)
    assert_equal 64, read_var(rom, :stopped)
  end

  # A body that never mentions its index can still have it read: a routine declared inside the
  # block captures it, and the call to that routine is all the body says. Counting that loop
  # down would hand the routine the passes left instead of the pass it is on.
  def test_an_index_read_only_by_a_routine_the_body_calls_still_counts_up
    rom = VBlank.build("LOOPCAPT", console: :gba, err: StringIO.new, out: StringIO.new) do
      screen :bitmap
      seen = 0
      b = self
      game_loop do
        seen = 0
        b.repeat(4) do |i|
          b.func(:look) { seen += i * 10 + 1 }
          b.call :look
        end
      end
    end

    assert_equal 64, VBlank::IR::Backends::Reference.new.run(rom.source_program)[:seen],
                 "passes 0 to 3, each adding ten times its number and one"
    assert_equal 64, read_var(rom, :seen)
  end

  # A `while` with nothing in its body has no last line adding one, so it is no counted while
  # (LoopForm#counted_while): it is the loop that waits on something the console changes,
  # `nil while read_scanline < 160`, and it is lowered as any other repeat. Here its test is
  # false from the start, so the game goes past it every pass.
  def test_a_while_with_nothing_in_its_body_goes_on_past_it
    rom = VBlank.build("LOOPNONE", console: :gba, err: StringIO.new, out: StringIO.new) do
      screen :bitmap
      n = 5
      passes = 0
      game_loop do
        n += 1 if pressed(:a) # a write, so that n is a number the game keeps
        nil while n < 3
        passes += 1
      end
    end

    assert_operator read_var(rom, :passes), :>, 0
  end

  # The instructions a pass of the loop runs beyond its body. Each form is measured at PASSES
  # and at twice that, so what either spends once — setting the loop up, or the first statement
  # finding the variables — cancels out of the difference. The body is given the loop's index,
  # or with no loop an ordinary variable, and returns the statements it is made of.
  private def loop_overhead(&body)
    looped = [PASSES, PASSES * 2].map do |passes|
      instructions_a_frame(pass_rom("LOOPED", Build.repeat(passes, :i, *body.call(Build.var_ref(:i)))))
    end
    # Written out, a pass a time, with no loop.
    inline = [PASSES, PASSES * 2].map do |passes|
      instructions_a_frame(pass_rom("INLINE", *Array.new(passes) { body.call(Build.var_ref(:stand_in)) }.flatten))
    end
    ((looped.last - looped.first) - (inline.last - inline.first)) / PASSES
  end

  # The game's loop holding +statements+, and a routine :bump to call. Nothing is moved to the
  # quick memory, which changes how a call is made depending on where the caller and the routine
  # each landed — and a body written out four hundred times lands somewhere different from one
  # written out two hundred. Built by hand, since a loop counting by the console is the lowering's
  # own form and no game writes it.
  private def pass_rom(name, *statements)
    program = Build.program(
      Build.screen(:bitmap),
      Build.set(:n, Build.int(0)),
      Build.set(:stand_in, Build.int(0)),
      Build.func(:bump, Build.add(:n, 1)),
      Build.loop_(Build.wait_vblank, *statements)
    )
    backend = GBA.new(fast_code: false)
    ROM.assemble(backend.lower(program), title: name, code: "TEST", maker: "01",
                                         built: backend.build_record(program))
  end

  private def instructions_a_frame(rom)
    result = VBlank::Diagnostics::Profiler.run(rom, frames: 10, picture: false)
    refute result.dropping_frames?, "a pass count is only exact while the game keeps up (#{result.fps} fps)"
    result.samples_per_frame
  end

  SETTLE = 12

  private def read_var(rom, name)
    address = rom.var_addresses.fetch(name)
    Dir.mktmpdir do |dir|
      path = File.join(dir, "loops.gba")
      rom.write(path)
      probe = VBlank::Diagnostics::Emulator.probe(path)
      probe.step(SETTLE)
      value = probe.read32(address)
      probe.close
      return value
    end
  end
end
