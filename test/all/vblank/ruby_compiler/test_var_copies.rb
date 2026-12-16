# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A part that changes the number it is given.
class VarCopyPart
  attr_accessor :x

  def initialize = @x = 0
  def set(number) = number.store!(9)

  # Gives the parameter another number first, so what it changes after is its own copy.
  def rewrite_then_set(number)
    number += 1
    number.store!(9)
  end
end

# What keeps a part where no local of setup reaches it.
module VarCopyHolder
  class << self
    attr_accessor :part
  end
end

# The same, of a Hash.
module VarCopyHashHolder
  class << self
    attr_accessor :held
  end
end

VarCopyStruct = Struct.new(:n)

# A changing word (`store!`) asked of a place that takes the number of a `var` line's variable, which to Ruby is another
# name for it (RubyCompiler::VarCopies). Changing the place alone would lose the change.
class TestVarCopies < Minitest::Test
  include RubyAnswers

  # Each changes `hp` or `mp` to Ruby, through another name for it.
  REFUSED = {
    "a method's rewritten parameter" => proc { h = var(:hp, 5); part = VarCopyPart.new; game_loop { part.rewrite_then_set(h) } },
    "given after another number" => proc { h = var(:hp, 5); m = 0; game_loop { m += 1; x = 1 + m; x = h; x.store!(7) } },
    "a local of setup" => proc { h = var(:hp, 5); x = 0; game_loop { x = h; x.store!(7) } },
    "one of two" => proc { h = var(:hp, 5); g = var(:mp, 5); m = 0; game_loop { m += 1; x = g; x = h if m > 2; x.store!(7) } },
    "a test's" => proc { h = var(:hp, 5); g = var(:mp, 5); m = 0; game_loop { m += 1; x = m > 2 ? h : g; x.store!(7) } },
    "another number on some passes" => proc { h = var(:hp, 5); m = 0; game_loop { m += 1; x = h; x = 7 if m > 2; x.store!(7) } },
    "a field" => proc { h = var(:hp, 5); part = VarCopyPart.new; game_loop { part.x = h; part.x.store!(7) } },
    "two routines" => proc { h = var(:hp, 5); x = 0; func(:a) { x = h }; func(:b) { x.store!(7) }; game_loop { call :b; call :a } },
    "an Array's item" => proc { h = var(:hp, 5); xs = [1, 2]; game_loop { xs[0] = h; xs.each { |each_number| each_number.store!(7) } } },
    "the bigger" => proc { h = var(:hp, 5); m = 0; game_loop { m += 1; x = [h, m].max; x.store!(7) } },
    "one that may be nil" => proc { h = var(:hp, 5); m = 0; game_loop { m += 1; x = nil; x = h if m > 2; x&.store!(7) } }
  }.freeze

  REFUSED.each do |name, game|
    define_method(:"test_#{name.tr(" '", '__')}_is_refused") do
      refused(name, /`store!` on a place that takes the number of `[hm]p`/, on: :compiled, &game)
    end
  end

  # A place that takes one of several variables, so that a changing word follows the one it holds,
  # is not built: the three games that swap between variables are refused here by name.
  # `increase!` and `decrease!` are changing words as `store!` is: a method that takes the
  # variable and counts it on changes a copy, so the game is refused in the same words.
  INCREASING = {
    "a rewritten parameter's increase!" => proc { at = var(:at, 0); def bump(place); place += 1; place.increase!(1); end; game_loop { at.store!(0); bump(at) } },
    "a parameter rewritten on one branch after the increase!" => proc {
      at = var(:at, 0)
      k = 0
      def bump(place, number)
        place.increase!(1)
        place = 50 if number.odd?
        place
      end
      game_loop { bump(at, k); k += 1 }
    },
    "a parameter rewritten on one branch before the increase!" => proc {
      at = var(:at, 0)
      other = var(:other, 10)
      k = 0
      def bump(place, alt, number)
        place = alt if number.odd?
        place.increase!(1)
      end
      game_loop { bump(at, other, k); k += 1 }
    },
    "a field given the variable as the game plays" => proc {
      at = var(:at, 0)
      other = var(:other, 0)
      k = 0
      holder = VarCopyPart.new
      holder.x = at
      game_loop do
        holder.x = other if k == 2
        holder.x.increase!(1)
        k += 1
      end
    },
    "a local's increase!" => proc { at = var(:at, 0); game_loop { x = 0; x = at if x == 0; x.increase!(2) } }
  }.freeze

  INCREASING.each do |name, game|
    define_method(:"test_#{name.tr(" '!", '___')}_is_refused") do
      refused(name, /`(?:increase|decrease)!` on a place that takes the number of `at`/, on: :compiled, &game)
    end
  end

  # A method of the game is handed a `var` line's variable as Ruby hands it the object, so a
  # changing word it asks of its parameter changes the variable, and one asked of another
  # variable's is that one's.
  def test_a_method_changes_the_variable_it_is_handed
    player = played_game(3, :compiled) do
      def bump(place) = place.increase!(1)
      at = var :at, 0
      other = var :other, 10
      part = VarCopyPart.new
      done = var :done, 0
      game_loop do
        bump(at)
        bump(other)
        bump(other)
        part.set(done)
      end
    end

    assert_equal [3, 16, 9], [player[:at], player[:other], player[:done]]
  end

  # A lambda takes the variable as Ruby hands it the object, as a method does, so the words it asks
  # of its parameter change the variable.
  def test_a_lambda_changes_the_variable_it_is_called_with
    player = played_game(3, :compiled) do
      set = ->(place) { place.store!(7) }
      drop = ->(place) { place.decrease!(1) }
      extra = ->(place) { place.increase!(2) if place == 0 }
      hp = var :hp, 5
      at = var :at, 5
      mp = var :mp, 0
      game_loop do
        set.call(hp)
        drop.call(at)
        instance_exec(mp, &extra)
      end
    end

    assert_equal [7, 2, 2], [player[:hp], player[:at], player[:mp]]
  end

  # A block is handed a `var` line's variable through `yield` as Ruby hands it the object, and a
  # block that gives its parameter another number changes nothing outside.
  def test_a_block_changes_the_variable_yield_hands_it
    player = played_game(3, :compiled) do
      def each_of(first, second)
        yield first
        yield second
      end
      at = var :at, 0
      other = var :other, 10
      copy = var :copy, 0
      game_loop do
        each_of(at, other) { |place| place.increase!(1) }
        each_of(at, other) { |place| place += 1; copy.store!(place) }
      end
    end

    assert_equal [3, 13, 14], [player[:at], player[:other], player[:copy]]
  end

  # `number += 1` in the method gives its parameter another number, which is no change of the
  # variable.
  def test_a_method_that_gives_its_parameter_another_number_leaves_the_variable
    player = played_game(2, :compiled) do
      def next_after(number)
        number += 1
        number
      end
      at = var :at, 4
      seen = var :seen, 0
      game_loop { seen.store!(next_after(at)) }
    end

    assert_equal [4, 5], [player[:at], player[:seen]]
  end

  # A local of per-frame code given a `var` line's variable is another name for it, so a word
  # that changes the variable changes what the local reads, whether the word comes before or after.
  def test_a_local_that_names_a_variable_reads_its_new_number
    player = played_game(3, :compiled) do
      spin = var(:spin, 0)
      seen = var(:seen, 0)
      game_loop do
        by = spin
        spin.store!(spin + 5)
        seen.store!(by)
      end
    end

    assert_equal 15, player[:seen]
  end

  # A variable VBlank made for the state of one of its own routines (the pen of words drawn at a
  # column the game works out) is given a `var` line's number and then changed by the library. No
  # other name reaches it, so nothing is lost, and it is no refusal.
  def test_a_variable_a_library_routine_made_for_its_own_state_may_be_stored
    player = played_game(3, :compiled) do
      screen :bitmap
      left = var(:left, 5)
      game_loop do
        left.store!(left + 1)
        draw_text "HI", left, 20, :white
      end
    end

    assert_equal 8, player[:left]
  end

  def test_a_word_asked_of_the_local_changes_the_variable
    games = {
      "a local" => proc { h = var(:hp, 5); game_loop { x = h; x.store!(7) } },
      "a copy of a copy" => proc { h = var(:hp, 5); game_loop { x = h; y = x; y.store!(7) } },
      "an item" => proc { hs = [var(:hp, 5)]; game_loop { x = hs[0]; x.store!(7) } }
    }
    games.each do |name, game|
      assert_equal 7, played_game(2, :compiled, &game)[:hp], name
    end
  end

  # The local names the new number alone, as in Ruby, and the variable keeps its own.
  def test_a_local_given_a_new_number_leaves_the_variable
    player = played_game(2, :compiled) do
      h = var(:hp, 5)
      seen = var(:seen, 0)
      game_loop do
        x = h
        x += 2
        seen.store!(x)
      end
    end

    assert_equal [5, 7], [player[:hp], player[:seen]]
  end

  # A `var` line's number made on the line that gives it to a part, and held by that field alone, is the field's own.
  def test_a_field_that_alone_holds_a_number_changes_it
    player = played_game(3, :compiled) do
      balls = [VarCopyStruct.new(var(:hp, 5))]
      game_loop { balls.each { |ball| ball.n += 2 } }
    end

    assert_equal 11, player[:hp]
  end

  def test_the_variable_itself_is_changed
    player = played_game(2, :compiled) do
      h = var(:hp, 5)
      others = [var(:mp, 5), var(:sp, 5)]
      game_loop do
        h.store!(7)
        others.each { |each_number| each_number.store!(8) }
        others[1].store!(9)
      end
    end

    assert_equal [7, 8, 9], %i[hp mp sp].map { |name| player[name] }
  end

  # What a word's argument does to the variable first is Ruby's order.
  def test_a_word_whose_argument_changes_the_variable
    player = played_game(2, :compiled) do
      h = var(:hp, 5)
      bump = lambda do
        h.store!(1)
        9
      end
      game_loop { h.store!(bump.call) }
    end

    assert_equal 9, player[:hp]
  end

  # Each gives `hp` a new number through one name and uses it through another, which keeps its number in Ruby.
  TWO_NAMES = {
    "two locals" => proc { h = var(:hp, 5); copy = h; m = 0; game_loop { copy += 1; m = h } },
    "the other is used first" => proc { h = var(:hp, 5); copy = h; m = 0; game_loop { m = copy; h = 9 } },
    "both are given numbers" => proc { h = var(:hp, 5); copy = h; game_loop { copy += 1; h += 10 } },
    "the name is used in a routine" => proc { h = var(:hp, 5); copy = h; m = 0; func(:a) { m = copy }; game_loop { h += 1; call :a } },
    "an item at a place" => proc { h = var(:hp, 5); hs = [h]; m = 0; game_loop { h += 1; m = hs[0] } },
    "an item fetched" => proc { h = var(:hp, 5); hs = [h]; m = 0; game_loop { h += 1; m = hs.fetch(0) } },
    "the first item" => proc { h = var(:hp, 5); hs = [h]; m = 0; game_loop { h += 1; m = hs.first } },
    "a walked item" => proc { h = var(:hp, 5); hs = [h]; m = 0; game_loop { h += 1; hs.each { |each_number| m = each_number } } },
    "a field" => proc { h = var(:hp, 5); part = VarCopyPart.new; part.x = h; m = 0; game_loop { h += 1; m = part.x } },
    "two names of an Array" => proc { h = var(:hp, 5); s = [1, h]; m = 0; game_loop { h += 1; a, b = s; m = a + b } },
    "a block of two names" => proc { h = var(:hp, 5); s = [[h, 2]]; m = 0; game_loop { h += 1; s.each { |x, y| m = x + y } } },
    "a splat" => proc { h = var(:hp, 5); s = [h]; m = 0; f = ->(x) { x }; game_loop { h += 1; m = f.call(*s) } },
    "a once" => proc { h = var(:hp, 5); g = h; m = 0; game_loop { h += 1; m = once { g } } },
    "a lambda" => proc { h = var(:hp, 5); g = h; m = 0; f = -> { g }; game_loop { h += 1; m = f.call } },
    "a Struct" => proc { h = var(:hp, 5); s = VarCopyStruct.new(h); m = 0; game_loop { h += 1; m = s.n } },
    "a sprite's number" => proc { screen :tiled; image(:dot, "#" => :red) { (["########"] * 8).join("\n") }; s = sprite(:dot, at: [8, 8]); a = s.x; b = s.x; game_loop { a += 1; b += 2 } },
    "a name nothing uses" => proc { h = var(:hp, 5); given = h; game_loop { h += 1 } }
  }.freeze

  TWO_NAMES.each do |name, game|
    define_method(:"test_one_number_by_two_names_#{name.tr(' ', '_')}_is_refused") do
      refused(name, /, given a new number where `.*` holds the same `var` line's number/, on: :compiled, &game)
    end
  end

  # The message names the other place by the way setup reaches it.
  def test_the_message_names_the_other_place
    refused("an item", /where `s\[0\]` holds the same/, on: :compiled) { h = var(:hp, 5); s = [h]; game_loop { h += 1 } }
    refused("a field", /where `part\.@x` holds the same/, on: :compiled) { h = var(:hp, 5); part = VarCopyPart.new; part.x = h; game_loop { h += 1 } }
  end

  # With several variables changed in the loop, the one with another name is the one refused,
  # whichever place it sits in and whatever order the variables were made in.
  def test_the_variable_with_another_name_is_refused_among_variables_with_none
    refused("the second of three", /where `s\[0\]` holds the same/, on: :compiled) do
      a = var(:ax, 1)
      b = var(:bx, 2)
      c = var(:cx, 3)
      s = [b]
      game_loop { a += 1; b += 1; c += 1 }
    end
    refused("the last of three", /where `part\.@x` holds the same/, on: :compiled) do
      a = var(:ax, 1)
      b = var(:bx, 2)
      c = var(:cx, 3)
      part = VarCopyPart.new
      part.x = c
      game_loop { a += 1; b += 1; c += 1 }
    end
  end

  # A local of the pass copies the number, is given another, and then the variable's own name is
  # given that number: the local no longer holds the variable's number, so nothing is kept
  # under two names.
  def test_a_pass_local_given_another_number_before_the_variable_is_assigned
    player = played_game(3, :compiled) do
      h = var(:hp, 5)
      game_loop do
        left = h
        left = left - 1
        h = left
      end
    end

    assert_equal 2, player[:hp]
  end

  # A local the pass makes after it assigned the variable holds the number the variable has by then,
  # so nothing is kept under two names: Ruby and the console agree.
  def test_a_pass_local_made_after_the_variable_was_assigned
    agrees("left = h, after h = 0", reads: %i[h m], passes: 8, on: COMPILER) do
      h = var(:h, 5)
      m = 0
      game_loop do
        h = 0 if m == 2
        left = h
        m += 1 if left == h
      end
    end
  end

  # The same where the local is made in a block of the pass, and the assignment is in a routine's
  # own body.
  def test_a_block_local_made_after_the_variable_was_assigned_in_a_routine
    agrees("left = h in an each, after h = 0 in a func", reads: %i[h m], passes: 8, on: COMPILER) do
      h = var(:h, 5)
      m = 0
      func(:tick) do
        h = 0 if m == 2
        [1, 2].each do |k|
          left = k == 1 ? h : 3
          m += 1 if left == h
        end
      end
      game_loop { call :tick }
    end
  end

  # The variable assigned again after the local was made leaves the local behind: refused, as when
  # it is assigned only once.
  def test_a_pass_local_made_after_one_assignment_and_left_behind_by_another_is_refused
    refused("a copy left behind by a second assignment", /, given a new number where `left` holds the same `var` line's number/, on: :compiled) do
      h = var(:hp, 5)
      m = 0
      game_loop do
        h = 1
        left = h
        h = 9
        m = left
      end
    end
  end

  # But a read of the copy after the variable was assigned still sees the variable's new number.
  def test_a_pass_local_read_after_the_variable_is_assigned_is_refused
    refused("a copy read late", /, given a new number where `left` holds the same `var` line's number/, on: :compiled) do
      h = var(:hp, 5)
      m = 0
      game_loop do
        left = h
        h = 9
        m = left
        left = 1
      end
    end
  end

  # A number held twice and changed by a word alone, and one held once and captured by a block.
  def test_a_number_held_twice_and_changed_by_a_word
    player = played_game(2, :compiled) do
      h = var(:hp, 5)
      n = var(:mp, 1)
      other = n
      read = -> { h }
      m = 0
      game_loop do
        h += 1
        n.store!(4)
        m = n + other + read.call
      end
    end

    assert_equal [7, 4, 15], %i[hp mp m].map { |name| player[name] }
  end

  # A place given a plain number, a sum or a loop's number is a number of its own.
  def test_a_local_of_its_own_is_changed
    player = played_game(2, :compiled) do
      h = var(:hp, 5)
      n = 2
      m = 0
      game_loop do
        n += 1
        h = h.clamp(0, 9)
        x = h + 10
        before = x
        x = before
        x = x.clamp(0, 12)
        y = n
        y = y.clamp(0, 2)
        repeat(3) do |at|
          z = at
          z = z.clamp(0, 1)
          m += z
        end
        m += (x * 100) + (y * 10)
      end
    end

    assert_equal [5, 2444], %i[hp m].map { |name| player[name] }
  end
end

# A number kept in a part that a module holds, which no local of setup reaches, so its use is what tells.
class TestVarCopiesInAModule < Minitest::Test
  include RubyAnswers

  runs_on_the_main_ractor!

  # The holders are the whole process's, and each build runs setup again, so one test's setup must not set them
  # while another's game is built: on the main Ractor the tests run in threads.
  @holding = Mutex.new

  def self.holding(&) = @holding.synchronize(&)

  private def refused(...) = self.class.holding { super }

  def test_a_field
    refused("a field", /given a new number where `@x` holds/, on: :compiled) do
      h = var(:hp, 5)
      VarCopyHolder.part = VarCopyPart.new.tap { |part| part.x = h }
      m = 0
      game_loop { h += 1; m = VarCopyHolder.part.x }
    end
  end

  def test_an_item
    refused("an item", /given a new number where `an item of an Array` holds/, on: :compiled) do
      h = var(:hp, 5)
      VarCopyHolder.part = VarCopyPart.new.tap { |part| part.x = [h] }
      m = 0
      game_loop { h += 1; m = VarCopyHolder.part.x[0] }
    end
  end

  # Each way a Hash hands an item on.
  def test_an_item_of_a_hash
    words = /given a new number where `an item of (a Hash|an Array)` holds/
    refused("held[:a]", words, on: :compiled) do
      h = var(:hp, 5)
      VarCopyHashHolder.held = { a: h }
      m = 0
      game_loop { h += 1; m = VarCopyHashHolder.held[:a] }
    end
    refused("held.fetch(:a)", words, on: :compiled) do
      h = var(:hp, 5)
      VarCopyHashHolder.held = { a: h }
      m = 0
      game_loop { h += 1; m = VarCopyHashHolder.held.fetch(:a) }
    end
    refused("held.each { |_, number| }", words, on: :compiled) do
      h = var(:hp, 5)
      VarCopyHashHolder.held = { a: h }
      m = 0
      game_loop { h += 1; VarCopyHashHolder.held.each { |_key, number| m = number } }
    end
    refused("held.each_value", words, on: :compiled) do
      h = var(:hp, 5)
      VarCopyHashHolder.held = { a: h }
      m = 0
      game_loop { h += 1; VarCopyHashHolder.held.each_value { |number| m = number } }
    end
    refused("held.values[0]", words, on: :compiled) do
      h = var(:hp, 5)
      VarCopyHashHolder.held = { a: h }
      m = 0
      game_loop { h += 1; m = VarCopyHashHolder.held.values[0] }
    end
  end

  def test_a_walked_item
    refused("a walked item", /given a new number where `an item of an Array` holds/, on: :compiled) do
      h = var(:hp, 5)
      VarCopyHolder.part = VarCopyPart.new.tap { |part| part.x = [h] }
      m = 0
      game_loop { h += 1; VarCopyHolder.part.x.each { |each_number| m = each_number } }
    end
  end

  # A word asked of a field of a pool's thing (`m.x += ...`) is a place with no `var` line's
  # name, so it takes no variable's number and the build goes on.
  def test_a_word_asked_of_a_pool_fields_number_builds
    VBlank.build("FIELD", console: :gba, out: StringIO.new, err: StringIO.new) do
      movers = pool :mover, x: 0.0, capacity: 4
      game_loop do
        movers.spawn(x: 9.0)
        movers.each { |m| m.x += (10.0 - m.x).clamp(-0.25, 0.25) }
        halt
      end
    end
  end
end
