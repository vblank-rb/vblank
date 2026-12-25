# frozen_string_literal: true

require "test_helper"
require "stringio"

# `list :name, capacity: N` — a bounded, ordered collection whose length changes
# at run time. Assert its behavior through the reference interpreter (the oracle):
# build a small program that pushes, drops, indexes, and iterates, then read the
# variables it leaves behind. Overflow / underflow / out-of-range surface as
# friendly ProgramErrors, checked headlessly.
class TestList < Minitest::Test
  Build = VBlank::IR::Build

  # Run a DSL block through the interpreter and hand back the finished run, so a
  # test can read `interpret { ... }[:var]`. The block runs in the builder's
  # context. (Not named `run` — that would shadow Minitest::Test#run.)
  private def interpret(&block)
    builder = Builder.new
    builder.instance_eval(&block)
    builder.finalize_program
    game_player.run(builder.program)
  end

  # --- reading back what was pushed ---

  def test_push_then_read_by_index
    result = interpret do
      body = list :body, capacity: 8
      body.push 10
      body.push 20
      body.push 30
      a = 0
      b = 0
      c = 0
      game_loop do
        a = body[0]
        b = body[1]
        c = body[2]
        halt
      end
    end

    assert_equal 10, result[:a]
    assert_equal 20, result[:b]
    assert_equal 30, result[:c]
  end

  def test_length_tracks_pushes_and_drops
    result = interpret do
      body = list :body, capacity: 8
      body.push 1
      body.push 2
      body.push 3
      after_pushes = 0
      after_shift = 0
      after_pop = 0
      game_loop do
        after_pushes = body.length
        body.shift
        after_shift = body.length
        body.pop
        after_pop = body.length
        halt
      end
    end

    assert_equal 3, result[:after_pushes]
    assert_equal 2, result[:after_shift]
    assert_equal 1, result[:after_pop]
  end

  def test_shift_drops_the_oldest
    result = interpret do
      body = list :body, capacity: 8
      body.push 10
      body.push 20
      body.push 30
      body.shift # drops 10
      first = 0
      len = 0
      game_loop do
        first = body.first
        len = body.length
        halt
      end
    end

    assert_equal 20, result[:first], "the front is now the second item pushed"
    assert_equal 2, result[:len]
  end

  def test_pop_drops_the_newest
    result = interpret do
      body = list :body, capacity: 8
      body.push 10
      body.push 20
      body.push 30
      body.pop # drops 30
      last = 0
      len = 0
      game_loop do
        last = body.last
        len = body.length
        halt
      end
    end

    assert_equal 20, result[:last], "the back is now the second-to-last item pushed"
    assert_equal 2, result[:len]
  end

  def test_index_assignment_overwrites_a_slot
    result = interpret do
      body = list :body, capacity: 8
      body.push 10
      body.push 20
      body.push 30
      body[1] = 99
      a = 0
      b = 0
      c = 0
      game_loop do
        a = body[0]
        b = body[1]
        c = body[2]
        halt
      end
    end

    assert_equal [10, 99, 30], [result[:a], result[:b], result[:c]]
  end

  # --- iterating ---

  def test_each_visits_every_item_front_to_back
    result = interpret do
      body = list :body, capacity: 8
      body.push 10
      body.push 20
      body.push 30
      # Copy each item, in order, into a second list — so the order is observable.
      seen = list :seen, capacity: 8
      s0 = 0
      s1 = 0
      s2 = 0
      count = 0
      game_loop do
        body.each { |cell| seen.push cell }
        s0 = seen[0]
        s1 = seen[1]
        s2 = seen[2]
        count = seen.length
        halt
      end
    end

    assert_equal [10, 20, 30], [result[:s0], result[:s1], result[:s2]]
    assert_equal 3, result[:count]
  end

  def test_each_over_an_empty_list_runs_the_body_no_times
    result = interpret do
      body = list :body, capacity: 8
      ran = 0
      game_loop do
        body.each { |_cell| ran = 1 }
        halt
      end
    end

    assert_equal 0, result[:ran], "the body never runs for an empty list"
  end

  # --- values flow through the coercion boundary ---

  def test_push_and_index_accept_variables_and_value_expressions
    result = interpret do
      v = 42
      body = list :body, capacity: 8
      i = 1
      by_value = 0
      by_symbol = 0
      game_loop do
        v += 1 if pressed(:a) # a write, so that v is a number the game keeps
        i += 1 if pressed(:a) # a write, so that i is a number the game keeps
        body.push v            # push a Value
        body.push :v           # push by variable name (a Symbol)
        by_value = body[i] # index with a Value
        by_symbol = body[:i]
        halt
      end
    end

    assert_equal 42, result[:by_value]
    assert_equal 42, result[:by_symbol]
  end

  # --- capacity ---

  # A list holds what it was asked for, exactly. It used to hold the next power of two up,
  # because its storage was a ring whose index was wrapped with a mask — so `capacity: 3` quietly
  # held four, and the slots nobody planned for came out of the console's 32K. How the storage is
  # arranged is the backend's business; how full the list gets is the author's number.
  def test_a_list_holds_the_capacity_it_was_given_and_no_more
    result = interpret do
      body = list :body, capacity: 3
      body.push 1
      body.push 2
      body.push 3
      len = 0
      game_loop do
        len = body.length
        halt
      end
    end

    assert_equal 3, result[:len], "three fit"
    assert_raises(VBlank::IR::Backends::Reference::ProgramError) do
      interpret do
        body = list :body, capacity: 3
        4.times { |n| body.push n }
        halt
      end
    end
  end

  # Two scenes can each declare a list of one name, with capacities of their own. The list holds
  # what the declaration that made it last says, so the second scene's list is four items long and
  # takes no more, read back and pushed alike.
  def test_a_list_declared_again_holds_the_capacity_of_the_last_declaration
    builder = Builder.new
    builder.instance_eval do
      n = 0
      kept = 0
      far = 0
      at = 6
      scene(:big) do
        list :marks, capacity: 8, full_of: 0
        rows = list :rows, capacity: 8, full_of: 0
        rows[at] = 7
        far = rows[at]
        n = 1
      end
      scene(:small) do
        marks = list :marks, capacity: 4, full_of: 0
        list :rows, capacity: 4, full_of: 0
        marks[1] = -5
        kept = marks.length
        n = 2
      end
      scene(:emptied) do
        marks = list :marks, capacity: 4
        3.times { |item| marks.push item }
        kept = marks.length
        n = 3
      end
      game_loop do
        at += 1 if pressed(:a) # a write, so that at is a number the game keeps
        call({ 0 => :big, 1 => :small, 2 => :emptied, 3 => :big }, number: n)
      end
    end
    builder.finalize_program
    player = game_player
    seen = []
    player.each_vblank { seen << [player[:kept], player.list(:marks), player[:far], player.list(:rows).length] }
    player.run(builder.program, frames: 5)

    assert_equal [[0, [0] * 8, 7, 8], [4, [0, -5, 0, 0], 7, 4], [3, [0, 1, 2], 7, 4], [3, [0] * 8, 7, 8]], seen.drop(1),
                 "each pass's length and items, as the scenes big, small, emptied and big again left them"
  end

  def test_pushing_past_capacity_raises_a_friendly_error
    err = assert_raises(Reference::ProgramError) do
      interpret do
        body = list :body, capacity: 2
        body.push 1
        body.push 2
        body.push 3 # capacity is 2 — overflow
        halt
      end
    end
    assert_match(/full/i, err.message)
  end

  # --- friendly errors on misuse ---

  def test_shifting_an_empty_list_raises
    err = assert_raises(Reference::ProgramError) do
      interpret do
        body = list :body, capacity: 4
        body.shift
        halt
      end
    end
    assert_match(/empty/i, err.message)
  end

  def test_popping_an_empty_list_raises
    err = assert_raises(Reference::ProgramError) do
      interpret do
        body = list :body, capacity: 4
        body.pop
        halt
      end
    end
    assert_match(/empty/i, err.message)
  end

  def test_indexing_out_of_range_raises
    err = assert_raises(Reference::ProgramError) do
      interpret do
        body = list :body, capacity: 8
        body.push 10
        oops = 0
        game_loop do
          oops = body[5] # only index 0 exists
          halt
        end
      end
    end
    assert_match(/out of range/i, err.message)
  end

  def test_writing_out_of_range_raises
    err = assert_raises(Reference::ProgramError) do
      interpret do
        body = list :body, capacity: 8
        body.push 10
        body[3] = 7 # only index 0 exists
        halt
      end
    end
    assert_match(/out of range/i, err.message)
  end

  # The index a variable holds, read where the variable is rather than worked out first, and past
  # the end in its high half too.
  def test_indexing_out_of_range_by_a_variable_raises
    [3, 70_000, -1].each do |far|
      err = assert_raises(Reference::ProgramError) do
        interpret do
          body = list :body, capacity: 8, width: :half
          body.push 10
          at = far
          oops = 0
          game_loop do
            at += 1 if pressed(:a) # a write, so that at is a number the game keeps
            oops = body[at]
            halt
          end
        end
      end
      assert_match(/out of range/i, err.message, "reading at #{far}")
    end
  end

  def test_writing_out_of_range_by_a_variable_raises
    [3, 70_000].each do |far|
      err = assert_raises(Reference::ProgramError) do
        interpret do
          body = list :body, capacity: 8
          body.push 10
          at = far
          game_loop do
            at += 1 if pressed(:a) # a write, so that at is a number the game keeps
            body[at] = at + 1
            halt
          end
        end
      end
      assert_match(/out of range/i, err.message, "writing at #{far}")
    end
  end

  # A list made full and never pushed to or dropped from always holds its capacity; reading past it,
  # by a number or a variable, still stops the game.
  def test_indexing_a_full_list_past_its_capacity_raises
    [4, 70_000, -1].each do |far|
      err = assert_raises(Reference::ProgramError) do
        interpret do
          row = list :row, capacity: 4, full_of: 3
          at = far
          oops = 0
          game_loop do
            at += 1 if pressed(:a) # a write, so that at is a number the game keeps
            oops = row[at]
            halt
          end
        end
      end
      assert_match(/out of range/i, err.message, "reading at #{far}")
    end
  end

  # Set before the list is made, which only the IR can say: the list is empty until then, so the game
  # stops, though the list made after is full.
  def test_setting_a_full_list_before_it_is_made_raises
    err = assert_raises(Reference::ProgramError) do
      game_player.run(Build.program(Build.list_set(:early, 1, 7), Build.list_new(:early, 4, full_of: 0), Build.halt))
    end
    assert_match(/out of range/i, err.message)
  end

  # Read at a variable before the list is made: the same, though the index is below the capacity the
  # list is made with.
  def test_reading_a_full_list_at_a_variable_before_it_is_made_raises
    err = assert_raises(Reference::ProgramError) do
      game_player.run(Build.program(Build.set(:at, 1), Build.set(:got, Build.list_get(:early, Build.var_ref(:at))),
                                    Build.list_new(:early, 4, full_of: 0), Build.halt))
    end
    assert_match(/out of range/i, err.message)
  end

  # A full list read at an index known to stay inside it, a mask, a remainder or a loop's count, reads
  # the slot it names; one whose mask or remainder reaches past the list still stops the game, as does
  # a remainder by a number below nought, which is nought or below.
  def test_reading_a_full_list_at_a_mask_a_remainder_or_a_count
    result = interpret do
      row = list :row, capacity: 8, width: :byte, full_of: 0
      8.times { |n| row[n] = (n * 3) - 4 }
      at = 13
      masked = 0
      left = 0
      total = 0
      game_loop do
        at += 1 if pressed(:a) # a write, so that at is a number the game keeps
        masked = row[at & 7]
        left = row[at % 6]
        repeat(8) { |n| total += row[n] }
        halt
      end
    end

    assert_equal 11, result[:masked], "13 & 7 is 5"
    assert_equal(-1, result[:left], "13 % 6 is 1")
    assert_equal 52, result[:total]
    { "at & 15" => ->(row, at) { row[at & 15] }, "at % 9" => ->(row, at) { row[at % 9] },
      "at % -3" => ->(row, at) { row[at % -3] } }.each do |how, read|
      err = assert_raises(Reference::ProgramError, how) do
        interpret do
          row = list :row, capacity: 8, full_of: 0
          at = 8
          oops = 0
          game_loop do
            at += 1 if pressed(:a) # a write, so that at is a number the game keeps
            oops = read.call(row, at)
            halt
          end
        end
      end
      assert_match(/out of range/i, err.message, how)
    end
  end

  def test_using_a_list_before_it_is_created_raises
    # Built straight from the IR: the DSL can't express this (a handle only comes
    # from `list`), but a stray push must still fail loudly rather than silently.
    err = assert_raises(Reference::ProgramError) do
      game_player.run(Build.program(Build.list_push(:ghost, 1), Build.halt))
    end
    assert_match(/before it was created/i, err.message)
  end

  # --- Build-level: the constructors and the capacity rule ---

  class BuildContract < Minitest::Test
    Build = VBlank::IR::Build

    def test_list_new_stores_the_capacity_it_was_given
      assert_equal 3, Build.list_new(:x, 3).capacity
      assert_equal 100, Build.list_new(:x, 100).capacity
    end

    # The rounding is still here, and is still the rule every backend shares — but what it
    # decides now is how much room a backend sets aside for a list it wraps an index into,
    # not how many items the list holds.
    def test_round_up_capacity_covers_the_boundaries
      {
        1 => 1, 2 => 2, 3 => 4, 4 => 4, 5 => 8,
        8 => 8, 9 => 16, 100 => 128, 256 => 256
      }.each do |requested, rounded|
        assert_equal rounded, Build.round_up_capacity(requested),
                     "#{requested} rounds up to #{rounded}"
      end
    end

    def test_capacity_must_be_a_positive_whole_number
      assert_raises(ArgumentError) { Build.list_new(:x, 0) }
      assert_raises(ArgumentError) { Build.list_new(:x, -4) }
    end

    def test_list_drop_direction_must_be_front_or_back
      assert Build.list_drop(:x, from: :front)
      assert Build.list_drop(:x, from: :back)
      assert_raises(ArgumentError) { Build.list_drop(:x, from: :sideways) }
    end
  end

  # --- a slot narrower than a whole number ----------------------------------------------
  #
  # A list slot is a whole 32-bit number unless it is told otherwise, and almost nothing a
  # game keeps in one needs that much: a direction, a state number, a countdown, a flag. The
  # point of asking for less is the memory, so what these check is that a narrow slot holds
  # what it says it holds and hands the same number back that the console would.

  def test_a_byte_slot_holds_a_number_that_fits_it
    result = interpret do
      hurt = list :hurt, capacity: 8, width: :byte
      hurt.push 0
      hurt.push 100
      hurt.push 127
      a = 0
      b = 0
      c = 0
      game_loop do
        a = hurt[0]
        b = hurt[1]
        c = hurt[2]
        halt
      end
    end

    assert_equal [0, 100, 127], [result[:a], result[:b], result[:c]]
  end

  # A narrow slot goes below nothing without being asked, and this is the case it exists for:
  # a countdown is taken down first and tested second, so it really does hold a negative
  # number while the test runs. A slot that could not hold one would read -4 back as 252 and
  # the test would never fire — which is a game that silently stops working, not an error.
  def test_a_countdown_can_go_below_nothing_in_a_byte_slot
    result = interpret do
      wait = list :wait, capacity: 4, width: :byte
      wait.push 3
      wait[0] = wait[0] - 7
      a = 0
      b = 0
      game_loop do
        a = wait[0]
        b = 1 if wait[0] <= 0
        halt
      end
    end

    assert_equal(-4, result[:a], "three take seven is below nothing and the slot holds it")
    assert_equal 1, result[:b], "so the countdown's own test fires"
  end

  # A number too big for its slot keeps the low bits, which is what the console's byte store
  # does. Silently, because there is nothing else a store can do — what stops it being a trap
  # is that both backends drop exactly the same bits.
  def test_a_number_too_big_for_a_byte_slot_keeps_the_low_bits
    result = interpret do
      hurt = list :hurt, capacity: 4, width: :byte
      hurt.push 200
      hurt.push 300
      a = 0
      b = 0
      game_loop do
        a = hurt[0]
        b = hurt[1]
        halt
      end
    end

    assert_equal(-56, result[:a], "200 does not fit a byte that can go below nothing")
    assert_equal 44, result[:b], "300 is 256 and 44, and the 256 does not fit"
  end

  # There is no way to ask for a slot that cannot go below nothing, on purpose. A `table` can
  # be asked, because every value in one is known while the cartridge is built; a list's are
  # written while the game runs, so nothing could check the answer was right — and the wrong
  # answer breaks countdowns silently.
  def test_a_narrow_slot_takes_no_signedness_to_get_wrong
    error = assert_raises(ArgumentError) do
      Builder.new.instance_eval { list :body, capacity: 8, width: :byte, signed: false }
    end
    assert_match(/signed/, error.message)
  end

  def test_a_half_slot_holds_more_than_a_byte_can
    result = interpret do
      big = list :big, capacity: 4, width: :half
      big.push 32_767
      big.push(-32_768)
      a = 0
      b = 0
      game_loop do
        a = big[0]
        b = big[1]
        halt
      end
    end

    assert_equal 32_767, result[:a]
    assert_equal(-32_768, result[:b])
  end

  # The whole point, asserted: a narrow list really is smaller in the console's memory. Read
  # off the backend's own allocator rather than inferred, so nothing can claim the saving
  # without making it.
  def test_a_narrow_list_takes_less_of_the_consoles_memory
    used = { word: nil, half: nil, byte: nil }.keys.to_h do |width|
      builder = Builder.new
      builder.instance_eval do
        list :room, capacity: 256, width: width
        halt
      end
      builder.finalize_program
      backend = GBA.new
      backend.lower(builder.program)
      [width, backend.iwram_report.used_bytes]
    end

    assert_equal 256 * 3, used[:word] - used[:byte], "a byte slot saves three of every four"
    assert_equal 256 * 2, used[:word] - used[:half], "and a half slot saves two"
  end

  # Many numbers fill the part of the console's memory that is always in view, so the last of
  # them are kept further on. A painted screen still keeps every number right.
  def test_a_painted_game_keeps_every_number_when_it_has_many
    builder = Builder.new
    builder.instance_eval do
      screen :bitmap
      seen = list :seen, capacity: 120
      # `var`: the numbers are kept in the order declared, so `count` is one of the last.
      90.times { |i| var :"spare#{i}", i }
      count = var :count, 0
      game_loop do
        clear_screen :black
        count += 1
        seen.push count
        fill_rect 8, 8, 16, 8, :white
      end
    end
    builder.finalize_program
    run = game_player.run(builder.program, frames: 6)

    assert_equal 6, run[:count]
    assert_equal [1, 2, 3, 4, 5, 6], run.list(:seen)
  end

  # A list of more than 65,535 slots of a byte is more than the work memory of the Color, the
  # Genesis or the Super Nintendo holds in one piece, so each build stops, naming the list, rather
  # than keeping a count too big for its header. The consoles that hold one play it as the
  # interpreter does (LongListTests, test/long_list_tests.rb).
  def test_a_list_of_more_than_65535_slots_is_refused_where_the_memory_cannot_hold_it
    %i[gbc genesis snes].each do |console|
      err = StringIO.new
      error = assert_raises(VBlank::BuildError, console.to_s) do
        VBlank.build("LONG LIST", console: console, out: StringIO.new, err: err) do
          big = list :big, capacity: 100_000, width: :byte
          game_loop { big.push 1 }
        end
      end
      assert_match(/list :big/, err.string + error.message, console.to_s)
    end
  end

  def test_a_width_the_list_does_not_know_is_refused
    error = assert_raises(ArgumentError) do
      Builder.new.instance_eval { list :body, capacity: 8, width: :nibble }
    end
    assert_match(/:byte, :half, :unsigned_half or :word/, error.message)
  end
end
