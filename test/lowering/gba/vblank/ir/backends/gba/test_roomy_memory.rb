# frozen_string_literal: true

require "test_helper"
require "differential"

# The other work memory, and what it is for.
#
# The console has two, and they are not two sizes of the same thing: a quick one of 32K on the
# processor's own die, and a roomy one of 256K on a chip of its own that makes the processor
# wait about six times as long for a whole number. Everything a program declared used to come
# out of the quick one, and a program asking for more than fits did not build — while a quarter
# of a megabyte sat idle, touched by nothing but the audio mixer's two output buffers.
#
# And the quick one is also where the hot code goes, so a big cold collection sitting there
# quietly pushes a routine the frame spends its time in out to the cartridge. That is the
# expensive half, and it is invisible from the program.
#
# What an author writes is nothing, nearly always. `fast: false` says "I know this is cold —
# give it room"; `fast: true` insists. It is the same word `func` already takes for the same
# question about code.
class TestRoomyMemory < Minitest::Test
  include Differential

  private def build(title, &block)
    VBlank.build(title, console: :gba, code: "B#{title[0, 3]}", maker: "01",
                         out: StringIO.new, err: StringIO.new, &block)
  end

  private def roomy_of(rom) = rom.built.roomy_memory

  # What each round of a busy routine adds, read from a Ruby Array at the round, so the routine is as
  # long as its count says.
  ADDS_BY_ROUND = Array.new(1375) { |n| 1 + (n % 2) }

  # --- a game that used to fail to build ---

  # 32K is 8192 whole numbers, and the quick memory also holds the variables and the code kept
  # there — so three lists of 4000 cannot all be in it. They used to be a build failure.
  def test_more_state_than_the_quick_memory_holds_still_builds
    rom = build("BIG") do
      screen :bitmap
      big_a = list :big_a, capacity: 4000
      big_b = list :big_b, capacity: 4000
      big_c = list :big_c, capacity: 4000
      game_loop { big_a.push 1; big_b.push 2; big_c.push 3 }
    end

    assert_operator rom.size, :>, 0, "it builds"
    assert_operator roomy_of(rom).used, :>, 0, "and something went in the roomy memory"
  end

  # Lists a frame walks that fill the quick memory nearly to the top, a great many variables, and a
  # place, whose fill and divide routines take the top of the quick memory. The lists are placed
  # first and the variables after, so what the variables need has to be given back by a list.
  def test_lists_filling_the_quick_memory_beside_a_place_and_many_variables_still_build
    program = quick_memory_filled_beside_a_place
    rom = assemble_rom(program, name: "FULLPLACE")

    assert_operator roomy_of(rom).used, :>, 0, "a list went to the roomy memory to make the room"
    assert_backends_agree(program, frames: 3, console_frames: 30, name: "FULLPLACE")
  end

  # So many variables that most are past what one instruction reaches: the routine that fills a
  # face still fits its room, its own words named first.
  def test_a_place_in_a_game_of_many_variables_builds
    program = quick_memory_filled_beside_a_place(capacity: 1100, variables: 1200)

    assert_backends_agree(program, frames: 3, console_frames: 30, name: "MANYVARS")
  end

  private def quick_memory_filled_beside_a_place(capacity: 1400, variables: 200)
    b = Builder.new
    b.instance_eval do
      screen :bitmap, tear_free: true
      image :tile, width: 8, height: 8, data: (0...64).map { |at| (at * 4) | (12 << 10) }
      place :wall do
        face point(-1.0, 1.0, 2.0), point(1.0, 1.0, 2.0), point(1.0, -1.0, 2.0), point(-1.0, -1.0, 2.0),
             picture: :tile, on_picture: [[0, 0], [8, 0], [8, 8], [0, 8]]
      end
      walked = Array.new(4) { |k| list(:"walked#{k}", capacity: capacity, full_of: k) }
      # `var`: the test is about how many variables there are, and an Array of numbers is one list.
      counts = Array.new(variables) { |k| var(:"count#{k}", k) }
      eye = viewer :eye, at: [0.0, 0.0, 0.0]
      game_loop do
        clear_screen :black
        walked.each_with_index { |list, k| list[k] = list[k + 1] + 1 }
        counts.each_slice(10) { |first, _, _, _, _, _, _, _, _, last| first += last + 1 }
        draw_place :wall, seen_by: eye
      end
    end
    b.finalize_program
    b.program
  end

  # --- the choice is made from what a frame touches, not declaration order ---

  # The bug this exists to prevent: a cold collection declared first taking the quick memory
  # and pushing the one a frame walks every pass into the memory that waits.
  def test_a_cold_list_declared_first_does_not_push_a_hot_one_out
    rom = build("ORDER") do
      screen :bitmap
      cold = list :cold, capacity: 5000
      hot = list :hot, capacity: 5000
      cold.push 1 # touched once, at boot, and never again
      game_loop { hot.push 2 }
    end

    moved = roomy_of(rom).collections.keys
    assert_includes moved, :cold, "the one no frame touches moved"
    refute_includes moved, :hot, "and the one a frame walks stayed where reads are quick"
  end

  # A routine the frame calls counts as the frame touching it — otherwise a game that puts its
  # work in `func`s, which is every game of any size, would look entirely cold.
  def test_a_list_touched_from_a_routine_the_frame_calls_counts_as_hot
    rom = build("CALLED") do
      screen :bitmap
      cold = list :cold, capacity: 5000
      hot = list :hot, capacity: 5000
      cold.push 1
      func(:step) { hot.push 2 }
      game_loop { call :step }
    end

    moved = roomy_of(rom).collections.keys
    assert_includes moved, :cold
    refute_includes moved, :hot, "reached through a call, so a frame touches it"
  end

  # A game of any size puts its per-frame work in scenes, reached by a multi-way dispatch
  # rather than by a plain call. Following only calls reads such a game as entirely cold —
  # measured on a raycaster, all twenty-six of its collections came back untouched — which
  # would move the very things a frame walks into the memory that waits.
  def test_a_list_touched_from_a_scene_counts_as_hot
    rom = build("SCENE") do
      screen :bitmap
      cold = list :cold, capacity: 5000
      hot = list :hot, capacity: 5000
      cold.push 1
      state = 0
      scene(:playing) { hot.push 2 }
      game_loop do
        state += 1 if pressed(:a) # a write, so that state is a number the game keeps
        call({ 0 => :playing }, number: :state)
      end
    end

    moved = roomy_of(rom).collections.keys
    assert_includes moved, :cold
    refute_includes moved, :hot, "a scene is where a game's per-frame work lives"
  end

  # --- what the author can say ---

  def test_fast_false_gives_the_quick_memory_back
    rom = build("SAID") do
      screen :bitmap
      world = list :world, capacity: 64, fast: false
      game_loop { world.push 1 }
    end

    assert_includes roomy_of(rom).collections.keys, :world,
                    "it moved although there was plenty of room"
  end

  def test_fast_true_keeps_a_list_in_the_quick_memory
    rom = build("KEPT") do
      screen :bitmap
      cold = list :cold, capacity: 5000, fast: true
      other = list :other, capacity: 5000
      cold.push 1
      game_loop { other.push 2 }
    end

    refute_includes roomy_of(rom).collections.keys, :cold,
                    "the author insisted, so it stayed however cold it looks"
  end

  # --- data and code share the quick memory by one rule ---

  # A routine the author insisted on outranks a list nobody said anything about, however busy:
  # the list moves to the roomy memory and the build goes on, where it used to stop because the
  # list had taken the room first.
  def test_an_insisted_routine_moves_a_list_out_rather_than_stop_the_build
    rom = build("INSIST") do
      screen :bitmap
      hoard = list :hoard, capacity: 7300
      total = 0
      func(:tally, fast: true) { 20.times { |m| 10.times { |k| total += ADDS_BY_ROUND[(m * 10) + k] } } }
      game_loop do
        hoard.push 1
        call :tally
      end
    end

    assert_includes rom.built.placement.funcs, :tally
    assert_includes roomy_of(rom).collections.keys, :hoard
  end

  # ...and the list the build moved for it still holds what was put in it: a stripe as wide as
  # what the game read back, the same on the console as on the interpreter.
  private def insisting_beside_a_hoard
    builder = Builder.new
    builder.instance_eval do
      screen :bitmap
      hoard = list :hoard, capacity: 7300
      total = 0
      spin = 0
      func(:tally, fast: true) { 20.times { |m| 10.times { |k| spin += ADDS_BY_ROUND[(m * 10) + k] } } }
      clear_screen :black
      repeat(8) { hoard.push 3 }
      repeat(8) { |n| total += hoard[n] }
      draw_rect_at 0, 10, total, 4, :green
      game_loop { call :tally }
    end
    builder.finalize_program
    builder.program
  end

  def test_a_list_moved_for_an_insisted_routine_plays_as_the_oracle_does
    backend = GBA.new
    backend.lower(insisting_beside_a_hoard)

    assert_includes backend.roomy_memory_report.collections.keys, :hoard
    assert_backends_agree(insisting_beside_a_hoard, frames: 4)
  end

  # A pool gives way whole. It is a list for each field and a few of its own, and a walk of it
  # reads them side by side, so the build moves all of them or none — never the x of a thing to
  # the memory that waits while its y stays in the quick one.
  def test_a_pool_moved_for_an_insisted_routine_moves_all_its_columns
    rom = build("POOLMOVE") do
      screen :bitmap
      rocks = pool :rock, x: 0, y: 0, capacity: 400
      dust = list :dust, capacity: 5700
      spin = 0
      func(:tally, fast: true) { 15.times { |m| 10.times { |k| spin += ADDS_BY_ROUND[(m * 10) + k] } } }
      game_loop do
        rocks.spawn(x: 1, y: 2)
        rocks.each { |rock| rock.x += 1 }
        dust.push 1
        call :tally
      end
    end
    moved = roomy_of(rom).collections.keys.select { |name| name.to_s.include?("rock") }

    refute_empty moved, "the pool is what gave way"
    assert_equal %i[__poolfield_rock__x __poolfield_rock__y].to_set, moved.select { |name| name.to_s.start_with?("__poolfield") }.to_set
  end

  # A list no frame touches gives way to code a frame runs. Kept in the quick memory it buys
  # nothing — nobody waits on it — and it used to hold the room the game loop wanted, so the
  # whole frame ran from the cartridge.
  def test_a_list_no_frame_touches_gives_way_to_the_game_loop
    rom = build("GIVEWAY") do
      screen :bitmap
      cold = list :cold, capacity: 7300
      spin = 0
      cold.push 1
      game_loop { 20.times { |m| 15.times { |k| spin += ADDS_BY_ROUND[(m * 15) + k] } } }
    end

    assert_includes rom.built.placement.funcs, GBA::Placement::FRAME_ROUTINE
    assert_includes roomy_of(rom).collections.keys, :cold
  end

  # A list every frame writes to once, and a routine every frame runs a few thousand instructions
  # of, where the quick memory has room for one of the two.
  private def trickle_beside_busy_work
    VBlank.game("TRICKLE", consoles: %i[gba]) do
      screen :bitmap
      trickle = list :trickle, capacity: TRICKLE_WORDS
      spin = 0
      func(:busy) do
        BUSY_ROWS.times { |m| BUSY_COLUMNS.times { |k| spin += ADDS_BY_ROUND[(m * BUSY_COLUMNS) + k] } }
      end
      game_loop do
        trickle[3] = spin
        call :busy
      end
    end
  end

  TRICKLE_WORDS = 6000
  # Each routine is a loop in a loop, which the build writes out: a loop of more than 64 turns is
  # played, and its routine a few instructions.
  BUSY_ROWS = 30
  BUSY_COLUMNS = 20

  # A list a frame barely reads gives way to a routine it runs all the time, once the game is
  # measured. A word kept in the roomy memory costs a few cycles each time it is read, and a frame
  # that touches it once loses a few cycles; a routine left in the cartridge costs a cycle or so on
  # every instruction it runs. Without a measurement nothing says how often the list is read, so
  # the list a frame touches keeps the place it always had.
  def test_a_list_a_frame_barely_reads_gives_way_to_busy_code_once_measured
    measured = trickle_beside_busy_work.build_rom(out: StringIO.new, err: StringIO.new, profile: true).built
    guessed = trickle_beside_busy_work.build_rom(out: StringIO.new, err: StringIO.new, profile: false).built

    refute_includes moved_lists(guessed), :trickle, "unmeasured, the touched list keeps its place"
    refute_includes guessed.placement.funcs, :busy, "and the routine does not fit beside it"
    assert_includes measured.placement.funcs, :busy, "measured, the busy routine is kept"
    assert_includes moved_lists(measured), :trickle, "and the list moves to the roomy memory"
  end

  # Two screens, each with a routine of its own that a frame of it runs all the time, and a list
  # both write to once a frame. The left screen's routine is the smaller and runs three times a
  # frame, so it is the busier. The two routines do not fit together; the left one fits beside the
  # list, and the right one does not.
  private def trickle_beside_two_busy_screens
    VBlank.game("TRICKLE2", consoles: %i[gba]) do
      screen :bitmap
      trickle = list :trickle, capacity: SHARED_TRICKLE_WORDS
      spin = 0
      where = 0
      func(:left_work) do
        LEFT_ROWS.times { |m| LEFT_COLUMNS.times { |k| spin += ADDS_BY_ROUND[(m * LEFT_COLUMNS) + k] } }
      end
      func(:right_work) do
        RIGHT_ROWS.times { |m| RIGHT_COLUMNS.times { |k| spin += ADDS_BY_ROUND[(m * RIGHT_COLUMNS) + k] + 1 } }
      end
      scene(:left) { 3.times { call :left_work } }
      scene(:right) { call :right_work }
      game_loop do
        trickle[3] = spin
        where = 1 if pressed(:start)
        call({ 0 => :left, 1 => :right }, number: :where)
      end
    end
  end

  SHARED_TRICKLE_WORDS = 2500
  LEFT_ROWS = 30
  LEFT_COLUMNS = 25
  RIGHT_ROWS = 55
  RIGHT_COLUMNS = 25

  # ...AND the same in a game that keeps a set for each screen. Each screen's routine goes in its
  # own screen's set, and the list a frame barely touches is what gives way. Weighed as something
  # every frame needs, the list went in ahead of both routines, and the right screen's routine ran
  # from the cartridge.
  def test_a_list_a_frame_barely_reads_gives_way_to_each_screens_busy_code
    built = trickle_beside_two_busy_screens.build_rom(out: StringIO.new, err: StringIO.new, profile: true).built
    kept = built.placement.funcs + built.placement.scenes.values.flatten

    assert_includes kept, :left_work
    assert_includes kept, :right_work, "each screen keeps its own busy routine"
    assert_includes moved_lists(built), :trickle
  end

  # The lists a build moved to the roomy memory; none where it moved nothing.
  private def moved_lists(built) = built.roomy_memory&.collections&.keys || []

  # A pool is one list per field, so it is the thing most likely to want this.
  def test_a_pool_can_be_given_room
    rom = build("POOL") do
      screen :bitmap
      pool :spark, x: 0, y: 0, life: 0, capacity: 64, fast: false
      game_loop {}
    end

    moved = roomy_of(rom).collections.keys
    assert_includes moved, VBlank::DSL::Pool.field_list(:spark, :x), "every one of its columns moved together"
    assert_includes moved, VBlank::DSL::Pool.field_list(:spark, :life)
  end

  # --- a collection's own counters go with it ---

  # A list keeps how many items it holds, and a list that is shifted keeps where its oldest
  # item is; a pool keeps a dozen more (how many are live, the first and last of its order,
  # where each walk of it has got to). Those are variables, and they used to stay in the quick
  # memory whatever the collection said, so a game that moved everything cold out still found
  # thirty to sixty variables a pool left behind.
  HARDWARE = VBlank::Console::Hardware
  QUICK = HARDWARE::IWRAM_START...(HARDWARE::IWRAM_START + HARDWARE::IWRAM_SIZE)

  POOL_NAMES = %i[pool_field pool_part].freeze

  # The variables the build made for a collection, by the name the author gave it.
  private def counters_of(rom, words)
    rom.var_addresses.select do |name, _address|
      kind, = VBlank::Messages::MadeNames.read(name)
      collection = name.to_s.delete_suffix("__len").delete_suffix("__head")
      POOL_NAMES.include?(kind) ? VBlank::Messages::MadeNames.collection_words(name) == words
                                : "list :#{collection}" == words
    end
  end

  private def in_quick_memory(counters) = counters.select { |_name, address| QUICK.cover?(address) }.keys

  def test_a_pool_given_room_keeps_its_own_counters_there
    rom = build("POOLVARS") do
      screen :tiled
      image(:dot, "#" => :white) { "########\n" * 8 }
      stood = pool :stood, x: 0, y: 0, hp: 0, capacity: 8, image: :dot, fast: false
      game_loop do
        stood.spawn(x: 10, y: 10) if pressed(:a)
        stood.each { |one| one.x += 1 }
      end
    end
    counters = counters_of(rom, "pool :stood")

    assert_includes counters.keys, VBlank::DSL::Pool.count_var(:stood), "the pool's count is among them"
    assert_empty in_quick_memory(counters), "these of the pool's own are still in the quick memory"
  end

  def test_a_list_given_room_keeps_its_length_and_its_oldest_there
    rom = build("LISTVARS") do
      screen :bitmap
      queue = list :queue, capacity: 16, width: :byte, fast: false
      game_loop do
        queue.push 3
        queue.shift if queue.length > 8
      end
    end
    counters = counters_of(rom, "list :queue")

    assert_equal 2, counters.size, "how many it holds, and where its oldest is"
    assert_empty in_quick_memory(counters)
  end

  # The build moves a collection no frame touches when the quick memory runs short, and its
  # counters go with it then too: the rule is where the collection went, not who said so.
  def test_a_list_the_build_moved_takes_its_length_with_it
    rom = build("MOVEDVARS") do
      screen :bitmap
      cold = list :cold, capacity: 5000
      hot = list :hot, capacity: 5000
      cold.push 1
      game_loop { hot.push 2 }
    end

    assert_empty in_quick_memory(counters_of(rom, "list :cold")), "the cold list's length moved with it"
    refute_empty in_quick_memory(counters_of(rom, "list :hot")), "and the hot one's stayed where it is quick"
  end

  # The counters are read and written on every spawn, removal, walk and draw, so a pool and a
  # list kept in the roomy memory are played here on both backends and every pixel compared:
  # things spawned, walked, removed when they reach the edge and drawn oldest in front, and a
  # list pushed and shifted whose length is a bar's width.
  private def roomy_counters_program
    VBlank.game("ROOMYCOUNTERS", consoles: %i[gba]) do
      screen :tiled
      image(:dot, "#" => :white) { "########\n" * 8 }
      image(:bar, "#" => :green) { "########\n" * 8 }
      stood = pool :stood, x: 0, y: 0, capacity: 4, image: :dot, fast: false
      queue = list :queue, capacity: 8, width: :byte, fast: false
      bar = sprite :bar, at: [0, 140]
      ticks = 0
      game_loop do
        ticks += 1
        stood.spawn(x: 0, y: ticks) if (ticks % 6) == 1
        stood.each do |one|
          one.x += 4
          one.remove if one.x > 40
        end
        queue.push 1
        queue.shift if queue.length > 5
        bar.move_to queue.length * 8, 140
      end
    end.program(console: :gba)
  end

  def test_the_console_plays_a_pool_and_a_list_kept_in_the_roomy_memory_as_the_oracle_does
    assert_backends_agree(roomy_counters_program, frames: 30)
  end

  # --- variables never share memory with a list ---

  # Two lists that fill the quick memory when they are placed, before the game's variables are.
  # With nothing kept there to run faster and no divide, nothing else looks at the room left.
  # The game writes its numbers and the list's in turn and paints green where all of them are
  # still there.
  private def two_lists_and_many_numbers(**marks)
    proc do
      screen :bitmap
      most = list :most, capacity: 7000, **marks
      last = list :last, capacity: 864, **marks
      turn = 0
      wrong = 0
      a = 0
      b = 0
      c = 0
      d = 0
      e = 0
      f = 0
      g = 0
      h = 0
      j = 0
      k = 0
      clear_screen :black
      game_loop do
        turn += 1
        a = turn + 1
        b = turn + 2
        c = turn + 3
        d = turn + 4
        e = turn + 5
        f = turn + 6
        g = turn + 7
        h = turn + 8
        j = turn + 9
        k = turn + 10
        repeat(864) { |n| last[n] = n + 1000 }
        wrong += 1 if a + b + c + d + e + f + g + h + j + k != (turn * 10) + 55
        a = 0
        b = 0
        c = 0
        d = 0
        e = 0
        f = 0
        g = 0
        h = 0
        j = 0
        k = 0
        repeat(864) { |n| wrong += 1 if last[n] != n + 1000 }
        most[0] = turn
        draw_rect_at 10, 10, 8, 8, :green if wrong == 0
        draw_rect_at 10, 10, 8, 8, :red if wrong != 0
      end
    end
  end

  def test_a_list_gives_way_to_the_variables_named_after_it
    rom = VBlank.build("NUMBERS", console: :gba, code: "BNUM", maker: "01", fast_code: false,
                                  out: StringIO.new, err: StringIO.new, &two_lists_and_many_numbers)
    seen = assert_emulator_loads_rom(rom, frames: 30)

    assert seen.pixel_is?(12, 12, :green), "the numbers and the list both held what was written"
    assert_includes rom.built.roomy_memory.collections.keys, :last
  end

  def test_the_build_stops_where_the_variables_run_into_lists_that_cannot_move
    error = assert_raises(VBlank::BuildError) do
      VBlank.build("NUMBERS", console: :gba, code: "BNUM", maker: "01", fast_code: false,
                              out: StringIO.new, err: StringIO.new, &two_lists_and_many_numbers(fast: true))
    end

    assert_includes error.message, "does not fit in the quick memory"
  end

  # A pool gives way whole, as it does for a divide. 272 things and 6500 numbers fill the quick
  # memory when they are placed, and the numbers named after them run into what is there.
  def test_a_pool_gives_way_to_the_variables_named_after_it
    rom = VBlank.build("NUMBERS", console: :gba, code: "BNUM", maker: "01", fast_code: false,
                                  out: StringIO.new, err: StringIO.new) do
      screen :bitmap
      most = list :most, capacity: 6500
      rocks = pool :rock, x: 0, y: 0, capacity: 272
      turn = 0
      wrong = 0
      total = 0
      a = 0
      b = 0
      c = 0
      d = 0
      e = 0
      f = 0
      g = 0
      h = 0
      j = 0
      k = 0
      clear_screen :black
      repeat(272) { |n| rocks.spawn(x: n, y: 1) }
      game_loop do
        turn += 1
        a = turn + 1
        b = turn + 2
        c = turn + 3
        d = turn + 4
        e = turn + 5
        f = turn + 6
        g = turn + 7
        h = turn + 8
        j = turn + 9
        k = turn + 10
        total = 0
        rocks.each { |rock| total += rock.x }
        wrong += 1 if total != 36_856
        wrong += 1 if a + b + c + d + e + f + g + h + j + k != (turn * 10) + 55
        most[0] = turn
        draw_rect_at 10, 10, 8, 8, :green if wrong == 0
        draw_rect_at 10, 10, 8, 8, :red if wrong != 0
      end
    end
    seen = assert_emulator_loads_rom(rom, frames: 30)

    assert seen.pixel_is?(12, 12, :green), "the numbers and the pool both held what was written"
    assert_includes rom.built.roomy_memory&.collections.to_h.keys, :__poolfield_rock__x
  end

  # --- and it has to actually work ---

  # The one that matters: a list in the roomy memory is read and written like any other, and
  # the program comes out with the right answer. Held on both backends, since the interpreter
  # has one memory and the console has two — so agreeing means the addresses are right.
  private def counting_program
    builder = Builder.new
    builder.instance_eval do
      screen :bitmap
      far = list :far, capacity: 5000, fast: false
      total = 0
      clear_screen :black
      repeat(8) { far.push 3 }
      repeat(8) { |n| total += far[n] }
      # A stripe as wide as the total, so the console can be asked what it read back.
      draw_rect_at 0, 10, total, 4, :green
      game_loop { wait_vblank }
    end
    builder.finalize_program
    builder.program
  end

  def test_a_list_in_the_roomy_memory_holds_what_was_put_in_it
    assert_equal 24, Reference.new.run(counting_program)[:total]
  end

  # The counting program paints a stripe as wide as the total it read back, so the console
  # says the same number the oracle does — through a list the console keeps in its other
  # memory and the oracle keeps in a Ruby array.
  def test_the_console_reads_it_back_the_same
    rom = ROM.assemble(GBA.new.lower(counting_program), title: "FARLIST", code: "BFAR", maker: "01")
    v = assert_emulator_loads_rom(rom, frames: 4)

    assert v.pixel_is?(23, 10, :green), "24 pixels of stripe, so the total came back as 24"
    assert v.pixel_is?(24, 10, :black), "...and no more than 24"
  end

  # --- what the build says about it ---

  def test_the_report_names_what_moved_and_how_much_room_is_left
    rom = build("SAYS") do
      screen :bitmap
      world = list :world, capacity: 4096, fast: false
      game_loop { world.push 1 }
    end

    out = StringIO.new
    VBlank::Diagnostics::BuildReport.render(rom, out: out)
    printed = out.string
    assert_match(/roomy memory/, printed)
    assert_match(/:world/, printed, "it names what moved")
    assert_match(/waits/, printed, "and says what that costs")
  end

  # A list the measurement moved says what it was measured at, which is the reason it moved: the
  # trickle is written once a frame, and the routine kept in its place runs far more than that.
  def test_the_report_says_how_often_a_frame_touched_a_list_it_moved
    out = StringIO.new
    VBlank::Diagnostics::BuildReport.render(trickle_beside_busy_work.build_rom(out: StringIO.new, err: StringIO.new),
                                             out: out)

    assert_match(/list :trickle, read or written 1 time a frame/, out.string)
    assert_match(/code kept in its place saves more time/, out.string, "and why that moved it")
  end

  # A build that measured nothing has no count to say, and no reason of that kind.
  def test_an_unmeasured_report_names_a_moved_list_without_a_count
    rom = build("UNCOUNTED") do
      screen :bitmap
      world = list :world, capacity: 64, fast: false
      game_loop { world.push 1 }
    end
    out = StringIO.new
    VBlank::Diagnostics::BuildReport.render(rom, out: out)

    assert_match(/list :world\n/, out.string, "the list is named, and nothing follows it on its line")
    refute_match(/saves more time/, out.string)
  end

  # A pool is one list a field and several of its own, under names the build made up. An
  # author declared one pool, so the report says one pool, with the bytes of all of them.
  def test_the_report_names_a_pool_that_moved_once_and_by_its_own_name
    rom = build("POOLSAYS") do
      screen :bitmap
      pool :spark, x: 0, y: 0, life: 0, capacity: 64, fast: false
      world = list :world, capacity: 64, fast: false
      game_loop { world.push 1 }
    end

    out = StringIO.new
    VBlank::Diagnostics::BuildReport.render(rom, out: out)
    printed = out.string
    moved = roomy_of(rom).collections
    spark_bytes = moved.sum { |name, bytes| name.to_s.include?("spark") ? bytes : 0 }

    assert_equal 1, printed.scan("pool :spark").size, "one line for the one pool"
    assert_match(/#{Regexp.escape(format('%.1fK', spark_bytes / 1024.0))}\s+pool :spark/, printed)
    assert_match(/list :world/, printed, "and a list beside it reads as a list")
    refute_match(/__pool/, printed, "none of the names the build made up")
  end

  # What the build keeps there for itself, as the memory check reads it off the program before the
  # game is lowered (GBA::Roomy.reserved_by_build), is what the lowering then claims: a song and sound
  # effects on a recording, a held background and 128K of flash, with no collection of the game's
  # in the roomy memory, so everything there is the build's own.
  def test_what_the_memory_check_counts_as_the_builds_own_is_what_the_lowering_claims
    score = VBlank::Audio::Score
    notes = %i[C4 E4].each_with_index.map { |key, n| score::Note.new(at: n * 10, key: key) }
    game = VBlank.game("KEPT", consoles: %i[gba], save_memory: 128) do
      screen :tiled
      enable_sound
      instrument :piano, pcm: [60, -60] * 400, rate: 8000, note: :C4
      music = songs :music, [score.new(tempo: 150, parts: [score::Part.new(plays: :piano, notes: notes)])]
      sfx = sound_effects :sfx, [score.new(tempo: 150, parts: [score::Part.new(plays: :piano, notes: notes)]),
                                 score.new(tempo: 150, parts: [score::Part.new(plays: nil, notes: notes)])]
      image(:wall, "#" => :red) { Minitest::Test::SOLID_TILE }
      tiles :frame, "#" => :wall, "." => :wall
      box = background :box, tiles: :frame, map: Array.new(4) { "#" * 8 }, held: true
      hearts = 3
      file = save_data(:file) { keep hearts }
      game_loop do
        music.play 0
        sfx.play 0 if pressed(:a)
        box.set_tile 1, 1, "."
        if pressed(:b)
          hearts = 7
          file[0].save
        end
      end
    end
    kept = GBA::Roomy.reserved_by_build(game.program)
    roomy = roomy_of(game.build_rom(out: StringIO.new, err: StringIO.new, profile: false))

    assert_equal ["the sound mixer's buffers", "the sound effects table", "the sound program's requests",
                  "the save memory's working space", "the background cell changes"], kept.map(&:label)
    # The save record's list, which no frame reads, goes there too: its slots and the word
    # saying how many it holds. That is the game's, which the check counts as a list.
    record = roomy.collections.sum { |_name, bytes| bytes + GBA::Memory::WORD }
    assert_equal roomy.used, kept.sum(&:bytes) + record
  end

  # Effects on a sound driver's timer are walked by its wakes, so the build makes no strike list
  # for them, and the memory check counts none.
  def test_the_memory_check_counts_no_strike_list_for_effects_on_a_sound_drivers_timer
    score = VBlank::Audio::Score
    notes = %i[C4 E4].each_with_index.map { |key, n| score::Note.new(at: n * 10, key: key) }
    game = VBlank.game("DRIVEN", consoles: %i[gba]) do
      screen :tiled
      sound_driver
      enable_sound
      sfx = sound_effects :sfx, [score.new(tempo: 150, parts: [score::Part.new(plays: nil, notes: notes)])]
      game_loop { sfx.play 0 if pressed(:a) }
    end

    refute_includes GBA::Roomy.reserved_by_build(game.program).map(&:label), "the sound effects' strike list"
  end

  # A game whose state fits reads nothing about a second memory it never met.
  def test_a_game_that_fits_says_nothing_about_it
    rom = build("SMALL") do
      screen :bitmap
      small = list :small, capacity: 8
      game_loop { small.push 1 }
    end

    out = StringIO.new
    VBlank::Diagnostics::BuildReport.render(rom, out: out)
    refute_match(/roomy memory/, out.string)
  end
end
