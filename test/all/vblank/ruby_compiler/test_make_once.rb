# frozen_string_literal: true

require "test_helper"
require "ruby_answers"
require "open3"
require "rbconfig"
require "tmpdir"

# A foe a make-once makes.
class LazyFoe
  def initialize(x) = @x = x
  attr_accessor :x

  def move(by) = @x += by
end

# A part that keeps what it is asked for the first time, and tells what it keeps now.
class LazyPart
  def initialize
    @x = 3
    @own = LazyFoe.new(7)
  end

  attr_reader :foe, :number, :own

  def make_foe = @foe ||= LazyFoe.new(@x)
  def first_number(number) = @number ||= number
  def five = @number ||= 5
  def six = @number ||= 6
  def worked = @worked ||= (@number ? 4 : 5)
  def worked_by_reader = @read ||= (number ? 4 : 5)
end

# A part that holds the game, as many do, which no room holds.
class LazyField
  def initialize(game)
    @game = game
    @steps = 0
  end

  attr_reader :steps

  def step = @steps += 1
end

# A part with blocks, and lines that ask about where they are.
class LazyAsker < LazyPart
  def initialize
    super
    @block = -> { @number || 8 }
  end

  attr_reader :block

  def first_number(number) = @above ||= super
end

# A part a once makes, whose field holds nil first.
class LazySub
  def initialize = @n = nil
  attr_accessor :n
end

# `@x ||= ...` made once, held to Ruby's own answers: @x is nil until the pass the line first runs, and keeps
# what the first to run gave. Each case carries every pass's answer in its numbers.
class TestMakeOnce < Minitest::Test
  include RubyAnswers

  RUBY = RbConfig.ruby

  # --- nil until it runs ---

  def test_a_field_is_nil_until_its_make_once_runs_where_its_class_has_a_room
    agrees("@o ||= LazyFoe.new(3) if k > 3, beside another kept in a place", reads: %i[m], passes: 7, on: COMPILER) do
      part = LazyPart.new
      q = nil
      k = 0
      m = 0
      game_loop do
        k += 1
        q = LazyFoe.new(k) if k == 2
        part.make_foe if k > 4
        @o ||= LazyFoe.new(3) if k > 3
        m = (m * 3) + (@o ? 1 : 2) + (q ? 10 : 20)
        m += part.foe.nil? ? 100 : 200
        m += part.foe&.x || 5
        m += (part.foe || part.own).x
        m += part.foe == q ? 1 : 2
      end
    end
  end

  def test_what_a_make_once_set_is_passed_into_other_places
    agrees("@o = @mk, x = @mk if k > 1, a parameter and a member", reads: %i[m], passes: 8, on: COMPILER) do
      part = LazyPart.new
      @o = nil
      @p = nil
      k = 0
      m = 0
      game_loop do
        k += 1
        part.make_foe if k > 3
        @o = part.foe
        m = (m * 3) + (@o ? 1 : 2)
        x = nil
        x = part.foe if k > 1
        m += x ? 10 : 20
        y = k > 2 ? part.foe : part.own
        m += y&.x || 30
        @p, z = part.foe, 1
        m += (@p.nil? ? 100 : 200) + z
        m += part.first_number(part.foe ? 4 : 9)
        m = m % 100_003
      end
    end
  end

  def test_a_call_on_a_field_no_make_once_has_set_yet_stops_with_rubys_words
    stops("part.make_foe if k > 2; part.foe.x", /undefined method 'x' for nil \(NoMethodError\)/, passes: 2, on: COMPILER) do
      part = LazyPart.new
      k = 0
      m = 0
      game_loop do
        k += 1
        part.make_foe if k > 2
        m += part.foe.x
      end
    end
  end

  # --- two lines, or one with two right sides ---

  def test_the_first_of_two_lines_to_run_sets_the_field
    agrees("@n ||= 5 if k > 2; @n ||= 7", reads: %i[m], passes: 6, on: COMPILER) do
      one = LazyPart.new
      two = LazyPart.new
      foe = LazyFoe.new(5)
      other = LazyFoe.new(7)
      k = 0
      m = 0
      func(:late) { m += one.five }
      func(:first) { m += one.six }
      game_loop do
        k += 1
        @n ||= 5 if k > 2
        @n ||= 7
        m = (m * 3) + @n
        m += (k > 2 ? (@o ||= LazyFoe.new(5)) : (@o ||= LazyFoe.new(6))).x
        @f ||= foe if k > 2
        @f ||= other
        m += @f == other ? 1 : 2
        call :late if k > 2
        call :first
        m += k > 3 ? two.five : two.six
        m = m % 100_003
      end
    end
  end

  def test_one_line_reached_with_two_values_keeps_the_first_to_run
    agrees("first_number from two callers, and from a loop", reads: %i[m], passes: 6, on: COMPILER) do
      one = LazyPart.new
      two = LazyPart.new
      k = 0
      m = 0
      game_loop do
        k += 1
        m = (m * 3) + (k > 2 ? one.first_number(4) : one.first_number(5))
        [4, 5].each { |i| m += two.first_number(i) if i == 5 || k > 2 }
        3.times { |i| m += once { i } if i == 2 || k > 2 }
        x = 4
        m += (@q ||= x) if k > 2
        x = 5
        m += (@q ||= x)
        m = m % 100_003
      end
    end
  end

  # --- one that reads another ---

  def test_a_make_once_and_a_once_that_read_a_field_another_sets
    agrees("@mk ||= 4 if k > 3; @bx ||= (@mk ? 4 : 5)", reads: %i[m], passes: 7, on: COMPILER) do
      part = LazyPart.new
      other = LazyPart.new
      third = LazyPart.new
      fourth = LazyPart.new
      k = 0
      m = 0
      func(:ask) { m += once { other.number || 8 } }
      game_loop do
        k += 1
        @mk ||= 4 if k > 3
        @bx ||= (@mk ? 4 : 5)
        @by ||= @mk || 6
        m = (m * 3) + @bx + @by
        part.five if k > 2
        m += part.worked
        other.five if k > 2
        call :ask
        third.five if k > 4
        m += third.worked_by_reader
        fourth.five if k > 1
        m += once { fourth.number || 8 }
        m = m % 100_003
      end
    end
  end

  # What the line gives is worked out from the field it reads, set on one path to it and not on the other.
  def test_a_make_once_reached_after_the_field_it_reads_is_set_and_before
    agrees("if k > 4 then part.five; part.worked else part.worked end", reads: %i[m], passes: 7, on: COMPILER) do
      part = LazyPart.new
      k = 0
      m = 0
      game_loop do
        k += 1
        if k > 4
          part.five
          m = (m * 3) + part.worked + part.worked_by_reader
        else
          m = (m * 3) + part.worked + part.worked_by_reader
        end
      end
    end
  end

  # --- what stays one part made while building ---

  # Two lines written alike give the same part whichever runs first. The part holds the game, which no room
  # holds, so it is one made while building.
  def test_one_part_made_by_lines_written_alike_in_two_routines
    agrees("f = (@field ||= LazyField.new(self)) in two funcs", reads: %i[m], passes: 6, on: COMPILER) do
      k = 0
      m = 0
      func(:one) do
        f = (@field ||= LazyField.new(self))
        f.step
        m += f.steps
      end
      func(:two) do
        f = (@field ||= LazyField.new(self))
        f.step
        m += f.steps * 2
      end
      game_loop do
        k += 1
        k.odd? ? call(:one) : call(:two)
      end
    end
  end

  # A `func` whose every call is after the make-once, through another `func` too, reads a part that is made.
  def test_a_routine_called_only_after_the_make_once_reads_its_part
    agrees("@field ||= LazyField.new(self); call :shown", reads: %i[m], passes: 6, on: COMPILER) do
      k = 0
      m = 0
      func(:shown) { call :deep }
      func(:deep) { m += @field.steps }
      game_loop do
        k += 1
        if k > 2
          @field ||= LazyField.new(self)
          @field.step
          call :shown
        end
        m *= 2
      end
    end
  end

  def test_a_routine_also_called_before_the_make_once_reads_nil
    agrees("call :deep if k == 2, before @foe ||= on another path", reads: %i[m], passes: 6, on: COMPILER) do
      k = 0
      m = 0
      func(:shown) { call :deep }
      func(:deep) { m += @foe ? 1 : 2 }
      game_loop do
        k += 1
        if k > 3
          @foe ||= LazyFoe.new(3)
          call :shown
        end
        call :deep if k == 2
        m *= 3
      end
    end
  end

  # Where no place that may be nil can hold the part, a read that only calls a method nil has not got is the
  # part: Ruby stops the game there if it is nil.
  def test_a_part_no_place_holds_is_called_where_ruby_would_stop_on_nil
    agrees("@f ||= LazyField.new(self) in the title, @f.step in the play", reads: %i[m], passes: 7, on: COMPILER) do
      k = 0
      m = 0
      st = 0
      func(:reads) { m += @in_func.steps }
      func(:makes) do
        f = (@in_func ||= LazyField.new(self))
        f.step
      end
      func(:makes_list) { @xs ||= [4, 5] }
      func(:reads_list) { m += @xs[1] }
      game_loop do
        k += 1
        m = (m * 3) % 100_003
        case st
        when 0
          @f ||= LazyField.new(self)
          st = 1 if k > 1
        when 1
          @f.step
          m += @f.steps
        end
        @first ||= LazyField.new(self) if k == 1
        @first.step
        m += @first.steps
        unless @planned
          @planned = true
          @plan ||= LazyField.new(self)
        end
        @plan.step
        m += (@plan).steps
        k.odd? ? call(:makes) : call(:reads)
        k.odd? ? call(:makes_list) : call(:reads_list)
      end
    end
  end

  # What Ruby raises as the line runs stops the game there, on the pass that runs it, and only there.
  def test_a_right_side_that_raises_stops_the_game_where_it_runs
    stops("@p ||= @p.steps", /test_make_once\.rb:\d+: undefined method 'steps' for nil \(NoMethodError\)/, on: COMPILER) { k = 0; game_loop { k += 1; @p ||= @p.steps if k == 2 } }
    stops("once { nil + 1 }", /undefined method '\+' for nil \(NoMethodError\)/, on: COMPILER) { k = 0; game_loop { k += 1; once { nil + 1 } if k == 2 } }
    stops("@p ||= 3 / 0", /divided by 0 \(ZeroDivisionError\)/, on: COMPILER) { k = 0; game_loop { k += 1; @p ||= 3 / 0 if k == 2 } }
    agrees("@p ||= @p.steps where it never runs", reads: %i[k m], passes: 4, on: COMPILER) do
      k = m = 0
      game_loop do
        k += 1
        @p ||= @p.steps if k > 90
        m += k
      end
    end
  end

  def test_a_part_no_place_holds_asked_anything_nil_answers_is_refused
    words = /`@f` is read here, and the line `@f \|\|= LazyField.new\(self\)` at test_make_once.rb:\d+ may not have run yet.*cannot hold a LazyField, because its `@game` holds the game.*write the same `@f \|\|= \.\.\.` here too/
    refused("a test", words, on: :compiled) { k = 0; m = 0; game_loop { k += 1; @f ||= LazyField.new(self) if k > 2; m += @f ? 1 : 2 } }
    refused("nil?", words, on: :compiled) { k = 0; m = 0; game_loop { k += 1; @f ||= LazyField.new(self) if k > 2; m += @f.nil? ? 1 : 2 } }
    refused("==", words, on: :compiled) { k = 0; m = 0; game_loop { k += 1; @f ||= LazyField.new(self) if k > 2; m += @f == 3 ? 1 : 2 } }
    refused("!", words, on: :compiled) { k = 0; m = 0; game_loop { k += 1; @f ||= LazyField.new(self) if k > 2; m += !@f ? 1 : 2 } }
    refused("&.", words, on: :compiled) { k = 0; m = 0; game_loop { k += 1; @f ||= LazyField.new(self) if k > 2; @f&.step } }
    refused("||", words, on: :compiled) { k = 0; m = 0; game_loop { k += 1; @f ||= LazyField.new(self) if k > 2; x = @f || nil; m += 1 if x } }
    refused("case", words, on: :compiled) { k = 0; m = 0; game_loop { k += 1; @f ||= LazyField.new(self) if k > 2; case @f when nil then m += 1 end } }
    refused("stored", words, on: :compiled) { k = 0; m = 0; game_loop { k += 1; @f ||= LazyField.new(self) if k > 2; x = @f; m += x.steps } }
    refused("to_s", /`to_s` on LazyField/, on: :compiled) { k = 0; m = 0; game_loop { k += 1; @f ||= LazyField.new(self) if k > 2; m += @f.to_s == "" ? 1 : 2 } }
    refused("is_a?", words, on: :compiled) { k = 0; m = 0; game_loop { k += 1; @f ||= LazyField.new(self) if k > 2; m += @f.is_a?(LazyField) ? 1 : 2 } }
    refused("passed", words, on: :compiled) { part = LazyPart.new; k = 0; m = 0; game_loop { k += 1; @f ||= LazyField.new(self) if k > 2; m += 1 if part.first_number(@f) } }
    refused("in a once", words, on: :compiled) { k = 0; m = 0; game_loop { k += 1; @f ||= LazyField.new(self) if k > 2; m += once { @f ? 1 : 2 } } }
    refused("copied", /`@number` is read here|`@f` is read here|cannot/, on: :compiled) { k = 0; m = 0; game_loop { k += 1; @f ||= LazyField.new(self) if k > 2; m += @f.dup.steps } }
  end

  def test_two_lines_that_make_a_part_no_place_holds_are_refused
    refused("two right sides", /This line sets `@f`, and so does the line `@f \|\|= LazyField.new\(self\)` at .*the one that runs first.*because its `@game` holds the game/, on: :compiled) do
      k = 0
      m = 0
      game_loop do
        k += 1
        @f ||= LazyField.new(self) if k > 2
        @f ||= LazyField.new(nil)
        m += @f.steps
      end
    end
  end

  # Arrays of Symbols are kept as Arrays of numbers are, so two lines that make one are one Array as the game plays.
  def test_two_lines_that_make_an_array_of_symbols
    agrees("a Symbol Array two ways", reads: %i[m], passes: 5, on: COMPILER) do
      k = 0
      m = 0
      game_loop do
        k += 1
        @xs ||= %i[a b] if k > 2
        @xs ||= %i[c d]
        m += 1 if @xs[0] == :a
      end
    end
  end

  def test_two_lines_that_make_an_array_of_numbers
    agrees("an Array two ways", reads: %i[m], passes: 5, on: COMPILER) do
      k = 0
      m = 0
      game_loop do
        k += 1
        @xs ||= [4, 5] if k > 2
        @xs ||= [6, 7]
        m += @xs[0]
      end
    end
  end

  # Spaces and comments are no part of what is written.
  def test_lines_written_alike_but_for_spaces_and_comments
    agrees("@field ||= LazyField.new( self ) # the field", reads: %i[m], passes: 6, on: COMPILER) do
      k = 0
      m = 0
      func(:one) do
        f = (@field ||= LazyField.new(self))
        f.step
        m += f.steps
      end
      func(:two) do
        f = (@field ||= LazyField.new( # the field
          self
        ))
        f.step
        m += f.steps * 2
      end
      game_loop do
        k += 1
        k.odd? ? call(:one) : call(:two)
      end
    end
  end

  # --- scenes ---

  def test_parts_made_in_one_scene_and_used_in_another
    agrees("scene(:title) { @f ||= ... }; scene(:play) { @f.step }", reads: %i[m], passes: 8, on: COMPILER) do
      k = 0
      m = 0
      st = 0
      func(:shown) { m += @f.steps }
      func(:asked) { m += @foe ? 1 : 2 }
      scene(:title) do
        @f ||= LazyField.new(self)
        g = (@g ||= LazyField.new(self))
        g.step
        call :asked
        st = 1 if k > 2
      end
      scene(:play) do
        g = (@g ||= LazyField.new(self))
        g.step
        @f.step
        call :shown
        @foe ||= LazyFoe.new(k) if k > 4
        call :asked
        m += g.steps
        st = 0 if k == 6
      end
      game_loop do
        k += 1
        m = (m * 3) % 100_003
        case st
        when 0 then call :title
        when 1 then call :play
        end
      end
    end
  end

  def test_a_case_that_calls_scenes_and_is_no_dispatch_says_why

    skip_when_shortcut_is_off(:array_tables, "it holds a refusal that rests on a table")
    refused("else", /This `case` cannot run a scene, because it has an `else`/, on: :compiled) do
      st = 0
      scene(:a) { st = 1 }
      game_loop { case st when 0 then call :a else st = 0 end }
    end
    refused("another line", /the `when 0` side is not one `call` and nothing else/, on: :compiled) do
      st = 0
      k = 0
      scene(:a) { st = 1 }
      game_loop { case st when 0 then k += 1; call :a end }
    end
    refused("a range", /`when 0\.\.1` is not whole numbers/, on: :compiled) do
      st = 0
      scene(:a) { st = 1 }
      game_loop { case st when 0..1 then call :a end }
    end
    refused("worked out", /the number it picks by is worked out/, on: :compiled) do
      st = 0
      scene(:a) { st = 1 }
      game_loop { case st + 1 when 0 then call :a end }
    end
    refused("nil", /the number it picks by can be nil/, on: :compiled) do
      st = 0
      scene(:a) { st = nil }
      game_loop { case st when 0 then call :a end }
    end
    refused("kept", /its value is used/, on: :compiled) do
      st = 0
      scene(:a) { st = 1 }
      game_loop { x = case st when 0 then call :a end }
    end
  end

  # --- what Ruby answers otherwise ---

  # A game that gives nil a `method_missing`, built in a process of its own, where nil answers any call.
  NIL_ANSWERS = <<~RUBY
    require "vblank"
    class NilClass
      def method_missing(name, *) = name == :steps ? 9 : super
      def respond_to_missing?(name, all = false) = name == :steps || super
    end
    class AnswerField
      def initialize(game) = @game = game
      def steps = 4
    end
    game = VBlank.game("NIL", consoles: %i[gba], plain_ruby: :compiled) do
      screen :bitmap
      k = 0
      m = 0
      game_loop do
        k += 1
        @f ||= AnswerField.new(self) if k > 2
        m += @f.steps
      end
    end
    begin
      game.program(console: :gba)
      puts "built"
    rescue VBlank::RubyCompiler::Refused => e
      puts e.message
    end
  RUBY

  def test_a_call_that_nil_answers_by_a_method_missing_is_refused
    Dir.mktmpdir("nil_answers") do |folder|
      path = File.join(folder, "nil_answers.rb")
      File.write(path, NIL_ANSWERS)
      said, = Open3.capture2e(RUBY, "-I", VBlank.root.join("lib").to_s, path)

      assert_match(/`@f` is read here, and the line `@f \|\|= AnswerField.new\(self\)`/, said)
    end
  end

  def test_game_code_in_a_file_with_refinements_is_refused
    Dir.mktmpdir("refined") do |folder|
      path = File.join(folder, "refined.rb")
      written = ["module Refined; refine(Integer) { def abs = 3 }; end", "using Refined", "proc { k = 0; game_loop { k += 1 - k.abs } }"]
      File.write(path, written.join("\n"))
      game = eval(written.last, binding, path, 3) # rubocop:disable Security/Eval -- the game this test wrote

      refused("using", /refined.rb:2: Game code in a file with `using`/, on: :compiled, &game)
    end
  end

  # --- what only the line can answer ---

  def test_a_block_s_own_value_in_a_make_once
    agrees("[4].each { @q ||= it }", reads: %i[m], passes: 6, on: COMPILER) do
      k = 0
      m = 0
      game_loop do
        k += 1
        [4].each { @q ||= it } if k > 2
        [5].each { @q ||= it }
        [6].each { @r ||= _1 } if k > 3
        [7].each { @r ||= _1 }
        [8].each { m += once { 2 } + _1 }
        m = (m * 3 + @q + @r) % 100_003
      end
    end
    agrees("super in a right side", reads: %i[m], passes: 6, on: COMPILER) do
      asker = LazyAsker.new
      k = 0
      m = 0
      game_loop do
        k += 1
        m += k > 2 ? asker.first_number(4) : asker.first_number(5)
      end
    end
  end

  # A block written in `initialize` runs when it is called, and reads the fields as they are then.
  def test_a_once_that_calls_a_block_written_in_an_initialize
    agrees("once { asker.block.call }", reads: %i[k m], passes: 6, on: COMPILER) do
      asker = LazyAsker.new
      k = 0
      m = 0
      game_loop do
        k += 1
        asker.five if k > 3
        m += once { asker.block.call }
      end
    end
  end

  # --- a field of a part a once made ---

  def test_a_field_that_starts_nil_of_a_part_a_once_makes
    agrees("b = once { LazySub.new }; b.n = k if k > 2", reads: %i[m], passes: 5, on: COMPILER) do
      k = 0
      m = 0
      game_loop do
        k += 1
        b = once { LazySub.new }
        b.n = k > 2 ? k : nil
        m = (m * 3) + (b.n || 9)
      end
    end
  end

  # --- how many times the game is built ---

  # One build finds every field that is shared, however many there are.
  def test_fields_read_before_their_make_onces_cost_builds_once
    one = builds_of do |builds|
      builds << :built
      k = 0
      m = 0
      game_loop do
        k += 1
        m += @f0 || 1
        @f0 ||= 0 if k > 2
      end
    end
    twenty = builds_of do |builds|
      builds << :built
      k = 0
      m = 0
      game_loop do
        k += 1
        m += @f0 || 1
        @f0 ||= 0 if k > 2
        m += @f1 || 1
        @f1 ||= 1 if k > 2
        m += @f2 || 1
        @f2 ||= 2 if k > 2
        m += @f3 || 1
        @f3 ||= 3 if k > 2
        m += @f4 || 1
        @f4 ||= 4 if k > 2
        m += @f5 || 1
        @f5 ||= 5 if k > 2
        m += @f6 || 1
        @f6 ||= 6 if k > 2
        m += @f7 || 1
        @f7 ||= 7 if k > 2
        m += @f8 || 1
        @f8 ||= 8 if k > 2
        m += @f9 || 1
        @f9 ||= 9 if k > 2
        m += @f10 || 1
        @f10 ||= 10 if k > 2
        m += @f11 || 1
        @f11 ||= 11 if k > 2
        m += @f12 || 1
        @f12 ||= 12 if k > 2
        m += @f13 || 1
        @f13 ||= 13 if k > 2
        m += @f14 || 1
        @f14 ||= 14 if k > 2
        m += @f15 || 1
        @f15 ||= 15 if k > 2
        m += @f16 || 1
        @f16 ||= 16 if k > 2
        m += @f17 || 1
        @f17 ||= 17 if k > 2
        m += @f18 || 1
        @f18 ||= 18 if k > 2
        m += @f19 || 1
        @f19 ||= 19 if k > 2
      end
    end

    assert_operator one, :>, 1, "the game was not built again, so nothing was found"
    assert_operator twenty, :<=, one
  end

  # A build that does not know every played place yet may hand a verb what it will not be handed, and is built
  # again. An error of setup's own, or a fault in the build, is not: it stands at once.
  def test_only_an_error_of_what_a_verb_was_handed_builds_the_game_again
    assert_builds(1, VBlank::IR::InvariantError) { |builds| raise VBlank::IR::InvariantError, "a fault" if builds == 1 }
    assert_builds(1, ArgumentError) { |builds| raise ArgumentError, "file busy" if builds == 1 }
    assert_builds(1, NoMethodError) { |_| nil.no_such_method }
    assert_builds(2, ArgumentError) { |_| nil }
  end

  # The game whose setup runs the block above its loop, given how many times it was built, stops with +error+ after
  # +builds+ builds. Its per-frame code gives a verb too little.
  private def assert_builds(builds, error)
    log = RubyAnswers::Builds.new
    game = proc do
      log << :built
      k = 0
      game_loop do
        k += 1
        draw_rect_at(1)
      end
    end
    ended = proc do
      log << :built
      k = 0
      yield log.count
      game_loop { k += 1 }
    end
    assert_raises(error) { built_program(:compiled, &(builds == 1 ? ended : game)) }
    assert_equal builds, log.count
  end

  # How many times the game is built, its setup run with an Array to note each in.
  private def builds_of(&game)
    builds = RubyAnswers::Builds.new
    noted = proc { instance_exec(builds, &game) }
    built_program(:compiled, &noted)
    builds.count
  end

  private def answer_parts = [*super, "LazyFoe", "LazyPart", "LazyField", "LazySub", "LazyAsker"]
end
