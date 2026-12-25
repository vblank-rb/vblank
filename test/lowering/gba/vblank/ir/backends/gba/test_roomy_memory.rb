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

  # A bigger list a frame walks does not push an insisted one out: what the author insisted on is
  # placed before every other list, whatever its size.
  def test_a_bigger_busy_list_does_not_push_an_insisted_one_out
    rom = build("SIZES") do
      screen :bitmap
      cold = list :cold, capacity: 3000, fast: true
      other = list :other, capacity: 6000
      cold.push 1
      game_loop { other.push 2 }
    end

    assert_equal %i[other], roomy_of(rom).collections.keys, "the list the author set nothing about moved"
  end

  # An insisted list with no room left stops the build at its own line, rather than move to the
  # roomy memory in silence.
  def test_two_insisted_lists_that_do_not_fit_together_stop_the_build
    line = nil
    error = assert_raises(VBlank::BuildError) do
      build("TWOFAST") do
        screen :bitmap
        first = list :first, capacity: 5000, fast: true
        line = __LINE__ + 1
        second = list :second, capacity: 5000, fast: true
        game_loop { first.push 1; second.push 2 }
      end
    end

    assert_match(/test_roomy_memory\.rb:#{line}: `list :second` says `fast: true`/, error.message)
    assert_includes error.message, "needs 20000 bytes"
    assert_includes error.message, "`list :first` (20000 bytes)", "it names what holds the room"
    assert_includes error.message, "remove `fast: true`"
  end

  def test_an_insisted_list_too_big_for_the_quick_memory_stops_the_build
    error = assert_raises(VBlank::BuildError) do
      build("HUGEFAST") do
        screen :bitmap
        huge = list :huge, capacity: 20_000, fast: true
        game_loop { huge.push 1 }
      end
    end

    assert_match(/`list :huge` says `fast: true`.*needs 80000 bytes/, error.message)
    refute_includes error.message, "also say", "nothing else holds the room"
  end

  # The game's own Arrays are lists, so they are kept and refused the same way, under their names.
  def test_an_insisted_array_stays_beside_a_bigger_busy_one
    rom = build("ARRAYFAST") do
      screen :bitmap
      cold = Array.new(3000, 0, fast: true)
      other = Array.new(6000, 0)
      at = 0
      game_loop do
        at += 1
        cold[at % 8] = at
        other[at % 8] = at
      end
    end

    assert_equal %i[other], roomy_of(rom).collections.keys
  end

  # Sixteen items that find no room: the list insisted on beside them takes all but a few bytes,
  # which the first build's refusal gives.
  def test_an_insisted_array_of_sixteen_with_no_room_left_stops_the_build
    lines = []
    free = free_bytes_in(assert_raises(VBlank::BuildError) { sixteen_beside(20_000, lines) })
    error = assert_raises(VBlank::BuildError) { sixteen_beside((free / 4) - 8, lines) }

    assert_match(/test_roomy_memory\.rb:#{lines.last}: The Array `few` says `fast: true`.*needs 64 bytes/, error.message)
    assert_includes error.message, "`list :most`"
  end

  private def sixteen_beside(capacity, lines)
    build("FEW16") do
      screen :bitmap
      most = list :most, capacity: capacity, fast: true
      lines << (__LINE__ + 1)
      few = Array.new(16, 0, fast: true)
      at = 0
      game_loop do
        at += 1
        few[at % 16] = at
        most.push at
      end
    end
  end

  private def free_bytes_in(error) = Integer(error.message[/only (\d+) are free/, 1])

  # A pool moves whole, and so is kept whole and refused under its own name.
  def test_an_insisted_pool_stays_beside_a_bigger_busy_list
    rom = build("POOLFAST") do
      screen :bitmap
      rocks = pool :rock, x: 0, y: 0, capacity: 300, fast: true
      hoard = list :hoard, capacity: 6600
      game_loop do
        rocks.spawn(x: 1, y: 2)
        rocks.each { |rock| rock.x += 1 }
        hoard.push 1
      end
    end

    assert_equal %i[hoard], roomy_of(rom).collections.keys
  end

  def test_an_insisted_pool_with_no_room_left_stops_the_build
    line = nil
    error = assert_raises(VBlank::BuildError) do
      build("POOLFULL") do
        screen :bitmap
        hoard = list :hoard, capacity: 6600, fast: true
        line = __LINE__ + 1
        rocks = pool :rock, x: 0, y: 0, capacity: 300, fast: true
        game_loop do
          rocks.spawn(x: 1, y: 2)
          rocks.each { |rock| rock.x += 1 }
          hoard.push 1
        end
      end
    end

    assert_match(/test_roomy_memory\.rb:#{line}: `pool :rock` says `fast: true`/, error.message)
    assert_includes error.message, "`list :hoard` (26400 bytes)"
    assert_includes error.message, "fewer fields"
  end

  # An Array of Structs keeps what `Array.new` set about it, as one of numbers does.
  Boulder = Struct.new(:x, :y) { drawn_as :dot }

  def test_an_insisted_array_of_structs_stays_beside_a_bigger_busy_list
    rom = build("STRUCTFAST") do
      screen :tiled
      image(:dot, "#" => :white) { "########\n" * 8 }
      rocks = Array.new(capacity: 300, fast: true)
      hoard = list :hoard, capacity: 6600
      game_loop do
        rocks << Boulder.new(1, 2) if rocks.size < 300
        rocks.each { |rock| rock.x += 1 }
        hoard.push 1
      end
    end

    assert_equal %i[hoard], roomy_of(rom).collections.keys
  end

  # ...and `fast: false` on one moves it, whatever the room.
  def test_fast_false_on_an_array_of_structs_gives_the_quick_memory_back
    rom = build("STRUCTCOLD") do
      screen :tiled
      image(:dot, "#" => :white) { "########\n" * 8 }
      rocks = Array.new(capacity: 8, fast: false)
      game_loop do
        rocks << Boulder.new(1, 2) if rocks.size < 8
        rocks.each { |rock| rock.x += 1 }
      end
    end

    assert_includes moved_lists(rom.built), VBlank::DSL::Pool.field_list(:rocks, :x)
  end

  # An insisted list takes its room before the code does, so an insisted routine that then does
  # not fit stops the build at the routine's word; neither of the two gives way.
  def test_an_insisted_list_beside_an_insisted_routine_that_do_not_fit_stops_the_build
    error = assert_raises(VBlank::BuildError) do
      build("BOTHFAST") do
        screen :bitmap
        hoard = list :hoard, capacity: 7300, fast: true
        spin = 0
        func(:tally, fast: true) { 20.times { |m| 10.times { |k| spin += ADDS_BY_ROUND[(m * 10) + k] } } }
        game_loop do
          hoard.push 1
          call :tally
        end
      end
    end

    assert_includes error.message, "`func :tally, fast: true`"
    assert_includes error.message, "remove `fast: true`"
  end

  # Two lists of a size are placed in the order the game declares them, not by chance, so every
  # machine builds the same cartridge.
  def test_of_two_lists_of_a_size_the_one_declared_first_is_placed_first
    rom = build("TIE") do
      screen :bitmap
      zed = list :zed, capacity: 5000
      alpha = list :alpha, capacity: 5000
      game_loop { zed.push 1; alpha.push 2 }
    end

    assert_equal %i[alpha], roomy_of(rom).collections.keys
  end

  # --- an Array of Structs that are not drawn ---

  # Its objects' fields are kept in lists of their class's room, so what the Array asks of the
  # memory is asked of those lists as well.
  RoomyRock = Struct.new(:x, :y)

  private def rock_room_lists = %i[x y holders made_on].map { |part| :"test_roomy_memory_roomy_rock_room_#{part}" }

  # A game of +rocks+ beside a bigger list every frame reads, which wants the room too.
  private def rocks_beside_a_hoard(make, capacity: 600, words: 6600, &each_frame)
    VBlank.game("ROCKS", consoles: %i[gba], rooms: { RoomyRock => capacity }) do
      screen :bitmap
      hoard = list :hoard, capacity: words
      rocks = make.call
      at = 0
      game_loop do
        at = (at + 1) % 16
        hoard[at] = at
        instance_exec(rocks, at, &each_frame)
      end
    end.build_rom(out: StringIO.new, err: StringIO.new)
  end

  def test_an_insisted_array_of_structs_keeps_its_fields_in_the_quick_memory
    rom = rocks_beside_a_hoard(-> { Array.new(16, fast: true) { RoomyRock.new(0, 0) } }) { |rocks, at| rocks[at].x += 1 }

    assert_equal [:hoard], moved_lists(rom.built)
  end

  # ...where the game changes the Array too, and where setup left it empty for the game to fill.
  def test_an_insisted_array_the_game_fills_keeps_its_structs_in_the_quick_memory
    rom = rocks_beside_a_hoard(-> { Array.new(0, capacity: 16, fast: true) }, words: 5600) do |rocks, at|
      rocks.push(RoomyRock.new(at, 0)) if rocks.size < 16
      rocks[0].x += 1 unless rocks.empty?
    end

    assert_equal [:hoard], moved_lists(rom.built)
  end

  # ...and where no line reads the Array at a place the game works out, only the objects in it.
  def test_an_insisted_array_read_at_places_written_out_keeps_its_structs_in_the_quick_memory
    built = VBlank.game("HELDROCK", consoles: %i[gba], rooms: { RoomyRock => 600 }) do
      screen :bitmap
      hoard = list :hoard, capacity: 5600
      rocks = Array.new(16, fast: true) { RoomyRock.new(0, 0) }
      held = rocks[0]
      at = 0
      game_loop do
        at = (at + 1) % 16
        hoard[at] = at
        held = rocks[1] if at > 3
        held.x += 1
      end
    end.build_rom(out: StringIO.new, err: StringIO.new).built

    assert_equal [:hoard], moved_lists(built)
  end

  def test_fast_false_on_an_array_of_structs_not_drawn_gives_the_quick_memory_back
    rom = build("SLOWOBJ") do
      screen :bitmap
      rocks = Array.new(4, fast: false) { RoomyRock.new(0, 0) }
      at = 0
      game_loop do
        at = (at + 1) % 4
        rocks[at].x += 1
      end
    end

    assert_equal rock_room_lists.sort, moved_lists(rom.built).sort
  end

  # The refusal names the Array the game wrote, and counts all that is kept for it.
  def test_an_insisted_array_of_structs_with_no_room_is_refused_by_its_own_name
    line = nil
    error = assert_raises(VBlank::BuildError) do
      rocks_beside_a_hoard(-> { line = __LINE__; Array.new(16, fast: true) { RoomyRock.new(0, 0) } }, capacity: 2400) do |rocks, at|
        rocks[at].x += 1
      end
    end

    assert_includes error.message, "test_roomy_memory.rb:#{line}: The Array `rocks` says `fast: true`"
    assert_includes error.message, "It needs 38400 bytes"
    refute_match(/rock_room|the room for/, error.message)
    assert_includes error.message, "`rooms: { TestRoomyMemory::RoomyRock => ... }`"
    refute_includes error.message, "`width:"
  end

  # Both Arrays' objects are in the one room of their class, which cannot be in two memories.
  def test_two_arrays_of_one_struct_that_ask_different_memories_are_refused
    error = assert_raises(VBlank::BuildError) do
      build("TWOWAYS") do
        screen :bitmap
        near = Array.new(4, fast: true) { RoomyRock.new(0, 0) }
        far = Array.new(4, fast: false) { RoomyRock.new(0, 0) }
        at = 0
        game_loop do
          at = (at + 1) % 4
          near[at].x += 1
          far[at].x += 1
        end
      end
    end

    assert_includes error.message, "`near`"
    assert_includes error.message, "`far`"
    assert_includes error.message, "`fast:`"
  end

  # --- a pool kept as one block ---

  # A game of +pools+ (name to [capacity, fast]) and +lists+ (name to [capacity, fast]), each
  # written every frame.
  private def pools_and_lists(title, pools: {}, lists: {})
    build(title) do
      screen :bitmap
      at = 0
      things = pools.map do |name, (capacity, fast)|
        pool(name, x: 0, y: 0, capacity: capacity, fast: fast)
      end
      kept = lists.map { |name, (capacity, fast)| list(name, capacity: capacity, fast: fast) }
      game_loop do
        at += 1
        things.each do |thing|
          thing.spawn(x: at, y: 0)
          thing.each { |one| one.x += 1 }
        end
        kept.each { |one| one[0] = at }
      end
    end
  end

  private def moved_of(rom, word) = moved_lists(rom.built).grep(/#{word}/)

  def test_an_insisted_pool_declared_after_two_unmarked_ones_stays_in_the_quick_memory
    rom = pools_and_lists("THREEPL", pools: { zz: [900, nil], yy: [900, nil], rock: [300, true] })

    assert_empty moved_of(rom, "rock")
    refute_empty moved_of(rom, "zz|yy")
  end

  def test_an_unmarked_pool_gives_way_to_an_insisted_list
    rom = pools_and_lists("POOLWAY", pools: { rock: [800, nil] }, lists: { hoard: [6000, true] })

    refute_includes moved_lists(rom.built), :hoard
    refute_empty moved_of(rom, "rock")
  end

  Drawn = Struct.new(:x, :y, :vx, :vy, :hp) { drawn_as :dot }

  def test_an_unmarked_array_of_drawn_structs_gives_way_to_an_insisted_array
    rom = build("DRAWWAY") do
      screen :tiled
      image :dot, "#" => :white do
        "########\n" * 8
      end
      shots = Array.new(capacity: 128)
      hoard = Array.new(7000, 0, fast: true)
      at = 0
      game_loop do
        at = (at + 1) % 7000
        shots << Drawn.new(at, 0, 1, 0, 1) if shots.size < 128
        shots.each { |shot| shot.x += shot.vx }
        hoard[at] = at
      end
    end

    refute_includes moved_lists(rom.built), :hoard
    refute_empty moved_of(rom, "shots")
  end

  # A pool takes its block and the lists it keeps beside it, and the refusal counts them all.
  def test_an_insisted_pool_refused_beside_another_counts_the_blocks
    error = assert_raises(VBlank::BuildError) do
      pools_and_lists("TWOPOOLS", pools: { rock: [700, true], dust: [600, true], ash: [300, true] })
    end

    assert_includes error.message, "`pool :ash` says `fast: true`"
    assert_includes error.message, "It needs 6000 bytes"
    assert_includes error.message, "`pool :rock` (14000 bytes) and `pool :dust` (12000 bytes) also say"
  end

  def test_an_insisted_list_refused_beside_a_pool_that_fits_names_it
    error = assert_raises(VBlank::BuildError) do
      pools_and_lists("LISTPOOL", pools: { rock: [700, true] }, lists: { hoard: [3500, true], dust: [1000, true] })
    end

    assert_includes error.message, "`list :dust` says `fast: true`"
    assert_includes error.message, "It needs 4000 bytes"
    assert_includes error.message, "`pool :rock` (14000 bytes) and `list :hoard` (14000 bytes) also say"
  end

  # The list a pool keeps the numbers it is drawn in order by is one of its lists.
  def test_the_order_keys_of_an_insisted_pool_stay_in_the_quick_memory
    rom = build("ORDERKEY") do
      screen :tiled
      image :dot, "#" => :white do
        "########\n" * 8
      end
      walkers = pool :walker, x: 0, y: 0, lift: 0, capacity: 100, image: :dot, fast: true
      birds = pool :bird, x: 0, y: 0, lift: 0, capacity: 4, image: :dot
      draw_in_order(walkers, birds) { |one| one.y + one.lift }
      hoard = list :hoard, capacity: 7400
      at = 0
      game_loop do
        at += 1
        walkers.spawn(x: at, y: 0, lift: 1)
        hoard[at % 7400] = at
      end
    end

    assert_empty moved_of(rom, "walker")
  end

  # --- what the refusal advises ---

  private def line_of(code) = File.foreach(__FILE__).with_index(1).find { |line, _| line.strip == code }.last

  private def refusal_of(title, &game) = assert_raises(VBlank::BuildError) { build(title, &game) }.message

  private def one_insisted_list(capacity, width: :word)
    refusal_of("W#{width.upcase}") do
      screen :bitmap
      hoard = list :hoard, capacity: capacity, width: width, fast: true
      game_loop { hoard[0] = 1 }
    end
  end

  def test_the_advice_offers_no_width_a_list_already_has
    refute_includes one_insisted_list(40_000, width: :byte), "`width:"
    assert_includes one_insisted_list(20_000, width: :half), "like `width: :byte`."
    refute_includes one_insisted_list(20_000, width: :half), "`width: :half`"
    assert_includes one_insisted_list(10_000), "like `width: :half` or `width: :byte`."
  end

  # A pool's first field is usually a place on the screen, which a byte cannot keep.
  def test_the_advice_for_a_pool_does_not_narrow_its_first_field
    message = refusal_of("POOLWIDE") do
      screen :bitmap
      rock = pool :rock, x: 0, y: 0, capacity: 900, fast: true
      hoard = list :hoard, capacity: 6000, fast: true
      game_loop do
        rock.spawn(x: 1, y: 1)
        hoard[0] = 1
      end
    end

    assert_includes message, "`widths: { hp: :byte }`"
    refute_includes message, "widths: { x:"
  end

  def test_a_refused_list_the_game_shifts_says_what_capacity_takes_less
    message = refusal_of("SHIFTED") do
      screen :bitmap
      queue = list :queue, capacity: 5000, fast: true
      game_loop do
        queue.push 1
        queue.shift if queue.size > 10
      end
    end

    assert_includes message, "It needs 32768 bytes"
    assert_includes message, "power of two"
    assert_includes message, "A capacity of 4096 or less takes less room."
  end

  def test_a_list_declared_in_two_scenes_is_refused_at_the_line_that_asks_the_most
    message = refusal_of("TWOSCENE") do
      screen :bitmap
      state = 0
      scene(:small) do
        trail = list :trail, capacity: 100, fast: true
        trail[0] = 1
      end
      scene(:big) do
        trail = list :trail, capacity: 9000, fast: true
        trail[0] = 2
      end
      game_loop do
        state = 1 - state
        case state
        when 0 then call :small
        when 1 then call :big
        end
      end
    end

    assert_includes message, "test_roomy_memory.rb:#{line_of('trail = list :trail, capacity: 9000, fast: true')}: "
  end

  # The figure for what is free leaves room for the variables: a list of that size builds.
  def test_a_list_of_the_size_the_refusal_says_is_free_builds
    many_numbers = lambda do |capacity|
      build("FITSFREE") do
        screen :bitmap
        hoard = list :hoard, capacity: capacity, fast: true
        a = 0
        b = 0
        c = 0
        d = 0
        e = 0
        f = 0
        game_loop do
          a += 1
          b += a
          c += b
          d += c
          e += d
          f += e
          hoard[0] = f
        end
      end
    end
    free = assert_raises(VBlank::BuildError) { many_numbers.call(9000) }.message[/only (\d+) are free/, 1].to_i

    refute_includes moved_lists(many_numbers.call(free / 4).built), :hoard
    assert_raises(VBlank::BuildError) { many_numbers.call((free / 4) + 1) }
  end

  # A game that divides keeps a routine at the top of the quick memory, and asks whether the
  # variables ran into the collections before it has named them all. The refusal that names the
  # line still speaks, with a figure that builds.
  def test_a_divide_does_not_hide_which_insisted_list_has_no_room
    divides = lambda do |capacity|
      build("DIVLIST") do
        screen :bitmap
        heap = list :hoard, capacity: capacity, fast: true
        x = 100
        y = 1
        a = b = c = d = e = f = g = h = i = j = k = 0
        game_loop do
          y += 1
          z = x / y
          a += z
          b += a
          c += b
          d += c
          e += d
          f += e
          g += f
          h += g
          i += h
          j += i
          k += j
          heap[k & 7] = z
        end
      end
    end
    message = assert_raises(VBlank::BuildError) { divides.call(7700) }.message

    assert_includes message, "test_roomy_memory.rb:#{line_of('heap = list :hoard, capacity: capacity, fast: true')}: `list :hoard` says `fast: true`"
    refute_includes moved_lists(divides.call(message[/only ([0-9]+) are free/, 1].to_i / 4).built), :hoard
  end

  def test_a_divide_does_not_hide_that_an_insisted_pool_and_list_do_not_fit
    message = refusal_of("DIVPOOL") do
      screen :bitmap
      rock = pool :rock, x: 0, y: 0, capacity: 536, fast: true
      hoard = list :hoard, capacity: 5000, fast: true
      x = 100
      y = 1
      a = b = c = d = e = f = g = h = i = j = k = 0
      game_loop do
        y += 1
        z = x / y
        a += z
        b += a
        c += b
        d += c
        e += d
        f += e
        g += f
        h += g
        i += h
        j += i
        k += j
        rock.spawn(x: k, y: y)
        rock.each { |one| one.x += 1 }
        hoard[z & 7] = z
      end
    end

    assert_includes message, "`pool :rock` says `fast: true`"
  end

  # --- the line a refusal names ---

  def test_a_refused_array_of_drawn_structs_is_named_at_its_own_line
    message = refusal_of("DRAWLINE") do
      screen :tiled
      image :dot, "#" => :white do
        "########\n" * 8
      end
      shots = Array.new(capacity: 128, fast: true)
      hoard = list :hoard, capacity: 7600, fast: true
      at = 0
      game_loop do
        at += 1
        shots << Drawn.new(at, 0, 1, 0, 1) if shots.size < 128
        hoard[0] = at
      end
    end

    line = line_of('shots = Array.new(capacity: 128, fast: true)')
    assert_includes message, "test_roomy_memory.rb:#{line}: The Array `shots` says `fast: true`"
  end

  def test_a_refused_array_made_as_the_game_plays_is_named_at_its_own_line
    message = refusal_of("MADELINE") do
      screen :bitmap
      at = 0
      game_loop do
        slots = Array.new(9000, 0, fast: true)
        at += 1
        slots[at] = at
      end
    end

    assert_includes message, "test_roomy_memory.rb:#{line_of('slots = Array.new(9000, 0, fast: true)')}: The Array `slots`"
  end

  # --- Arrays in a place that holds several ---

  # A name given one Array and then another keeps the Arrays as rows of one list, so the list is
  # in the memory their `fast:` asks for.
  def test_insisted_arrays_that_one_name_holds_in_turn_stay_in_the_quick_memory
    rom = build("TURNS") do
      screen :bitmap
      a = Array.new(500, 0, fast: true)
      b = Array.new(500, 0)
      cold = Array.new(7400, 0)
      current = a
      at = 0
      game_loop do
        at += 1
        current = b if at > 3
        current[at % 8] = at
        cold[at % 8] += 1
      end
    end

    refute_empty moved_of(rom, "cold")
    assert_empty moved_of(rom, "array_rows")
  end

  def test_insisted_arrays_made_in_a_place_that_holds_several_stay_in_the_quick_memory
    rom = build("TURNMADE") do
      screen :bitmap
      current = Array.new(8, 0)
      cold = Array.new(7400, 0)
      at = 0
      game_loop do
        at += 1
        current = Array.new(500, 0, fast: true) if at % 30 == 0
        current[at % 8] = at
        cold[at % 8] += 1
      end
    end

    refute_empty moved_of(rom, "cold")
    assert_empty moved_of(rom, "array_rows")
  end

  def test_arrays_in_one_place_given_different_fast_are_refused_naming_both
    message = refusal_of("TURNSTWO") do
      screen :bitmap
      near = Array.new(40, 0, fast: true)
      far = Array.new(40, 0, fast: false)
      current = near
      at = 0
      game_loop do
        at += 1
        current = far if at > 3
        current[at % 8] = at
      end
    end

    assert_includes message, "`fast: true` on `near`, beside `fast: false` on `far`,"
    assert_includes message, "the Arrays one name can hold together, in one memory"
  end

  def test_insisted_arrays_of_a_shared_place_that_do_not_fit_are_refused_as_one
    message = refusal_of("TURNSBIG") do
      screen :bitmap
      a = Array.new(4000, 0, fast: true)
      b = Array.new(4000, 0, fast: true)
      current = a
      at = 0
      game_loop do
        at += 1
        current = b if at > 3
        current[at % 8] = at
      end
    end

    assert_includes message, "The Arrays `a` and `b` say `fast: true`, which keeps them in the console's quick memory. They need 32008 bytes"
    assert_includes message, "use a smaller capacity. Or remove `fast: true`"
  end

  # --- the rows of an Array of Arrays ---

  # Two rows of 300 that a cold list of 7600 leaves no room for, unless they are placed first.
  private def rows_beside_a_cold_list(title, &grid)
    build(title) do
      screen :bitmap
      cold = list :cold, capacity: 7600
      rows = instance_exec(&grid)
      at = 0
      game_loop do
        at += 1
        rows[0][at % 300] = at
        rows[1][at % 300] = at
        cold[at % 7] = at
      end
    end
  end

  def test_the_rows_of_an_insisted_array_stay_in_the_quick_memory
    rom = rows_beside_a_cold_list("ROWSFAST") { Array.new(2, fast: true) { Array.new(300, 0) } }

    assert_empty moved_of(rom, "rows_")
    refute_empty moved_of(rom, "cold")
  end

  def test_the_rows_added_to_an_insisted_array_in_setup_stay_in_the_quick_memory
    rom = rows_beside_a_cold_list("ROWSADD") do
      rows = Array.new(0, capacity: 2, fast: true)
      2.times { rows << ([0] * 300) }
      rows
    end

    assert_empty moved_of(rom, "rows_")
  end

  def test_the_structs_in_the_rows_of_an_insisted_array_stay_in_the_quick_memory
    rom = VBlank.game("ROWSROCK", consoles: %i[gba], rooms: { RoomyRock => 200 }) do
      screen :bitmap
      cold = list :cold, capacity: 7500
      rows = Array.new(2, fast: true) { Array.new(100) { RoomyRock.new(0, 0) } }
      at = 0
      game_loop do
        at += 1
        rows[0][at % 100].x += 1
        rows[1][at % 100].y += 1
        cold[at % 7] = at
      end
    end.build_rom(out: StringIO.new, err: StringIO.new)

    assert_empty moved_of(rom, "rock_room")
    refute_empty moved_of(rom, "cold")
  end

  def test_a_row_given_no_fast_of_an_array_given_false_leaves_the_quick_memory
    rom = build("ROWSSLOW") do
      screen :bitmap
      rows = Array.new(1, fast: false) { Array.new(16, 0) }
      game_loop { rows[0][1] += 1 }
    end

    refute_empty moved_of(rom, "rows_")
  end

  def test_a_row_given_the_other_fast_than_its_array_is_refused
    message = refusal_of("ROWSTWO") do
      screen :bitmap
      rows = Array.new(1, fast: true) { Array.new(16, 0, fast: false) }
      game_loop { rows[0][1] += 1 }
    end

    assert_includes message, "`fast: false` on a row of an Array given `fast: true`"
  end

  def test_a_row_of_two_arrays_that_ask_different_memories_names_both_of_them
    message = refusal_of("ROWSHARE") do
      screen :bitmap
      shared = [0] * 16
      nearer = Array.new(1, fast: true) { shared }
      farther = Array.new(1, fast: false) { shared }
      game_loop do
        nearer[0][1] += 1
        farther[0][2] += 1
      end
    end

    refute_includes message, "on a row"
    assert_includes message, "test_roomy_memory.rb:#{line_of('farther = Array.new(1, fast: false) { shared }')}: `fast: false` on an Array"
    assert_includes message, "`fast: true` on the Array at test_roomy_memory.rb:#{line_of('nearer = Array.new(1, fast: true) { shared }')}"
  end

  # The two memories are the Advance's, so another console has nothing to refuse.
  def test_two_answers_stop_no_build_for_a_console_with_one_memory
    rom = VBlank.build("OTHERS", console: :genesis, out: StringIO.new, err: StringIO.new) do
      screen :bitmap
      near = Array.new(40, 0, fast: true)
      far = Array.new(40, 0, fast: false)
      rows = Array.new(1, fast: true) { Array.new(16, 0, fast: false) }
      one = Array.new(4, fast: true) { RoomyRock.new(0, 0) }
      two = Array.new(4, fast: false) { RoomyRock.new(0, 0) }
      current = near
      at = 0
      game_loop do
        at += 1
        current = far if at > 3
        current[at % 8] = at
        rows[0][1] += 1
        one[at % 4].x += 1
        two[at % 4].x += 1
      end
    end

    refute_nil rom
  end

  # --- the parts of the refusal a smaller game does not reach ---

  # Two pools of 700 leave no room for a third of 600, which is refused rather than moved.
  def test_the_third_of_three_insisted_pools_with_no_room_is_refused
    message = refusal_of("THREEPL") do
      screen :bitmap
      one = pool :one, x: 0, y: 0, capacity: 700, fast: true
      two = pool :two, x: 0, y: 0, capacity: 700, fast: true
      three = pool :three, x: 0, y: 0, capacity: 600, fast: true
      game_loop do
        one.each { |thing| thing.x += 1 }
        two.each { |thing| thing.x += 1 }
        three.each { |thing| thing.x += 1 }
      end
    end

    assert_includes message, "says `fast: true`, which keeps it in the console's quick memory"
  end

  # The keys are 240 bytes and the other list 4000, with room for one of the two after the insisted
  # ones: the keys are part of the pool.
  def test_the_order_keys_a_game_works_out_stay_with_their_insisted_pool
    rom = build("ORDERHP") do
      screen :tiled
      image :dot, "#" => :white do
        "########\n" * 8
      end
      rocks = pool :rock, x: 0, y: 0, hp: 1, capacity: 60, image: :dot, fast: true
      draw_in_order(rocks) { |rock| rock.hp }
      hoard = list :hoard, capacity: 6150, fast: true
      other = list :other, capacity: 1000
      at = 0
      game_loop do
        at += 1
        rocks.spawn(x: at, y: 0, hp: at)
        hoard[at % 6150] = at
        other[at % 1000] = at
      end
    end

    assert_empty moved_of(rom, "rock")
    refute_empty moved_of(rom, "other")
  end

  # The list is 4 bytes over what the variables leave, and nothing is left to give way.
  def test_an_insisted_list_the_variables_run_into_is_refused
    message = assert_raises(VBlank::BuildError) do
      VBlank.game("RUNINTO", consoles: %i[gba], fast_code: false) do
        screen :bitmap
        hoard = list :hoard, capacity: 7868, fast: true
        game_loop { hoard[0] = 1 }
      end.build_rom(out: StringIO.new, err: StringIO.new)
    end.message

    assert_includes message, "`list :hoard` says `fast: true`"
  end

  def test_an_insisted_array_read_at_written_places_has_its_room_before_the_variables
    rom = build("CLAIMED") do
      screen :bitmap
      hoard = list :hoard, capacity: 7842, fast: true
      few = Array.new(20, 0, fast: true)
      at = 0
      game_loop do
        at += 1
        few[0] = at
        few[19] += 1
        hoard[at % 16] = at
      end
    end

    assert_empty moved_of(rom, "few")
  end

  def test_the_line_of_the_largest_is_named_where_it_is_declared_first
    message = refusal_of("BIGFIRST") do
      screen :bitmap
      state = 0
      scene(:big) do
        track = list :track, capacity: 9000, fast: true
        track[0] = 2
      end
      scene(:small) do
        track = list :track, capacity: 100, fast: true
        track[0] = 1
      end
      game_loop do
        state = 1 - state
        case state
        when 0 then call :big
        when 1 then call :small
        end
      end
    end

    assert_includes message, "test_roomy_memory.rb:#{line_of('track = list :track, capacity: 9000, fast: true')}: "
    refute_includes message, "also declares it"
  end

  def test_a_larger_declaration_with_no_fast_is_named_beside_the_insisted_one
    message = refusal_of("BIGPLAIN") do
      screen :bitmap
      state = 0
      scene(:small) do
        lane = list :lane, capacity: 100, fast: true
        lane[0] = 1
      end
      scene(:big) do
        lane = list :lane, capacity: 9000
        lane[0] = 2
      end
      game_loop do
        state = 1 - state
        case state
        when 0 then call :small
        when 1 then call :big
        end
      end
    end

    assert_includes message, "test_roomy_memory.rb:#{line_of('lane = list :lane, capacity: 100, fast: true')}: "
    assert_includes message, "test_roomy_memory.rb:#{line_of('lane = list :lane, capacity: 9000')} also declares it, with `capacity: 9000`."
  end

  # The build cuts a copy of the program into pieces (GBA::RoutinePieces), and the copy is refused
  # in the same words.
  def test_a_copy_of_a_program_keeps_what_a_refusal_says_of_its_arrays
    program = build("COPIED") do
      screen :bitmap
      near = Array.new(40, 0, fast: true)
      far = Array.new(40, 0, fast: true)
      current = near
      at = 0
      game_loop do
        at += 1
        current = far if at > 3
        current[at % 8] = at
      end
    end.built.source_program
    copy = program.copy

    refute_empty program.array_parts
    refute_empty program.collection_lines
    assert_equal program.array_parts, copy.array_parts
    assert_equal program.collection_lines, copy.collection_lines
  end

  def test_one_holder_of_several_arrays_says_they_hold_room
    message = refusal_of("PLURAL") do
      screen :bitmap
      near = Array.new(3000, 0, fast: true)
      far = Array.new(3000, 0, fast: true)
      current = near
      hoard = list :hoard, capacity: 2000, fast: true
      at = 0
      game_loop do
        at += 1
        current = far if at > 3
        current[at % 8] = at
        hoard[at % 8] = at
      end
    end

    assert_match(/The Arrays `far` and `near` \(\d+ bytes\) also say `fast: true` and hold room there\./, message)
  end

  # Each row of 16 is looked through for rows of its own. A count of the looks, not a time.
  module ScansCounted
    def grep(*, &)
      Thread.current[:row_scans] += 1
      super
    end
  end

  def test_the_rows_of_an_array_are_looked_through_as_often_for_many_rows_as_for_few
    looks_per_row = lambda do |count|
      Thread.current[:row_scans] = 0
      VBlank.game("ROWSCAN", consoles: %i[gba]) do
        screen :bitmap
        rows = Array.new(count, fast: true) { Array.new(16, 0).extend(ScansCounted) }
        game_loop do
          rows.each { |row| row[0] += 1 }
        end
      end.build_rom(out: StringIO.new, err: StringIO.new)
      Thread.current[:row_scans] / count
    end

    assert_operator looks_per_row.call(16), :<=, looks_per_row.call(4)
  end

  # --- a list and a pool of one name are two collections ---

  def test_a_pool_given_fast_false_is_not_the_insisted_list_of_its_name
    rom = build("SAMENAME") do
      screen :bitmap
      trail = list :rock, capacity: 100, fast: true
      rocks = pool :rock, x: 0, y: 0, capacity: 100, fast: false
      game_loop do
        trail[0] = 1
        rocks.each { |thing| thing.x += 1 }
      end
    end

    refute_empty moved_of(rom, "rock")
  end

  def test_an_unmarked_pool_gives_way_to_the_insisted_list_of_its_name
    rom = build("SAMEBIG") do
      screen :bitmap
      trail = list :rock, capacity: 7000, fast: true
      rocks = pool :rock, x: 0, y: 0, capacity: 300
      game_loop do
        trail[0] = 1
        rocks.each { |thing| thing.x += 1 }
      end
    end

    refute_empty moved_of(rom, "rock")
  end

  def test_an_insisted_list_and_pool_of_one_name_are_each_named_at_their_own_line
    message = refusal_of("SAMETWO") do
      screen :bitmap
      trail = list :stone, capacity: 7500, fast: true
      stones = pool :stone, x: 0, y: 0, capacity: 300, fast: true
      game_loop do
        trail[0] = 1
        stones.each { |thing| thing.x += 1 }
      end
    end

    assert_includes message, "test_roomy_memory.rb:#{line_of('stones = pool :stone, x: 0, y: 0, capacity: 300, fast: true')}: `pool :stone` says"
    assert_includes message, "`list :stone` (30000 bytes) also says `fast: true`"
  end

  def test_a_pool_is_not_said_to_be_declared_larger_where_the_list_of_its_name_is
    message = refusal_of("SAMEWIDE") do
      screen :bitmap
      most = list :most, capacity: 4500, fast: true
      pebbles = pool :pebble, x: 0, y: 0, capacity: 700, fast: true
      state = 0
      scene(:small) do
        few = list :pebble, capacity: 10, fast: true
        few[0] = 1
      end
      scene(:big) do
        few = list :pebble, capacity: 20
        few[0] = 2
      end
      game_loop do
        most[0] = 1
        pebbles.each { |thing| thing.x += 1 }
        state = 1 - state
        case state
        when 0 then call :small
        when 1 then call :big
        end
      end
    end

    assert_includes message, "`pool :pebble` says `fast: true`"
    refute_includes message, "also declares it"
  end

  # --- lists the build keeps beside an Array ---

  # `sort_by!` works each item's key out into a list of its own, which a frame reads as much as
  # the Array.
  def test_the_keys_an_insisted_array_is_sorted_by_stay_with_it
    rom = build("SORTKEYS") do
      screen :bitmap
      hoard = Array.new(500, 0, fast: true)
      cold = Array.new(7100, 0)
      game_loop do
        hoard.sort_by! { |v| -v }
        cold[3] += 1
      end
    end

    refute_empty moved_of(rom, "cold")
    assert_empty moved_of(rom, "sort_keys")
  end

  BesideDot = Struct.new(:x, :y) { drawn_as :dot }

  # A drawn thing kept by a name after it leaves the Array has its fields copied into lists of
  # their own. They are part of the pool, so they are in the memory its `fast:` asks for.
  def test_the_removed_things_of_a_drawn_array_are_where_its_fast_asks
    rom = build("GONEDOT") do
      screen :tiled
      image :dot, "#" => :white do
        "########\n" * 8
      end
      dots = Array.new(capacity: 100, fast: false)
      kept = nil
      n = 0
      game_loop do
        n += 1
        dots << BesideDot.new(n, n) if dots.size < 3
        dots.each { |dot| kept = dot if n == 4 }
        dots.shift if dots.size == 3
        kept.x += 1 if n > 4
      end
    end

    assert_equal 2, moved_of(rom, "gone_").size
  end

  def test_the_advice_offers_no_narrower_width_for_fractions
    message = refusal_of("FRACWIDE") do
      screen :bitmap
      speeds = Array.new(9000, 0.5, fast: true)
      at = 0
      game_loop do
        at += 1
        speeds[at % 8] += 0.5
      end
    end

    assert_includes message, "use a smaller capacity. Or remove `fast: true`"
  end

  # Words beside numbers keep a whole word each, whatever `width:` says.
  def test_the_advice_offers_no_narrower_width_for_words_beside_numbers
    message = refusal_of("MIXWIDE") do
      screen :bitmap
      names = Array.new(9000, 0, fast: true)
      names[0] = "hi"
      at = 0
      game_loop do
        at += 1
        names[at % 8] = at
      end
    end

    assert_includes message, "use a smaller capacity. Or remove `fast: true`"
  end

  # An Array made as the game plays takes a `width:` for whole numbers alone.
  def test_the_advice_offers_no_narrower_width_for_flags_made_as_the_game_plays
    message = refusal_of("FLAGWIDE") do
      screen :bitmap
      at = 0
      game_loop do
        flags = Array.new(9000, false, fast: true)
        at += 1
        flags[at % 8] = true
      end
    end

    assert_includes message, "use a smaller capacity. Or remove `fast: true`"
  end

  # No game reaches a list that was moved though the quick memory has the bytes for it, so the
  # state is made by hand: a claim in the roomy memory of a list marked `fast: true`.
  def test_an_insisted_list_in_the_slow_memory_stops_the_build_as_a_fault_of_the_library
    insisted = VBlank::IR::Backends::GBA::InsistedLists.new(names: %i[hoard], lines: {}, arrays: {}, parts: {},
                                                          fixed: [])
    moved = VBlank::IR::Backends::GBA::Memory::Claim.new(:roomy, 4000, VBlank::IR::Backends::GBA::Memory::Purpose.list(:hoard))
    message = insisted.refusal(claims: [moved], left: 10_000, refused: [], layouts: {}, counter_owner: ->(_) {})

    assert_includes message, "`list :hoard`"
    assert_includes message, "a fault in VBlank"
  end

  # --- what is kept beside an Array's items ---

  # An Array that may hold nil keeps a list beside its items that says which are nil. It is part of
  # the Array: counted with it, and never named on its own.
  def test_the_nil_marks_of_an_insisted_array_are_counted_and_named_as_the_array
    error = assert_raises(VBlank::BuildError) do
      build("NILMARKS") do
        screen :bitmap
        slots = Array.new(7000, nil, fast: true)
        at = 0
        game_loop do
          at = (at + 1) % 7000
          slots[at] = at
        end
      end
    end

    assert_includes error.message, "The Array `slots` says `fast: true`"
    assert_includes error.message, "It needs 35000 bytes"
    refute_includes error.message, "is_nil"
  end

  def test_the_kind_marks_of_an_insisted_array_are_counted_and_named_as_the_array
    error = assert_raises(VBlank::BuildError) do
      build("KINDMARK") do
        screen :bitmap
        flags = Array.new(7000, true, fast: true)
        at = 0
        game_loop do
          at = (at + 1) % 7000
          flags[at] = at
        end
      end
    end

    assert_includes error.message, "The Array `flags` says `fast: true`"
    assert_includes error.message, "It needs 35000 bytes"
    refute_includes error.message, "_kind"
  end

  def test_the_nil_marks_of_an_insisted_array_made_as_the_game_plays_are_named_as_the_array
    error = assert_raises(VBlank::BuildError) do
      build("MADEMARK") do
        screen :bitmap
        at = 0
        game_loop do
          slots = Array.new(7001, nil, fast: true)
          slots[at] = at
          at += 1
        end
      end
    end

    assert_includes error.message, "The Array `slots` made at `test_roomy_memory.rb:#{line_of('slots = Array.new(7001, nil, fast: true)')}`"
    assert_includes error.message, "It needs 35008 bytes"
    refute_includes error.message, "is_nil"
  end

  # Every Array the refusal names starts its sentence with a capital.
  def test_two_insisted_arrays_that_do_not_fit_together_are_both_named
    error = assert_raises(VBlank::BuildError) do
      build("TWOARRAY") do
        screen :bitmap
        near = Array.new(5000, 0, fast: true)
        far = Array.new(4000, 0, fast: true)
        at = 0
        game_loop do
          at = (at + 1) % 4000
          near[at] = at
          far[at] = at
        end
      end
    end

    assert_includes error.message, "The Array `far` says `fast: true`"
    assert_includes error.message, "The Array `near` (20000 bytes) also says `fast: true`"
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

  # Measured, the lists a routine takes the room of are the ones worth least, and among lists worth
  # the same the ones declared last. Enough of them that an unsteady order of equals would show: the
  # third of them written twice a frame are worth more than the rest.
  private def many_lists_beside_busy_work
    VBlank.game("MANYWORTH", consoles: %i[gba]) do
      screen :bitmap
      lists = Array.new(24) { |k| list(:"worth#{k}", capacity: 300) }
      spin = 0
      func(:busy) do
        BUSY_ROWS.times { |m| BUSY_COLUMNS.times { |k| spin += ADDS_BY_ROUND[(m * BUSY_COLUMNS) + k] } }
      end
      game_loop do
        lists.each_with_index do |one, k|
          one[3] = spin
          one[4] = spin if (k % 3).zero?
        end
        call :busy
      end
    end
  end

  def test_of_lists_worth_the_same_to_keep_the_ones_declared_last_give_way
    built = many_lists_beside_busy_work.build_rom(out: StringIO.new, err: StringIO.new, profile: true).built
    moved = moved_lists(built)
    once = (0...24).reject { |k| (k % 3).zero? }.map { |k| :"worth#{k}" }

    assert_includes built.placement.funcs, :busy
    assert_operator moved.size, :>=, 2, "enough give way for their order to show"
    assert_equal once.last(moved.size).sort, moved.sort
  end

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

    assert_includes error.message, "`list :last` says `fast: true`, which keeps it in the console's quick memory"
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

  # --- a build that moves lists and tries again ---

  # The phases a build of the game reports, by name.
  private def phase_names_of_a_build(fast_code:, &game)
    out = StringIO.new
    VBlank.build("PHASES", console: :gba, code: "BPHS", maker: "01", fast_code: fast_code, out: StringIO.new,
                           err: StringIO.new, progress: VBlank::Messages::Progress.to(out), &game)
    out.string.lines.map { |line| line.strip.split(/\s{2,}/).first }
  end

  def test_a_build_lowered_again_for_its_variables_names_each_phase_once
    names = phase_names_of_a_build(fast_code: false, &two_lists_and_many_numbers)

    assert_includes names, "Compiling"
    assert_equal names.uniq, names
  end

  def test_a_build_measured_again_for_its_variables_names_each_phase_once
    names = phase_names_of_a_build(fast_code: true, &two_lists_and_many_numbers)

    assert_includes names, "Measuring routines"
    assert_equal names.uniq, names
  end

  # --- an insisted list the variables named after it run into ---

  # A list marked `fast: true` of +size+ numbers, another of +second+ where given, and +count+
  # variables. They fit as the lists are placed, and no divide reads the room left after.
  private def marked_lists_and_numbers(size, count, second: nil)
    proc do
      screen :bitmap
      most = list :most, capacity: size, fast: true
      last = list :last, capacity: second, fast: true if second
      Array.new(count) { |i| var :"v#{i}", 0 } # each is a number the game keeps, set at power-on
      game_loop do
        most[0] = 1
        last[0] = 1 if second
      end
    end
  end

  # The build stops at the line of the list +line+ gives, and the capacity its figure leaves
  # room for builds, where one more number does not.
  private def assert_refused_by_name_and_fits_at_the_figure(list, line, &sized)
    asked = sized.call(nil)
    message = refusal_of("FIGURE", &asked)

    assert_includes message, "test_roomy_memory.rb:#{line_of(line)}: `list :#{list}` says `fast: true`"
    free = message[/only (\d+) are free/, 1].to_i
    build("FITS", &sized.call(free / 4))
    assert_raises(VBlank::BuildError) { build("OVER", &sized.call((free / 4) + 1)) }
  end

  def test_an_insisted_list_a_few_variables_run_into_is_refused_by_name
    assert_refused_by_name_and_fits_at_the_figure(:most, "most = list :most, capacity: size, fast: true") do |capacity|
      marked_lists_and_numbers(capacity || 7860, 11)
    end
  end

  def test_an_insisted_list_many_variables_run_into_is_refused_by_name
    assert_refused_by_name_and_fits_at_the_figure(:most, "most = list :most, capacity: size, fast: true") do |capacity|
      marked_lists_and_numbers(capacity || 7600, 310)
    end
  end

  def test_the_later_of_two_insisted_lists_the_variables_run_into_is_refused_by_name
    line = "last = list :last, capacity: second, fast: true if second"
    assert_refused_by_name_and_fits_at_the_figure(:last, line) do |capacity|
      marked_lists_and_numbers(7000, 11, second: capacity || 864)
    end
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
