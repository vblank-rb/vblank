# frozen_string_literal: true

require "test_helper"

# What the build holds back at the top of the quick memory: the console's own 256 bytes, the
# game's stack, and the divide routines when the game divides — and nothing else, since all of
# it is room the game's own variables, lists and code cannot have.
class TestTopOfQuickMemory < Minitest::Test
  include VBlank::IR::Build

  Top = GBA::TopOfQuickMemory
  HW = VBlank::Console::Hardware
  END_OF_QUICK = HW::IWRAM_START + HW::IWRAM_SIZE

  private def chain(depth)
    funcs = (1..depth).map { |level| func(:"step#{level}", level < depth ? call(:"step#{level + 1}") : set(:n, 1)) }
    program(*funcs, loop_(call(:step1)))
  end

  def test_a_game_that_does_not_divide_holds_back_only_the_consoles_room_and_its_stack
    top = Top.for(chain(3))

    assert_equal END_OF_QUICK - 256 - 1024, top.ceiling
    assert_nil top.divide_at
    assert_nil top.divide_fix_at
  end

  def test_the_divide_routines_sit_below_the_stack_at_their_own_size
    top = Top.for(chain(3), divides: true, divides_fractions: true)

    assert_equal END_OF_QUICK - 256 - 1024 - GBA::Divide::FIX_ROUTINE_BYTES, top.divide_fix_at
    assert_equal top.divide_fix_at - GBA::Divide::ROUTINE_BYTES, top.divide_at
    assert_equal top.divide_at, top.ceiling
  end

  def test_a_game_says_how_much_stack_room_it_wants
    assert_equal END_OF_QUICK - 256 - 512, Top.for(chain(3), stack_room: 512).ceiling
  end

  # --- through a real build ---

  # A game that never divides gets the rest of the 32K: the console's 256 bytes and the stack are
  # all that is held back, where the whole top 4K used to be.
  def test_a_game_that_never_divides_has_all_but_the_stack_and_the_consoles_room
    rom = VBlank.build("ROOMY", console: :gba, out: StringIO.new, err: StringIO.new) do
      n = 0
      game_loop { n += 1 }
    end
    placement = rom.built.placement

    assert_equal HW::IWRAM_SIZE - 256 - 1024, placement.used_bytes + placement.free_bytes
  end

  def test_a_game_can_say_how_much_stack_room_it_wants
    rom = VBlank.build("STACKY", console: :gba, stack_room: 2048, out: StringIO.new, err: StringIO.new) do
      n = 0
      game_loop { n += 1 }
    end
    placement = rom.built.placement

    assert_equal HW::IWRAM_SIZE - 256 - 2048, placement.used_bytes + placement.free_bytes
  end

  # A chain of calls deeper than the room holds gets more, worked out from the program, so a game
  # that nests deeply never runs its stack into its own variables.
  def test_a_deep_chain_of_calls_gets_more_stack_room_than_the_usual
    shallow = Top.for(chain(3))
    deep = Top.for(chain(120))

    assert_operator deep.stack_bytes, :>, shallow.stack_bytes
    assert_equal 1024, shallow.stack_bytes
  end

  # ...and such a game still counts right on the console: three hundred routines deep, each adding
  # its own number, every frame — a stack well past the usual room, which the build gave it more of.
  DEEP = 300

  def test_a_deep_chain_of_calls_counts_right_on_the_console
    rom = VBlank.build("DEEPCALL", console: :gba, out: StringIO.new, err: StringIO.new) do
      total = 0
      func(:"level#{DEEP}") { total += DEEP }
      (1...DEEP).reverse_each do |level|
        func(:"level#{level}") do
          total += level
          call :"level#{level + 1}"
        end
      end
      game_loop { call :level1 }
    end
    v = assert_emulator_loads_rom(rom, frames: 6, vars: rom.var_addresses, count_passes: true)

    assert_operator v.passes, :>, 0
    assert_equal (1..DEEP).sum * v.passes, v.var(:total)
  end

  # --- what a timer's handler calls ---

  # A timer's handler runs on the console's own interrupt stack, which ends where the game's stack
  # begins (see TopOfQuickMemory). A plain call costs four bytes there.
  PLAIN_CALL_BYTES = 4
  TICK_DEPTH = 40

  # A program whose timer's handler calls a chain of +depth+ routines.
  private def program_ticking(depth)
    chain = (1..depth).map { |level| func(:"tick#{level}", level < depth ? call(:"tick#{level + 1}") : set(:n, 1)) }
    program(*chain, timer_start(:beat, 60), on_timer(:beat, *(depth.zero? ? [set(:n, 1)] : [call(:tick1)])),
            loop_(set(:m, 1)))
  end

  def test_a_handler_that_calls_nothing_leaves_the_game_stack_where_the_console_puts_it
    assert_equal END_OF_QUICK - 256, Top.for(program_ticking(0)).stack_starts_at
  end

  def test_a_handler_that_calls_deep_starts_the_game_stack_lower_by_what_its_calls_need
    assert_operator Top.for(program_ticking(TICK_DEPTH)).stack_starts_at, :<=,
                    END_OF_QUICK - 256 - (TICK_DEPTH * PLAIN_CALL_BYTES)
  end

  # What the console leaves a handler past what the two handlers save: the dispatcher's share is the registers GBA#emit_irq_handler pushes, so a register added there
  # shows here.
  def test_the_room_a_handler_keeps_for_itself_is_what_the_two_handlers_leave
    assert_equal GBA::IRQ_SAVED_REGS.size * 4, Top::DISPATCHER_SAVES_BYTES
    assert_equal 100, Top::HANDLER_OWN_BYTES
  end

  # The game loop sits two routines deep, in a long counted loop, while a fast timer ticks: so its
  # return addresses are at the top of its stack whenever the handler runs.
  def test_a_handler_forty_routines_deep_leaves_the_game_running_on_the_console
    assert_deep_handler_leaves_game_running(fills: false)
  end

  # ...and one whose deepest routine fills, so the handler keeps the fill's colour word and the
  # interrupt switch on the interrupt stack too (Top::HANDLER_COPY_BYTES).
  def test_a_handler_forty_routines_deep_that_fills_leaves_the_game_running_on_the_console
    assert_deep_handler_leaves_game_running(fills: true)
  end

  private def assert_deep_handler_leaves_game_running(fills:)
    rom = VBlank.build("TICKDEEP", console: :gba, out: StringIO.new, err: StringIO.new) do
      hits = 0
      passes = 0
      sum = 0
      (1..TICK_DEPTH).each do |level|
        func(:"tick#{level}") do
          if level < TICK_DEPTH
            call(:"tick#{level + 1}")
          else
            hits += 1
            fill_rect 0, 0, 8, 2, :blue if fills
          end
        end
      end
      timer(:beat, per_second: 4000).on_tick { call :tick1 }
      func(:inner) { repeat(3000) { |i| sum = sum + i } }
      func(:outer) { call :inner }
      game_loop do
        call :outer
        passes += 1
      end
    end
    v = assert_emulator_loads_rom(rom, frames: 30, vars: rom.var_addresses)

    assert_operator v.var(:passes), :>, 20, "the game loop kept finishing passes"
    assert_operator v.var(:hits), :>, 1000, "the handler kept answering ticks"
  end
  # --- a handler that lets the blank and the sound driver in (GBA#emit_nested_timer_handler) ---

  NESTED_BYTES = 68 # 24 the console's handler saves, 36 the dispatcher's, 8 kept across the switch

  private def tune
    score = VBlank::Audio::Score
    score.new(tempo: 75, ticks_per_beat: 48, length: 4, plays_once: true,
              parts: [score::Part.new(notes: [score::Note.new(at: 0, key: :A5, length: 2)])])
  end

  # +driver+ is whether the game has a sound driver on interrupts, +handler+ whether it has a
  # timer's handler that does not wait.
  private def stack_starts_for(driver:, handler:)
    hit = tune
    rom = VBlank.build("NESTROOM", console: :gba, out: StringIO.new, err: StringIO.new) do
      sound_driver interrupts_per_second: 300 if driver
      sfx = sound_effects :sfx, { hit: hit }
      count = var(:count, 0)
      timer(:beat, per_second: 20).on_tick { count = count + 1 } if handler
      game_loop do
        sfx.play :hit if count == 3
        count = count + 1 unless handler
      end
    end
    Top.for(rom.source_program).stack_starts_at
  end

  def test_the_interrupt_stack_keeps_room_for_a_nested_interrupt_where_a_handler_lets_the_blank_in
    assert_equal END_OF_QUICK - 256 - NESTED_BYTES, stack_starts_for(driver: true, handler: true)
  end

  def test_the_interrupt_stack_keeps_no_room_for_a_nested_interrupt_without_a_sound_driver
    assert_equal END_OF_QUICK - 256, stack_starts_for(driver: false, handler: true)
  end

  def test_the_interrupt_stack_keeps_no_room_for_a_nested_interrupt_without_a_timer_handler
    assert_equal END_OF_QUICK - 256, stack_starts_for(driver: true, handler: false)
  end

  # The blank and the sound driver's wakes come in on top of a handler forty routines deep, while
  # the game loop sits two routines deep in a long counted loop: the game's registers and stack,
  # the handler's and the interrupt stack all come back as they were. The sum counts every turn of
  # the loop, so one lost or doubled turn shows.
  def test_a_handler_forty_routines_deep_with_the_blank_and_the_sound_driver_nested_in_it_leaves_the_game_correct
    hit = tune
    rom = VBlank.build("NESTDEEP", console: :gba, out: StringIO.new, err: StringIO.new) do
      sound_driver interrupts_per_second: 300
      sfx = sound_effects :sfx, { hit: hit }
      hits = 0
      passes = 0
      sum = 0
      (1..TICK_DEPTH).each do |level|
        func(:"tick#{level}") do
          if level < TICK_DEPTH
            call(:"tick#{level + 1}")
          else
            hits += 1
          end
        end
      end
      timer(:beat, per_second: 2000).on_tick { call :tick1 }
      func(:inner) { repeat(3000) { |i| sum = sum + i } }
      func(:outer) { call :inner }
      game_loop do
        sfx.play :hit if passes == 5
        call :outer
        passes += 1
      end
    end
    v = assert_emulator_loads_rom(rom, frames: 30, vars: rom.var_addresses)

    assert_operator v.var(:passes), :>, 20, "the game loop kept finishing passes"
    assert_operator v.var(:hits), :>, 500, "the handler kept answering ticks"
    assert_equal v.var(:passes) * (3000 * 2999 / 2), v.var(:sum), "every turn of the loop was counted once"
  end

  # A nested handler's body runs on the game's own stack, below wherever the game loop had got to
  # when the interrupt came, so the stack room counts it, past the room the game asked for its loop.
  private def nested_deep_handler_game(room:)
    hit = tune
    VBlank.build("NESTSTK", console: :gba, stack_room: room, out: StringIO.new, err: StringIO.new) do
      sound_driver interrupts_per_second: 300
      sfx = sound_effects :sfx, { hit: hit }
      hits = 0
      passes = 0
      bad = 0
      num = 1000
      den = 7
      (1..TICK_DEPTH).each do |level|
        func(:"tick#{level}") do
          if level < TICK_DEPTH
            call(:"tick#{level + 1}")
          else
            hits += 1
          end
        end
      end
      timer(:beat, per_second: 2000).on_tick { call :tick1 }
      game_loop do
        sfx.play :hit if passes == 5
        repeat(200) { bad += 1 if num / den != 142 }
        den = 7 # a divisor the build cannot work out, so the game loop calls the divide routine
        passes += 1
      end
    end
  end

  def test_a_nested_handler_forty_routines_deep_leaves_a_game_loop_that_divides_correct_in_the_room_it_asked_for
    rom = nested_deep_handler_game(room: 128)
    v = assert_emulator_loads_rom(rom, frames: 30, vars: rom.var_addresses)

    assert_operator v.var(:passes), :>, 20, "the game loop kept finishing passes"
    assert_equal 0, v.var(:bad), "every division came out right"
  end

  def test_the_stack_room_counts_a_nested_handlers_calls_on_top_of_the_room_asked_for
    program = nested_deep_handler_game(room: 128).source_program
    assert_operator Top.for(program, stack_room: 128).stack_bytes, :>=, 128 + (TICK_DEPTH * Top::STACK_BYTES_PER_CALL)
  end

  def test_the_interrupt_room_leaves_out_a_nested_handlers_calls
    program = nested_deep_handler_game(room: 128).source_program
    assert_equal END_OF_QUICK - 256 - NESTED_BYTES, Top.for(program, stack_room: 128).stack_starts_at
  end
end
