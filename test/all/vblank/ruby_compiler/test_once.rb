# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A part for the tests below, made once and changed every pass.
class CompiledCounter
  def initialize(start = 0)
    @count = start
  end

  attr_reader :count

  def bump = @count += 1
end

# A part whose methods make parts once, through the game's `once`, each part its own.
class CompiledMaker
  def initialize(start)
    @start = start
    @steps = 0
  end

  attr_reader :steps

  # A counter made the first time, from where this part starts.
  def counter(game) = game.once { CompiledCounter.new(@start) }

  def step = @steps += 1

  # How many steps this part had taken the first time it was asked: a value the game works out.
  def first_steps(game) = game.once { @steps * 10 }

  # +given+ the first time it is asked, whatever it is given after, taking a step that time.
  def first_given(game, given)
    game.once do
      @steps += 1
      given
    end
  end

  # The best of the steps, kept the first time by `||=`.
  def best = @best ||= @steps + 100
end

# A part that keeps the first number it is given, and tells what it keeps now.
class CompiledKeeper
  def kept(number) = @kept ||= number
  def now = @kept
end

# A lamp the game turns on and off, asked by a reader of another name than its field.
class CompiledOnceLamp
  def initialize = @lit = false
  def toggle = @lit = !@lit
  def bright? = @lit
  def glow = @lit ? 5 : 7

  # A counter made once, which reads no flag: made while building, though the lamp holds one.
  def counter(game) = game.once { CompiledCounter.new(3) }
end

# A switch the game flips, kept in a Struct.
CompiledSwitch = Struct.new(:on)

# A part keeping a switch in a field of its own, asked of it once.
class CompiledSwitchHolder
  def initialize(switch) = @switch = switch
  def first(game) = game.once { @switch.on ? 1 : 2 }
end

# Parts inside a module, whose once blocks name the module's constants as their methods would.
module CompiledParts
  START = 40

  # A part whose once makes a counter from the module's own constant.
  class Box
    def counter(game) = game.once { CompiledCounter.new(START) }
  end
end

# Parts made once in per-frame code on the plain Ruby compiler: `once { ... }`, and `@x ||= ...`
# on a place nothing else writes. The block or the right side runs as setup code the first time the
# build reaches the line, and every pass gets the same object back, as Ruby's own `@once[site] ||=`
# gives. A block that reads a value the game works out, changes one, draws, or changes a part setup
# made is made as the game plays: run on the first pass that reaches it, as Ruby runs it.
# A part a once reaches by its constant's name, given as a value.
class OnceNamedPart
  attr_accessor :n

  def initialize = @n = 0
end

ONCE_NAMED_PART = OnceNamedPart.new

# A part that reaches another by name.
class OnceNamer
  def read = Object.const_get(:ONCE_NAMED_PART).n
end

class TestOnce < Minitest::Test
  include RubyAnswers

  # Ruby reads the text of a `<<~` from the lines below the one it is written on.
  def test_a_once_with_words_written_on_the_lines_below_it
    agrees("once { <<~WORDS.size }", reads: %i[a b c d], passes: 2, on: COMPILER) do
      a = b = c = d = 0
      game_loop do
        a = once { <<~WORDS.size }
          one
          two
        WORDS
        @tall ||= <<~WORDS.size + [<<~MORE, "x"].size

          one
            two
        WORDS
        MORE
        b = @tall
        c = once { [<<~WORDS.size, <<~MORE.size].sum } + [<<~LAST].size
          #{1 + 1} words
        WORDS
          more
        MORE
          last
        LAST
        d = once do
          <<~WORDS.size
            all of it inside
          WORDS
        end
      end
    end
  end

  def test_once_makes_a_part_one_time
    agrees("x = once { Counter.new }", reads: %i[m], passes: 3, on: COMPILER) do
      m = 0
      game_loop do
        counter = once { CompiledCounter.new }
        counter.bump
        m = counter.count
      end
    end
  end

  def test_once_reads_a_local_an_earlier_once_gave
    agrees("start = once { 10 }, once { Counter.new(start) }", reads: %i[m], passes: 3, on: COMPILER) do
      m = 0
      game_loop do
        start = once { 10 }
        counter = once { CompiledCounter.new(start) }
        counter.bump
        m = counter.count
      end
    end
  end

  def test_two_onces_on_one_line_are_two_onces
    agrees("m = once { ... }; n = once { ... } on one line", reads: %i[m n], passes: 3, on: COMPILER) do
      level = 1
      m = n = 0
      game_loop do
        level += 1
        m = once { level * 10 }; n = once { level * 100 } # rubocop:disable Style/Semicolon -- two onces on one line
      end
    end
  end

  def test_two_onces_make_two_parts
    agrees("two onces", reads: %i[m n], passes: 3, on: COMPILER) do
      m = n = 0
      game_loop do
        one = once { CompiledCounter.new }
        other = once { CompiledCounter.new(100) }
        one.bump
        m = one.count
        n = other.count
      end
    end
  end

  def test_an_instance_variable_or_write_makes_a_part_one_time
    agrees("@counter ||= Counter.new", reads: %i[m], passes: 3, on: COMPILER) do
      m = 0
      game_loop do
        counter = (@counter ||= CompiledCounter.new)
        counter.bump
        m = @counter.count
      end
    end
  end

  def test_a_once_that_reads_a_value_the_game_works_out_keeps_its_first_answer
    agrees("first = once { level * 10 }", reads: %i[m level], passes: 4, on: COMPILER) do
      level = 1
      m = 0
      game_loop do
        level += 1
        first = once { level * 10 }
        m = first + 1
      end
    end
  end

  def test_a_once_that_reads_a_local_of_the_pass_keeps_its_first_answer
    agrees("once { held > 2 }", reads: %i[m], passes: 4, on: COMPILER) do
      n = 0
      m = 0
      game_loop do
        n += 1
        held = n + 1
        big = once { held > 2 }
        m = big ? 1 : 2
      end
    end
  end

  def test_a_once_that_tests_a_flag_the_game_works_out_keeps_its_first_answer
    agrees("once { flag ? :jump : :idle }", reads: %i[m], passes: 3, on: COMPILER) do
      flag = true
      m = 0
      game_loop do
        flag = !flag
        st = once { flag ? :jump : :idle }
        m = st == :idle ? 1 : 2
      end
    end
  end

  def test_a_once_that_tests_a_flag_through_a_reader_of_another_name_keeps_its_first_answer
    agrees("once { lamp.bright? ? 5 : 7 }, once { lamp.glow }", reads: %i[m n], passes: 3, on: COMPILER) do
      lamp = CompiledOnceLamp.new
      m = n = 0
      game_loop do
        m = once { lamp.bright? ? 5 : 7 }
        n = once { lamp.glow }
        lamp.toggle
      end
    end
  end

  def test_a_once_that_tests_a_struct_member_flag_keeps_its_first_answer
    agrees("once { sw.on ? 1 : 2 }", reads: %i[n], passes: 3, on: COMPILER) do
      sw = CompiledSwitch.new(false)
      n = 0
      game_loop do
        n = once { sw.on ? 1 : 2 }
        sw.on = !sw.on
      end
    end
  end

  # Ruby says 7: each reads the flag the game works out, so the once is made as the game plays,
  # and its block asks what the walk does not build yet.
  def test_a_once_that_tests_a_flag_through_a_core_method_is_made_as_the_game_plays
    agrees("once { sw[:on] ? 5 : 7 }", reads: %i[m], passes: 3, on: COMPILER) do
      sw = CompiledSwitch.new(false)
      m = 0
      game_loop do
        m = once { sw[:on] ? 5 : 7 }
        sw.on = !sw.on
      end
    end
    agrees("ask = -> { go }; once { ask.call ? 5 : 7 }", reads: %i[m], passes: 3, on: COMPILER) do
      go = false
      ask = -> { go }
      m = 0
      game_loop do
        m = once { ask.call ? 5 : 7 }
        go = !go
      end
    end
  end

  # A method the once calls finds a part by a name no tree shows, so the once is made as the game plays, where that is refused.
  def test_a_once_whose_method_finds_a_part_by_name_is_made_as_the_game_plays
    refused("once { namer.read }", /`const_get`/, on: :compiled) do
      namer = OnceNamer.new
      m = 0
      game_loop do
        m += once { namer.read }
      end
    end
  end

  def test_a_once_of_a_part_holding_a_flag_that_reads_no_flag_runs_while_building
    agrees("lamp.counter(self) on a lamp the game flips", reads: %i[m], passes: 3, on: COMPILER) do
      lamp = CompiledOnceLamp.new
      m = 0
      game_loop do
        lamp.toggle
        m = lamp.counter(self).count
      end
    end
  end

  # A Symbol compares by itself, asking the other side nothing, so only what the once can reach
  # says it reads the state.
  def test_a_once_that_compares_a_state_the_game_works_out_keeps_its_first_answer
    agrees("once { case state when :play }, once { :play == state }", reads: %i[m n], passes: 3, on: COMPILER) do
      state = :title
      m = n = 0
      game_loop do
        state = :play
        m = once { case state when :play then 1 else 2 end }
        n = once { :play == state ? 3 : 4 }
      end
    end
  end

  # Ruby says 1: Struct#== reads sw's members with no call on sw. The once can reach sw, which the
  # game changes, so it is made as the game plays, and its block makes a Switch kept by value and
  # compares its members with sw's. An Array holding a made object is not built yet.
  def test_a_once_that_compares_or_searches_a_part_the_game_changes_is_made_as_the_game_plays
    agrees("once { Switch.new(true) == sw }", reads: %i[m], passes: 3, on: COMPILER) do
      sw = CompiledSwitch.new(false)
      m = 0
      game_loop do
        sw.on = !sw.on
        m = once { CompiledSwitch.new(true) == sw ? 1 : 2 }
      end
    end
    refused("once { [Switch.new(true)].include?(sw) }", /in a written-out Array/, on: :compiled) do
      sw = CompiledSwitch.new(false)
      m = 0
      game_loop do
        sw.on = !sw.on
        m = once { [CompiledSwitch.new(true)].include?(sw) ? 1 : 2 }
      end
    end
  end

  # The switch is reached through a field the block names, not a local: what the field holds is
  # followed as a local's value is.
  def test_a_once_that_reads_through_a_field_holding_a_part_keeps_its_first_answer
    agrees("@sw = sw; once { @sw.on }, holder.first(self)", reads: %i[m n], passes: 3, on: COMPILER) do
      sw = CompiledSwitch.new(false)
      @sw = sw
      holder = CompiledSwitchHolder.new(sw)
      m = n = 0
      game_loop do
        sw.on = !sw.on
        m = once { @sw.on ? 1 : 2 }
        n = holder.first(self)
      end
    end
  end

  # Ruby says 1: the method reads the field, so the once is made as the game plays, and a method
  # written in the game block is the game's own.
  def test_a_once_that_reads_a_field_through_a_method_of_its_own_is_made_as_the_game_plays
    agrees("def probe_find = @sw; once { probe_find.on }", reads: %i[m], passes: 3, on: COMPILER) do
      sw = CompiledSwitch.new(false)
      @sw = sw
      def probe_find = @sw
      m = 0
      game_loop do
        sw.on = !sw.on
        m = once { probe_find.on ? 1 : 2 }
      end
    end
  end

  def test_a_once_that_looks_a_constant_or_object_up_by_value_is_made_as_the_game_plays
    refused("once { Object.const_get(:CompiledSwitch) }", /`const_get`/, on: :compiled) do
      m = 0
      game_loop do
        m = once { Object.const_get(:CompiledSwitch).members.size }
      end
    end
    refused("once { ObjectSpace.count_objects }", /`ObjectSpace`|`count_objects`/, on: :compiled) do
      m = 0
      game_loop do
        m = once { ObjectSpace.count_objects.size }
      end
    end
  end

  def test_a_once_that_asks_a_button_keeps_its_first_answer
    agrees("once { pressed(:a) ? 1 : 2 }", reads: %i[m n], passes: 3, on: COMPILER) do
      m = n = 0
      game_loop do
        m = once { pressed(:a) ? 1 : 2 }
        n = once { held(:b) ? 3 : 4 }
      end
    end
  end

  def test_a_once_that_changes_a_value_the_game_works_out_changes_it_one_time
    agrees("once { total += 5 }", reads: %i[total m], passes: 3, on: COMPILER) do
      total = 0
      m = 0
      game_loop do
        m += 1
        once { total += 5 + m }
      end
    end
  end

  def test_a_once_that_changes_a_local_nothing_else_changes_changes_it_one_time
    agrees("once { b += 3 } and nothing else writes b", reads: %i[b m], passes: 3, on: COMPILER) do
      b = 2
      m = 0
      game_loop do
        t = 4
        once do
          b += 3
          t += 1
        end
        m = t
      end
    end
  end

  # Ruby gives 2 for m on the first pass: the text changes on that pass, after m reads it. A once
  # that changes a String setup made is made as the game plays, and changing text as the game plays
  # is not built yet.
  def test_a_once_that_changes_text_setup_made_is_refused_for_now
    refused("m = title.size, then once { title << '!' }", /`<<` on String/, on: :compiled) do
      title = +"hi"
      m = 0
      game_loop do
        m = title.size
        once { title << "!" }
      end
    end
  end

  def test_a_once_beside_many_parts_it_does_not_name_runs_while_building
    agrees("once { 7 } beside 200,001 parts", reads: %i[m], passes: 2, on: COMPILER) do
      many = Array.new(200_001) { CompiledCounter.new }
      m = 0
      game_loop do
        m = once { 7 }
      end
    end
  end

  def test_a_once_that_changes_a_part_setup_made_changes_it_on_the_first_pass
    agrees("m = c.count, then once { c.bump }", reads: %i[m k], passes: 3, on: COMPILER) do
      c = CompiledCounter.new
      m = k = 0
      game_loop do
        m = c.count
        once { c.bump }
        k = c.count
      end
    end
  end

  def test_a_once_that_draws_draws_on_the_first_pass
    agrees("once that draws", reads: %i[m], passes: 3, on: COMPILER) do
      m = 0
      game_loop do
        once do
          clear_screen(:black)
          m += 7
        end
        m += 1
      end
    end
  end

  def test_a_once_in_a_loop_gone_round_while_building_runs_on_the_first_round
    agrees("3.times { once { level + k } }", reads: %i[m], passes: 3, on: COMPILER) do
      level = 0
      m = 0
      game_loop do
        level += 1
        3.times do |k|
          m += once { level + k }
        end
      end
    end
  end

  def test_a_once_made_as_the_game_plays_keeps_a_whole_number_a_flag_and_a_state
    agrees("once giving a number, a flag and a state", reads: %i[m n s], passes: 3, on: COMPILER) do
      level = 3
      m = n = s = 0
      game_loop do
        level -= 1
        kind = once { level > 1 ? :big : :small }
        high = once { level.positive? }
        n = high ? 1 : 0
        s = kind == :big ? 5 : 6
        m = once { level - 10 }
      end
    end
  end

  def test_a_once_in_a_method_of_a_part_is_each_parts_own
    agrees("game.once in a part's method", reads: %i[m n], passes: 3, on: COMPILER) do
      one = CompiledMaker.new(10)
      other = CompiledMaker.new(20)
      m = n = 0
      game_loop do
        one.counter(self).bump
        m = one.counter(self).count
        n = other.counter(self).count
      end
    end
  end

  def test_a_once_in_a_method_of_a_part_finds_the_constants_its_method_would
    agrees("game.once { Counter.new(START) } in a module's part", reads: %i[m], passes: 2, on: COMPILER) do
      box = CompiledParts::Box.new
      m = 0
      game_loop do
        m = box.counter(self).count
      end
    end
  end

  def test_a_once_in_a_method_of_a_part_that_reads_a_value_the_game_works_out
    agrees("game.once { @steps * 10 } in a part's method", reads: %i[m n], passes: 4, on: COMPILER) do
      one = CompiledMaker.new(0)
      other = CompiledMaker.new(0)
      m = n = 0
      game_loop do
        one.step
        m = one.first_steps(self)
        other.step
        other.step
        n = other.first_steps(self) + m
      end
    end
  end

  def test_a_make_once_in_a_method_of_a_part_that_reads_a_value_the_game_works_out
    agrees("@best ||= @steps + 100 in a part's method", reads: %i[m], passes: 4, on: COMPILER) do
      maker = CompiledMaker.new(0)
      m = 0
      game_loop do
        maker.step
        m = maker.best
      end
    end
  end

  def test_a_make_once_that_reads_a_value_the_game_works_out
    agrees("@first ||= level * 3", reads: %i[m level], passes: 4, on: COMPILER) do
      level = 2
      m = 0
      game_loop do
        level += 1
        m = (@first ||= level * 3) + 1
      end
    end
  end

  def test_a_make_once_made_as_the_game_plays_read_elsewhere
    agrees("@first ||= level, read again", reads: %i[m], passes: 4, on: COMPILER) do
      level = 2
      m = 0
      game_loop do
        level += 1
        @first ||= level
        m += @first
      end
    end
  end

  def test_a_once_that_reads_a_make_once_made_as_the_game_plays
    agrees("@best ||= level * 10, then once { @best + 1 }", reads: %i[m], passes: 4, on: COMPILER) do
      level = 1
      m = 0
      game_loop do
        level += 1
        @best ||= level * 10
        m += once { @best.nil? ? 1 : @best + 1 }
      end
    end
  end

  # Ruby has nil in a field until the pass its make-once is reached on, whatever the right side gives.
  def test_a_field_is_nil_until_its_make_once_is_reached
    agrees("if k > 3 then @aim ||= part end; m += @aim ? 1 : 2", reads: %i[m], passes: 8, on: COMPILER) do
      part = CompiledCounter.new
      keeper = CompiledKeeper.new
      k = 0
      m = 0
      func(:aim_later) { @later ||= part }
      game_loop do
        k += 1
        m = (m * 3) % 10_007
        m += @number || 9
        x = @state
        m += 4 if x.nil?
        if k > 3
          @aim ||= part
          @number ||= 5
          @state ||= :idle
        end
        m += @aim ? 1 : 2
        call :aim_later if k == 5
        m += @later.nil? ? 10 : 20
        y = @later
        m += y == part ? 30 : 40
        m += 5 if k > 4 && keeper.kept(4) == 4
        m += keeper.now ? 6 : 7
        @here ||= part
        m += @here ? 100 : 200
      end
    end
  end

  def test_a_once_that_may_give_nil
    agrees("n = once { k > 1 ? k : nil }", reads: %i[m], passes: 5, on: COMPILER) do
      k = 0
      m = 0
      game_loop do
        k += 1
        m = (m * 3) % 10_007
        n = once { k > 1 ? k : nil }
        m += n || 5
        if k > 2
          o = once { k.even? ? nil : k * 2 }
          m += o ? o : 7
          f = once { k > 3 ? nil : k == 3 }
          m += f ? 1 : 2
        end
      end
    end
  end

  def test_a_once_reached_twice_keeps_the_answer_of_the_first
    agrees("first_given called with 1, then 2", reads: %i[m s], passes: 3, on: COMPILER) do
      maker = CompiledMaker.new(0)
      m = s = 0
      game_loop do
        m = (maker.first_given(self, 1) * 10) + maker.first_given(self, 2)
        s = maker.steps
      end
    end
  end

  def test_a_once_reached_twice_with_nil_and_a_number_is_refused_for_now
    refused("first_given called with nil, then 2", /different answer where it is reached again/, on: :compiled) do
      maker = CompiledMaker.new(0)
      m = 0
      game_loop do
        maker.first_given(self, nil)
        m = maker.first_given(self, 2)
      end
    end
  end

  def test_a_return_out_of_a_once_made_as_the_game_plays_is_refused_for_now
    refused("next out of once", /`next` out of a `once` made as the game plays/, on: :compiled) do
      level = 0
      game_loop do
        level += 1
        once { next if level > 3 }
      end
    end
  end
end
