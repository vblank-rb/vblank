# frozen_string_literal: true

require "test_helper"

require "stringio"

# What a program reserves, against the memory there really is.
#
# The console has two work memories: 32K of quick on-chip RAM and 256K of roomier RAM on a
# chip of its own. A collection can live in either — the framework puts what a frame touches
# in the quick one and lets the rest fall into the roomy one — so a program with a lot of
# state is no longer a build failure just because it will not all fit near to hand. That is
# what this check used to say, and it was the wrong thing to say.
#
# What it still says is the part that is really a ceiling. A variable cannot move: it is
# reached by its distance from the start of the quick memory, which is what makes a read two
# instructions instead of four. And everything together still has to fit in the two memories
# added up.
class TestIRGuardrailIwramBudget < Minitest::Test
  include VBlank::IR::Build

  Guardrails = VBlank::IR::Guardrails
  Budget = Guardrails::Checks::IwramBudget

  # The Advance's memory, which a program that names no console is checked against: the quick
  # memory free for the game once the build has kept its part, and the roomier one beside it.
  ADVANCE = VBlank::Console::ADVANCE
  QUICK_FREE = ADVANCE.free_work_memory_bytes
  ROOMIER = ADVANCE.roomier_memory_bytes

  private def validator
    Guardrails::Validator.new(checks: [Budget.new])
  end

  private def findings_for(program)
    validator.run(program, autofix: false).findings
  end

  # A list whose capacity, in words, is at least +bytes+ of storage — a blunt way to
  # reserve a known amount of memory in a test.
  private def list_of_bytes(name, bytes)
    list_new(name, bytes / Budget::WORD)
  end

  def test_a_program_within_budget_is_not_flagged
    prog = program(
      screen(:bitmap),
      list_new(:trail, 64),
      set(:score, int(0)),
      loop_(wait_vblank, list_push(:trail, int(1)), halt),
    )
    assert_empty findings_for(prog)
  end

  # The one this bead changed. A list past the quick memory used to stop the build. It
  # moves now, and moving is not something to report as a problem.
  def test_a_list_past_the_quick_memory_is_no_longer_a_problem
    prog = program(
      screen(:bitmap),
      list_of_bytes(:huge, QUICK_FREE + (8 * 1024)),
      loop_(wait_vblank, halt),
    )
    assert_empty findings_for(prog), "it goes in the roomier memory instead"
  end

  # A variable only the save memory's loading names takes its word like any other.
  def test_variables_named_only_by_a_save_are_counted
    saved = Array.new((QUICK_FREE / Budget::WORD) + 100) do |i|
      VBlank::IR::SavedVar.new(name: :"kept_#{i}", default: 0, slot: i)
    end
    prog = program(screen(:bitmap), save_init(vars: saved, magic: 1), loop_(wait_vblank, halt))

    assert_equal %i[error], findings_for(prog).map(&:severity)
  end

  def test_past_both_memories_is_a_fatal_error
    prog = program(
      screen(:bitmap),
      list_of_bytes(:huge, QUICK_FREE + ROOMIER + (8 * 1024)),
      loop_(wait_vblank, halt),
    )
    findings = findings_for(prog)
    assert_equal 1, findings.size
    assert findings.first.error?, "past every memory there is would break the ROM"
    assert_equal :huge, findings.first.node.name,
                 "it blames the biggest user — the declaration whose capacity has to shrink"
  end

  def test_the_error_names_the_total_the_memories_and_the_offender
    prog = program(
      screen(:bitmap),
      list_of_bytes(:trail, QUICK_FREE + ROOMIER + (8 * 1024)),
      loop_(wait_vblank, halt),
    )
    message = findings_for(prog).first.message
    assert_match(/list :trail/, message)                          # the offender, by name
    assert_match(/32KB/, message)                                 # the quick memory
    assert_match(/256KB/, message)                                # ...and the roomy one
    assert_match(/#{VBlank::Messages::PlainWords::QUICK_MEMORY}/, message) # said the one way it is said
  end

  # Variables cannot move, so they have their own ceiling and their own explanation. A
  # program whose variables alone fill the quick memory cannot be helped by the other one.
  def test_more_variables_than_the_quick_memory_holds_is_a_fatal_error
    count = (QUICK_FREE / Budget::WORD) + 512
    prog = program(
      screen(:bitmap),
      *count.times.map { |i| set(:"v#{i}", int(0)) },
      loop_(wait_vblank, halt),
    )
    findings = findings_for(prog)
    assert_equal 1, findings.size
    message = findings.first.message
    assert_match(/variable/, message, "it names what is filling the memory")
    assert_match(/cannot/, message, "and says why those cannot move like a list can")
    assert_match(/list/, message, "and what to do instead")
  end

  # A pool's several backing lists collapse into one "pool :name" contributor — the
  # author declared one pool, not five lists.
  def test_a_pool_is_named_as_one_contributor
    # Emulate a pool's storage: two field lists and the list of which slots are live. The
    # field has an underscore in it, which must not be read as part of the pool's name.
    over = QUICK_FREE + ROOMIER + (8 * 1024)
    big = over / (3 * Budget::WORD) # split across three lists
    pool = VBlank::DSL::Pool
    prog = program(
      screen(:tiled),
      list_new(pool.field_list(:enemy, :x), big),
      list_new(pool.field_list(:enemy, :walk_timer), big),
      list_new(pool.active_list(:enemy), big),
      loop_(wait_vblank, halt),
    )
    message = findings_for(prog).first.message
    assert_match(/pool :enemy\b/, message)
    refute_match(/pool :enemy_walk/, message)
    refute_match(/__pool/, message) # the raw storage names never leak to the person
  end

  # A save_data record keeps lists of its own under names the build made up — the biggest a
  # buffer as big as what it keeps, twice over. The author wrote `save_data :file`, so that is
  # who is named, and the fix said is one the author can do: a record has no capacity to shrink.
  def test_a_save_records_lists_are_named_as_the_record
    stage = VBlank::Messages::MadeNames.make(:save_record, record: "file", piece: "stage")
    prog = program(
      screen(:bitmap),
      list_of_bytes(stage, QUICK_FREE + ROOMIER + (8 * 1024)),
      loop_(wait_vblank, halt),
    )
    message = findings_for(prog).first.message
    assert_match(/save_data :file/, message)
    refute_match(/__save/, message)
    assert_match(/keep fewer variables and lists in it/, message)
  end

  # End to end through the DSL: a program past every memory there is stops the build with
  # the friendly error on the err stream (a fatal guardrail raises ROMError).
  def test_the_build_stops_on_a_program_past_every_memory
    err = StringIO.new
    error = assert_raises(VBlank::ROMError) do
      VBlank.build("BIG", console: :gba, code: "BBIG", maker: "01", out: StringIO.new, err: err) do
        screen :bitmap
        list :trail, capacity: 100_000 # ~400KB of slots, past both memories together
        game_loop { wait_vblank }
      end
    end
    assert_match(/problem/i, error.message)
    assert_match(/list :trail/, err.string)
  end

  # A cold collection can only be in the roomier memory. Two pools too big for the quick memory
  # are kept out of it, so together they must fit the roomier memory alone, however much of the
  # quick memory is free. Each fits; the two do not, and the build says so before it lays them out.
  def test_the_build_stops_on_cold_pools_past_the_roomier_memory
    err = StringIO.new
    error = assert_raises(VBlank::ROMError) do
      VBlank.build("COLD", console: :gba, out: StringIO.new, err: err) do
        pool :left, a: 0, b: 0, c: 0, d: 0, capacity: 5400
        pool :right, a: 0, b: 0, c: 0, d: 0, capacity: 5400
        game_loop { wait_vblank }
      end
    end
    assert_match(/problem/i, error.message)
    assert_match(/pool :(left|right)/, err.string, "it names the biggest of them")
    assert_match(/out of the #{VBlank::Messages::PlainWords::QUICK_MEMORY}/o, err.string,
                 "the cold collections' finding, not the one for both memories")
  end

  # A list the game shifts from takes more than its capacity on the Advance: its slots are rounded
  # up to a power of two, so its wrap is one step. 40,000 words is about 156KB asked for and 256KB
  # of slots taken, which with its two counters is past the roomier memory.
  def test_a_cold_list_the_game_shifts_from_is_counted_at_the_room_it_takes
    prog = program(
      screen(:bitmap),
      list_new(:queue, 40_000, fast: false),
      loop_(wait_vblank, list_push(:queue, int(1)), list_drop(:queue, from: :front), halt),
    )
    plain = program(
      screen(:bitmap),
      list_new(:queue, 40_000, fast: false),
      loop_(wait_vblank, list_push(:queue, int(1)), halt),
    )

    assert_match(/list :queue \(256(\.0)?KB\)/, findings_for(prog).first&.message.to_s)
    assert_empty findings_for(plain), "the same list never shifted takes what it asks for"
  end

  # Two cold lists that each fit the roomier memory and together are past it, but under the two
  # memories added up. Cold or not is all that differs between the programs below.
  private def two_lists_past_the_roomier_memory(fast:, console: nil)
    half = (ROOMIER / 2) + 1024
    program(
      screen(:bitmap),
      list_new(:near, half / Budget::WORD, fast: fast),
      list_new(:far, (half / Budget::WORD) + 16, fast: fast),
      loop_(wait_vblank, halt),
      console: console,
    )
  end

  def test_cold_lists_past_the_roomier_memory_are_a_fatal_error_naming_the_biggest
    findings = findings_for(two_lists_past_the_roomier_memory(fast: false))

    assert_equal 1, findings.size
    assert findings.first.error?
    assert_equal :far, findings.first.node.name, "it blames the biggest, at its own line"
    assert_match(/list :far/, findings.first.message)
    assert_match(/out of the #{VBlank::Messages::PlainWords::QUICK_MEMORY}/o, findings.first.message)
    assert_match(/`fast: false`/, findings.first.message, "it says which lists are kept out")
    assert_match(/roomier memory/, findings.first.message)
  end

  def test_the_same_lists_not_marked_cold_can_share_the_quick_memory
    assert_empty findings_for(two_lists_past_the_roomier_memory(fast: nil))
  end

  # The Super Nintendo's build places every list itself and reads no `fast:`, so cold lists are
  # counted with the rest against all its work RAM.
  def test_cold_lists_are_not_held_to_the_roomier_memory_alone_on_the_super_nintendo
    snes = VBlank::Console::SUPER_NINTENDO
    half = (snes.roomier_memory_bytes / 2) + 512
    prog = program(
      screen(:tiled),
      list_new(:near, half / Budget::WORD, fast: false),
      list_new(:far, half / Budget::WORD, fast: false),
      loop_(wait_vblank, halt),
      console: :snes,
    )

    assert_empty findings_for(prog)
  end

  # What the build keeps in the roomier memory for itself is counted too. Two cold pools that fit
  # the roomier memory alone, in a game that plays a recording: the sound mixer's buffers are
  # there as well, and then the pools do not fit. The same pools in a silent game build.
  private def cold_pools_game(sound:)
    proc do
      if sound
        enable_sound
        boom = sample :boom, pcm: [0, 10, 20, 30, -10] * 100, rate: 8000
      end
      pool :left, a: 0, b: 0, c: 0, d: 0, capacity: 5240
      pool :right, a: 0, b: 0, c: 0, d: 0, capacity: 5240
      game_loop { boom&.play }
    end
  end

  def test_the_sound_mixers_buffers_leave_less_of_the_roomier_memory_for_cold_pools
    err = StringIO.new
    assert_raises(VBlank::ROMError) do
      VBlank.build("COLDSOUND", console: :gba, out: StringIO.new, err: err, &cold_pools_game(sound: true))
    end
    assert_match(/sound mixer's buffers/, err.string)
    assert_match(/pool :(left|right)/, err.string)

    VBlank.build("COLDQUIET", console: :gba, out: StringIO.new, err: StringIO.new, &cold_pools_game(sound: false))
  end

  # A number no slot narrower than a word holds, put in the list +name+: the Color keeps a list
  # that only ever holds small numbers in a byte each, and the check counts it so.
  private def whole_number_in(name) = list_push(name, 1_000_000)

  # A game for the color is checked against the color's memory: 8K, every variable and list in
  # it, and no roomier memory beside it. A list the Advance would hold without a word is too big.
  def test_a_color_program_past_the_colors_memory_is_a_fatal_error
    prog = program(
      screen(:tiled),
      list_of_bytes(:trail, 9 * 1024),
      whole_number_in(:trail),
      loop_(wait_vblank, halt),
      console: :gbc,
    )
    findings = findings_for(prog)
    assert_equal 1, findings.size
    assert findings.first.error?
    message = findings.first.message
    assert_match(/list :trail/, message)
    assert_match(/Game Boy Color/, message)
    assert_match(/8KB/, message)
    refute_match(/256KB/, message, "the Advance's roomier memory is not the Color's")
  end

  # The whole may fit while one list does not: a list is kept whole in one half of the Color's
  # work memory, and the banked half, the larger, holds 4K. The build check says so at the line
  # that declares the list.
  def test_a_color_list_too_big_for_either_half_is_an_error_at_its_line
    prog = program(
      screen(:tiled),
      list_of_bytes(:trail, 5 * 1024),
      whole_number_in(:trail),
      loop_(wait_vblank, halt),
      console: :gbc,
    )
    findings = findings_for(prog)

    assert_equal 1, findings.size
    assert findings.first.error?
    assert_equal :trail, findings.first.node.name
    assert_match(/list :trail/, findings.first.message)
    assert_match(/Game Boy Color/, findings.first.message)
    assert_match(/4KB/, findings.first.message)
  end

  def test_a_color_list_that_fits_a_half_is_not_flagged
    prog = program(
      screen(:tiled),
      list_of_bytes(:trail, 3 * 1024),
      loop_(wait_vblank, halt),
      console: :gbc,
    )
    assert_empty findings_for(prog)
  end

  # Two lists of 3K are less than the whole, but neither fits in the always-there half, and the
  # banked half holds only one of them: the second is blamed at its line.
  def test_a_color_list_with_no_half_left_to_hold_it_is_an_error_at_its_line
    prog = program(
      screen(:tiled),
      list_of_bytes(:trail, 3 * 1024),
      list_of_bytes(:tail, 3 * 1024),
      whole_number_in(:trail),
      whole_number_in(:tail),
      loop_(wait_vblank, halt),
      console: :gbc,
    )
    findings = findings_for(prog)

    assert_equal [:tail], findings.map { |finding| finding.node.name }
    assert_match(/list :tail/, findings.first.message)
    assert_match(/lists before it fill the parts/, findings.first.message)
  end

  # What the Color's runtime keeps for a game that fades is the game's memory too: a game left
  # 50 bytes by the old count has 46 short once the color tables for fades are taken out. Two
  # lists, since no one list may pass the larger half: the first fills the always-there half but
  # for +bytes_free+, and the second the banked half (each list keeps two words beside its slots).
  private def color_game_with_list_leaving_free(bytes_free, *extra)
    color = VBlank::Console::COLOR
    always_there = color.free_work_memory_bytes - color.largest_list_bytes
    program(
      screen(:tiled),
      list_of_bytes(:tail, always_there - bytes_free - (2 * Budget::WORD)),
      list_of_bytes(:trail, color.largest_list_bytes - (2 * Budget::WORD)),
      whole_number_in(:tail),
      whole_number_in(:trail),
      *extra,
      loop_(wait_vblank, halt),
      console: :gbc,
    )
  end

  def test_a_color_game_that_fades_is_counted_with_the_fades_tables
    assert_empty findings_for(color_game_with_list_leaving_free(50)), "fits by the old count"

    findings = findings_for(color_game_with_list_leaving_free(50, fade(toward: :black, amount: 50)))

    assert_equal 1, findings.size
    assert findings.first.error?
    assert_match(/color tables for fades/, findings.first.message)
    assert_match(/keeps about 96B of the work memory/, findings.first.message)
  end

  def test_a_color_game_that_fades_with_room_for_the_tables_is_not_flagged
    assert_empty findings_for(color_game_with_list_leaving_free(200, fade(toward: :black, amount: 50)))
  end

  # On the Color variables share the one memory with the lists, so fewer of them is a fix too.
  def test_a_color_program_with_too_many_variables_is_told_to_use_fewer
    count = (VBlank::Console::COLOR.free_work_memory_bytes / Budget::WORD) + 64
    prog = program(
      screen(:tiled),
      *Array.new(count) { |i| set(:"v#{i}", int(0)) },
      # Counting up with no end, so no variable is shown to fit a byte or two, which the Color keeps in fewer bytes.
      loop_(wait_vblank, *Array.new(count) { |i| add(:"v#{i}", int(1)) }, halt),
      console: :gbc,
    )
    message = findings_for(prog).first.message
    assert_match(/variables/, message, "it names what is filling the memory")
    assert_match(/fewer variables/, message)
  end

  # The Super Nintendo's variables can move: what its first 8K cannot hold goes further on in
  # work RAM, reached by a whole address. So 2,000 variables, twice what that 8K holds, are not
  # refused there, while the same many past the Advance's quick memory still are.
  private def many_variables(count, console)
    program(screen(:tiled), *Array.new(count) { |i| set(:"v#{i}", int(0)) }, loop_(wait_vblank, halt),
            console: console)
  end

  def test_a_super_nintendo_program_with_variables_past_its_first_8k_is_not_flagged
    assert_empty findings_for(many_variables(2000, :snes))
  end

  def test_an_advance_program_with_variables_past_its_quick_memory_is_still_flagged
    findings = findings_for(many_variables((QUICK_FREE / Budget::WORD) + 512, :gba))

    assert_equal 1, findings.size
    assert_match(/cannot/, findings.first.message)
  end

  def test_a_super_nintendo_program_past_all_its_work_ram_is_told_to_use_fewer_variables
    snes = VBlank::Console::SUPER_NINTENDO
    count = ((snes.free_work_memory_bytes + snes.roomier_memory_bytes) / Budget::WORD) + 64
    message = findings_for(many_variables(count, :snes)).first.message

    assert_match(/both are full/, message)
    assert_match(/fewer variables/, message)
  end

  def test_running_out_of_memory_names_the_variables_with_no_var_line
    err = StringIO.new
    assert_raises(VBlank::ROMError) do
      VBlank.build("FULL", console: :gbc, out: StringIO.new, err: err) do
        lives = 3
        a = 1
        b = 2
        fillers = Array.new(2200) { |i| var :"filler#{i}", 0 } # `var`: hidden names the message must leave out
        game_loop do
          fillers.each_index { |at| fillers[at] += 1 }
          lives -= 1
          a, b = b, a
        end
      end
    end

    assert_includes err.string, "`lives`"
    assert_includes err.string, "1 hidden variable"
    refute_includes err.string, "`filler0`"
  end

  # A game a few words short of the Color's memory, whose loop reads 8 items before its own step
  # moves past them: each keeps the number of its line in a copy, as Ruby's does, and those copies
  # run the game out. The error names the line, what its copies cost, and how to write the Ruby so
  # it needs none. The same game reading each item before the move fits. (A name read before the
  # next one is made shares a copy, so the game keeps all 8 names until the move.)
  def test_running_out_of_memory_through_copies_names_their_line_and_the_change_that_needs_none
    fillers = (VBlank::Console::COLOR.free_work_memory_bytes / Budget::WORD) - 2
    err = StringIO.new
    assert_raises(VBlank::ROMError) do
      VBlank.build("COPIES", console: :gbc, out: StringIO.new, err: err) do
        def bump(number) = number + 1

        packed = table :packed, [10, 20, 30], width: :byte
        at = 0
        total = 0
        counters = Array.new(fillers) { |i| var :"filler#{i}", 0 } # `var`: a name each, to fill the memory
        game_loop do
          counters.each_index { |at| counters[at] += 1 }
          one = packed[at]
          two = packed[at + 1]
          three = packed[at + 2]
          four = packed[at + 3]
          five = packed[at + 4]
          six = packed[at + 5]
          seven = packed[at + 6]
          eight = packed[at + 7]
          at = bump(at)
          total += one + two + three + four + five + six + seven + eight
        end
      end
    end

    copy_line = "test_ir_guardrail_iwram_budget.rb:#{__LINE__ - 14}"
    assert_includes err.string, "8 are copies (8B)"
    assert_includes err.string, "#{copy_line} (1B)"
    assert_includes err.string, "read the name before"
    refute_includes err.string, "`var`."

    VBlank.build("NO COPIES", console: :gbc, out: StringIO.new, err: StringIO.new) do
      def bump(number) = number + 1

      packed = table :packed, [10, 20, 30], width: :byte
      at = 0
      total = 0
      counters = Array.new(fillers) { |i| var :"filler#{i}", 0 } # `var`: a name each, to fill the memory
      game_loop do
        counters.each_index { |at| counters[at] += 1 }
        total += packed[at] + packed[at + 1] + packed[at + 2] + packed[at + 3] +
                 packed[at + 4] + packed[at + 5] + packed[at + 6] + packed[at + 7]
        at = bump(at)
      end
    end
  end

  def test_a_color_program_within_the_colors_memory_is_not_flagged
    prog = program(
      screen(:tiled),
      list_of_bytes(:trail, 2 * 1024),
      loop_(wait_vblank, halt),
      console: :gbc,
    )
    assert_empty findings_for(prog)
  end

  # End to end: the Color's build stops on the check, before its cartridge is laid out.
  def test_the_color_build_stops_on_a_program_past_its_memory
    err = StringIO.new
    assert_raises(VBlank::ROMError) do
      VBlank.build("BIGGBC", console: :gbc, out: StringIO.new, err: err) do
        screen :bitmap
        trail = list :trail, capacity: 4000 # about 16KB of slots, twice what the Color has
        trail.push 1_000_000
        game_loop { pixel 0, 0, :red }
      end
    end
    assert_match(/list :trail/, err.string)
    assert_match(/Game Boy Color/, err.string)
  end

  # A realistic-sized program builds unaffected — the guardrail only speaks on genuine
  # overflow, never on an ordinary game's handful of vars, lists, and a pool.
  def test_a_realistic_program_builds_unaffected
    err = StringIO.new
    VBlank.build("GAME", console: :gba, code: "BGME", maker: "01", out: StringIO.new, err: err) do
      screen :tiled
      image(:ufo, "#" => :green) { "########\n" * 8 }
      enemies = pool :enemy, x: 0, y: 0, hp: 3, capacity: 32, image: :ufo
      score = 0
      list :shots, capacity: 16
      game_loop do
        wait_vblank
        score += 1 # a write, so that score is a number the game keeps
        enemies.each { |e| e.y += 1 }
      end
    end
    refute_match(/#{VBlank::Messages::PlainWords::QUICK_MEMORY}/, err.string,
                 "an ordinary game is nowhere near the budget")
  end
end
