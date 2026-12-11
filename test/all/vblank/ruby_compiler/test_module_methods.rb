# frozen_string_literal: true

require "test_helper"
require "ruby_answers"
require "forwardable"

# Functions of the game's own, each way they are written.
module FunctionsOfAModule
  STEP = 3

  def self.twice(number) = number * 2

  def self.steps(number, count = 2)
    return 0 if number > 10

    total = 0
    count.times { total += step_of(number) }
    total
  end

  def self.step_of(number) = number + STEP
  private_class_method :step_of

  module_function

  def wrapped(number, most) = number >= most ? 0 : number
end

# A module that answers with its own methods.
module FunctionsExtended
  extend self

  def sum(one, other) = one + other
  def doubled(number) = sum(number, number)
end

# A class whose methods make its objects, or answer of one.
class FunctionsOfAClass
  attr_reader :at

  def self.start(at) = new(at)
  def self.farther?(one, number) = one.at > number

  def initialize(at) = @at = at
  def move(by) = @at += by

  def self.hidden = 1
  private_class_method :hidden
end

# A function that asks VBlank's own for an answer.
module FunctionsAskingTheLibrary
  RED_LINE = __LINE__ + 1
  def self.red = VBlank::Graphics::Color.from_hex("ff0000")
end

# A class whose `size` is a method Ruby's library writes for it.
class FunctionsDelegating
  extend Forwardable
  def_delegator :@items, :size

  def initialize = @items = [1, 2]
end

# A module that keeps a number of its own.
module FunctionsWithAField
  @count = 0

  class << self
    attr_reader :count

    def add(by) = @count += by
    def seen = @count
  end
end

# A part whose routines change its own fields.
class FunctionsRoutine
  attr_reader :n

  def initialize(game)
    @n = 0
    game.func(:count) { @n += step }
  end

  def declare_more(game)
    game.func(:count_more) { @n += 100 if @n > 1 }
  end

  private def step = 1
end

# A class that says what it matches.
class FunctionsMatch
  def self.===(other) = other > 3
end

# Methods of the game's own modules and classes, called on the module in per-frame code (RubyCompiler::Methods).
class TestModuleMethods < Minitest::Test
  include RubyAnswers

  def test_a_function_of_a_module
    agrees("a module's", reads: %i[m n], passes: 6, on: COMPILER) do
      m = 0
      n = 0
      game_loop do
        m += FunctionsOfAModule.twice(m) + 1
        n += FunctionsOfAModule.steps(m) + FunctionsOfAModule.steps(1, 3)
        m = FunctionsOfAModule.wrapped(m, 20)
        n += FunctionsExtended.doubled(m)
      end
    end
  end

  def test_a_method_of_a_class
    agrees("a class's", reads: %i[m n], passes: 4, on: COMPILER) do
      ball = FunctionsOfAClass.new(1)
      m = 0
      n = 0
      game_loop do
        m += 1
        ball.move(m)
        made = FunctionsOfAClass.start(m)
        made.move(2)
        n += 1 if FunctionsOfAClass.farther?(ball, 4)
        n += 10 if FunctionsOfAClass.farther?(made, 4)
      end
    end
  end

  # A routine a part declares runs as the part, as it is made and after.
  def test_a_routine_that_a_part_declares
    agrees("func in initialize", reads: %i[m], passes: 4, on: COMPILER) do
      part = FunctionsRoutine.new(self)
      m = 0
      part.declare_more(self)
      game_loop do
        call :count
        call :count_more
        m += part.n
      end
    end
  end

  # `when` asks a class's own `===`, of a number.
  def test_a_class_s_own_case_equality
    agrees("own ===", reads: %i[m n], passes: 6, on: COMPILER) do
      m = 0
      n = 0
      game_loop do
        m += 1
        case m
        when FunctionsMatch then n += 10
        else n += 1
        end
        n += 10_000 if FunctionsMatch === m # rubocop:disable Style/CaseEquality -- what `when` asks
      end
    end
  end

  # A method a module keeps to itself is Ruby's NoMethodError, on the pass the line runs.
  def test_a_private_function_stops
    stops("a private one", /private method 'step_of' called for module FunctionsOfAModule \(NoMethodError\)/, passes: 3, on: COMPILER) do
      m = 0
      game_loop do
        m += 1
        m += FunctionsOfAModule.step_of(m) if m > 1
      end
    end
    stops("a private one of a class", /private method 'hidden' called for class FunctionsOfAClass \(NoMethodError\)/, passes: 3, on: COMPILER) do
      m = 0
      game_loop do
        m += 1
        m += FunctionsOfAClass.hidden if m > 1
      end
    end
  end

  def test_a_field_of_a_module_that_the_game_changes_is_refused
    refused("a module's field", /A field of a part that no local of setup holds/, on: :compiled) do
      m = 0
      game_loop { m += FunctionsWithAField.add(1) }
    end
  end

  # A module a local of setup holds is a part like any other, and its field takes no name a class's `game_variables`
  # gives.
  def test_a_field_of_a_module_a_local_holds_that_the_game_changes
    # Played as a game alone: Ruby's run plays in a Ractor, which may not change a module's field.
    player = played_game(3, :compiled) do
      tally = FunctionsWithAField
      m = 0
      game_loop { m += tally.add(1) }
    end

    assert_equal 1 + 2 + 3, player[:m]
  end

  def test_a_field_of_a_module_that_the_game_reads
    agrees("a module's field, read", reads: %i[m], passes: 2, on: COMPILER) do
      m = 1
      game_loop { m += FunctionsWithAField.seen + FunctionsWithAField.count }
    end
  end

  def test_vblank_s_own_are_refused
    refused("VBlank's", /`from_hex`, a method of VBlank's own,/, on: :compiled) { m = 0; game_loop { m += VBlank::Graphics::Color.from_hex("ff0000") } }
  end

  # The refusal names the game's line that called the method, not the library's line that defines it.
  def test_vblank_s_own_called_by_a_game_method_is_refused_at_the_game_s_line
    line = FunctionsAskingTheLibrary::RED_LINE
    refused("VBlank's", /test_module_methods\.rb:#{line}: `from_hex`, a method of VBlank's own,/, on: :compiled) do
      m = 0
      game_loop { m += FunctionsAskingTheLibrary.red }
    end
  end

  def test_a_method_ruby_s_library_made_is_refused_at_the_game_s_line
    line = __LINE__ + 4
    refused("Ruby's", /test_module_methods\.rb:#{line}: `size`, a method made by Ruby's `forwardable`,/, on: :compiled) do
      m = 0
      kept = FunctionsDelegating.new
      game_loop { m += kept.size }
    end
  end

  def test_ruby_s_own_are_refused
    refused("Math", /`sqrt` on Module/, on: :compiled) { m = 0; game_loop { m += 1; m = Math.sqrt(m) } }
  end

  # A game's constant is the game's in a file of a part in a folder of the game's too.
  def test_a_constant_of_the_game_s_file_in_a_file_of_its_folder
    Dir.mktmpdir do |folder|
      main = File.join(folder, "folder_game.rb")
      part = File.join(folder, "folder_game", "part.rb")
      FileUtils.mkdir_p(File.dirname(part))
      File.write(part, "class FolderPart; def step = FolderStep::BY; end")
      File.write(main, "module ::FolderStep; BY = 4; end; proc { part = FolderPart.new; m = 0; game_loop { m += part.step } }")
      load part
      game = load_game(main)

      assert_equal 8, played_game(2, :compiled, &game)[:m]
    end
  end

  # The game whose block is the file's last line.
  private def load_game(path) = eval(File.read(path), binding, path, 1) # rubocop:disable Security/Eval -- the game this test wrote
end
