# frozen_string_literal: true

require "test_helper"
require "ruby_answers"
require "fixtures/outside_helpers"

# What a game keeps outside its build, in a module's own variables.
module OutsideCount
  class << self
    attr_accessor :items, :settings, :step, :held

    def settings_once = self.settings ||= [1, 2]
    def count_global = $outside_count += 1 # rubocop:disable Style/GlobalVars -- the global a method of the game's changes
  end
end

# A module whose variable setup makes.
module OutsideLate
  def self.count = @count = (@count || 0) + 1
  def self.forget = (remove_instance_variable(:@count) if instance_variable_defined?(:@count))
end

# A class whose class variables setup changes, and makes.
class OutsideTally
  @@count = 0 # rubocop:disable Style/ClassVars -- the class variable setup changes

  def self.bump = @@count += 1 # rubocop:disable Style/ClassVars -- the class variable setup changes
  def self.late = @@late = (class_variable_defined?(:@@late) ? @@late : 0) + 1 # rubocop:disable Style/ClassVars -- the class variable setup makes

  def self.reset
    @@count = 0 # rubocop:disable Style/ClassVars -- the class variable setup changes
    remove_class_variable(:@@late) if class_variable_defined?(:@@late)
  end
end

# A Struct a constant holds.
OutsidePoint = Struct.new(:x)

# A Data a constant holds, whose list setup changes.
OutsideSpot = Data.define(:list)

# A module setup changes and then freezes, so it cannot be put back.
module OutsideSealed
  def self.seal
    @sealed = true
    freeze
  end
end

# A class whose class variables and class-level variable only its objects change, and a Method or a
# Proc.
class OutsideIds
  @@made = 0 # rubocop:disable Style/ClassVars -- the class variable setup changes
  @count = 0

  class << self
    attr_accessor :count

    def up = @@made += 1 # rubocop:disable Style/ClassVars -- as above

    def reset
      @@made = 0 # rubocop:disable Style/ClassVars -- as above
      @count = 0
    end
  end

  def next_made = @@made += 1 # rubocop:disable Style/ClassVars -- as above
  def next_count = self.class.count += 1
  def next_late = @@late = (self.class.class_variable_defined?(:@@late) ? @@late : 0) + 1 # rubocop:disable Style/ClassVars -- as above
end

# An object whose method finds a module by its name, which no line of setup's writes.
class OutsideNamer
  def count_named = Object.const_get(:OutsideLate).count
end

# A class whose class variable its superclass's took over, which Ruby raises on a read of.
class OutsideAbove; end
class OutsideBelow < OutsideAbove; end
OutsideBelow.class_variable_set(:@@over, 1)
OutsideAbove.class_variable_set(:@@over, 2)

# A plain object of the game's.
class OutsideBag
  attr_accessor :weight

  def initialize = @weight = 0
end

# The constants setup changes, made again before each test, since each test's setup changes them.
module OutsideTables
  MADE = { TABLE: -> { Hash.new { 0 } }, PLAIN: -> { { hits: 0 } }, POINT: -> { OutsidePoint.new(0) }, WORDS: -> { +"ab" },
           DICE: -> { Random.new(4) }, NAMES: -> { Set[:a] }, BAG: -> { OutsideBag.new }, BOX: -> { [1] },
           SPOT: -> { OutsideSpot.new(list: []) }, IDS: -> { {}.compare_by_identity },
           BIG: -> { Array.new(VBlank::RubyCompiler::OutsideState::BIG_DATA) { |at| [at] } },
           MAKER: -> { OutsideIds.new }, MAKERS: -> { [OutsideIds.new] }, MAKER_TABLE: -> { { a: OutsideIds.new } },
           TALLY_CALL: -> { OutsideHelpers::Tally.singleton_class.instance_method(:count_call).bind(OutsideHelpers::Tally) },
           NAMERS: -> { [OutsideNamer.new] }, UP: -> { OutsideIds.singleton_class.instance_method(:up).bind(OutsideIds) }, NEXT: -> { -> { OutsideIds.up } } }.freeze

  # Its constants stay as made, not frozen as a test file's are: setup changes them, as a game's can.
  def self.const_added(_name) = nil

  def self.fill
    remove_const(:LATE) if const_defined?(:LATE, false)
    MADE.each do |name, made|
      remove_const(name) if const_defined?(name, false)
      const_set(name, made.call)
    end
  end
end

# A module with a private `name` of its own, where Ruby's says what the module is called.
module OutsideNamed
  def self.stepped(number) = name(number)
  def self.name(number) = number + 5
  private_class_method :name
end

# Ruby runs setup once, and the compiler runs it again on each build that learns more. What setup changes outside the
# game (a module's or a class's variable, a global, an object a constant holds) is put back before each build after the
# first, so the game reads it changed once, as Ruby does; what cannot be put back is refused, naming it.
#
# Each game here is built more than once: its `once` in a `func` is found to be made as the game plays only by the
# first build. And each is played as Ruby from the state the test starts from, then built from it again.
class TestOutsideState < Minitest::Test
  include RubyAnswers

  # A module's variables, class variables, globals and constants are the whole process's, which a test in a Ractor
  # cannot change.
  runs_on_the_main_ractor!

  # Sets what the games here keep outside them as each test starts.
  private def reset
    OutsideCount.items = []
    OutsideCount.settings = nil
    OutsideCount.held = nil
    OutsideLate.forget
    OutsideTally.reset
    OutsideIds.reset
    OutsideIds.class_exec { remove_class_variable(:@@late) if class_variable_defined?(:@@late) }
    OutsideTables.fill
    OutsideHelpers.reset
    Object.module_exec { remove_const(:OUTSIDE_TOP) if const_defined?(:OUTSIDE_TOP, false) }
    steps = 0
    OutsideCount.step = -> { steps += 1 }
    $outside_count = 0 # rubocop:disable Style/GlobalVars -- the global setup changes
    $outside_late = nil # rubocop:disable Style/GlobalVars -- the global setup makes
  end

  def test_an_item_added_to_a_module_s_array_is_added_once
    alone do
      agrees_from_the_start("OutsideCount.items << 1, then << 2") do
        m = n = 0
        OutsideCount.items << 1
        func(:f) { n = once { OutsideCount.items.size } }
        OutsideCount.items << 2
        game_loop do
          call :f
          m += 1
        end
      end
    end
  end

  def test_a_module_with_a_private_name_of_its_own
    alone do
      agrees_from_the_start("OutsideNamed.stepped") do
        m = n = 0
        k = OutsideNamed.stepped(1)
        func(:f) { n = once { k } }
        game_loop do
          call :f
          m += OutsideNamed.stepped(m)
        end
      end
    end
  end

  def test_what_setup_changes_outside_is_changed_once
    alone do
      {
        "a global" => -> { $outside_count += 1 }, # rubocop:disable Style/GlobalVars -- the global setup changes
        "a global a method sets" => -> { OutsideCount.count_global },
        "a global set first" => -> { $outside_late = ($outside_late || 0) + 1 }, # rubocop:disable Style/GlobalVars -- the global setup makes
        "a class variable" => -> { OutsideTally.bump },
        "a class variable set first" => -> { OutsideTally.late },
        "a module's variable set first" => -> { OutsideLate.count },
        "a module's memo" => -> { (OutsideCount.settings_once << 3).size },
        "a Hash with a default" => -> { OutsideTables::TABLE[:hits] += 1 },
        "a Hash" => -> { OutsideTables::PLAIN[:hits] += 1 },
        "a Struct" => -> { OutsideTables::POINT.x += 1 },
        "a String" => -> { (OutsideTables::WORDS << "c").size },
        "a Set" => -> { (OutsideTables::NAMES << OutsideTables::NAMES.size).size },
        "an object's variable" => -> { OutsideTables::BAG.weight += 3 },
        "a Data's list" => -> { (OutsideTables::SPOT.list << 1).size },
        "a Hash by which object" => -> { (OutsideTables::IDS[+"k"] = 1) && OutsideTables::IDS.size },
        "a local a kept block changes" => -> { OutsideCount.step.call },
        "a class variable of a helper's" => -> { OutsideHelpers::Base.bump },
        "a class variable through a subclass" => -> { OutsideHelpers::Sub.bump },
        "a class variable of an included module" => -> { OutsideHelpers::User.new.hit },
        "an object of a class with no name" => -> { OutsideHelpers::ANON.go },
        "a constant named off a value" => -> { OutsideTables.itself::PLAIN[:hits] += 1 },
        "a constant not set yet" => -> { defined?(OutsideNowhere) ? 1 : 0 },
        "a constant set at the top" => lambda {
        set = Object.const_defined?(:OUTSIDE_TOP, false) ? 1 : 0
        Object.const_set(:OUTSIDE_TOP, 1) if set.zero?
        set
      },
      "a constant set" => lambda {
          set = OutsideTables.const_defined?(:LATE, false) ? 1 : 0
          OutsideTables.const_set(:LATE, 1) if set.zero?
          set
        }
      }.each do |name, change|
        reset
        agrees_from_the_start(name, &game_reading(&change))
      end
    end
  end

  # Setup reaches a class's own variables through nothing that names the class: an object, a Method
  # or a Proc a constant holds.
  def test_a_class_s_variables_reached_through_a_constant_s_value_are_changed_once
    alone do
      {
        "an object's class variable" => -> { OutsideTables::MAKER.next_made },
        "an object in an Array" => -> { OutsideTables::MAKERS[0].next_made },
        "an object in a Hash" => -> { OutsideTables::MAKER_TABLE[:a].next_made },
        "an object's class-level variable" => -> { OutsideTables::MAKER.next_count },
        "a class variable an object sets first" => -> { OutsideTables::MAKER.next_late },
        "a Method" => -> { OutsideTables::UP.call },
        "a Proc" => -> { OutsideTables::NEXT.call }
      }.each do |name, change|
        reset
        agrees_from_the_start(name, &game_reading(&change))
      end
    end
  end

  def test_a_variable_a_method_of_an_object_in_an_array_finds_by_name_is_changed_once
    alone do
      agrees_from_the_start("a module found by name", &game_reading { OutsideTables::NAMERS[0].count_named })
    end
  end

  # Ruby raises on a read of a class variable a superclass's took over. The build passes over that
  # one, and does not take it away.
  def test_a_class_variable_taken_over_by_a_superclass_s_is_passed_over
    alone do
      agrees_from_the_start("a class variable beside them", &game_reading { OutsideTally.bump })

      assert_includes OutsideBelow.class_variables(false), :@@over
    end
  end

  # Another game's class variable, or a test helper's, is not this game's to put back.
  def test_a_class_variable_of_a_file_that_is_not_the_games_is_not_put_back
    alone do
      built_program(:compiled) do
        OutsideTables::TALLY_CALL.call
        n = 0
        func(:f) { n = once { 1 } }
        game_loop { call :f }
      end

      assert_operator OutsideHelpers::Tally.calls, :>, 1
    end
  end

  # A game built once runs setup once, as Ruby does, and nothing is put back.
  def test_a_game_built_once_changes_what_is_outside_once
    alone do
      built_program(:compiled) do
        OutsideCount.items << 1
        game_loop { clear_screen(:black) }
      end

      assert_equal [1], OutsideCount.items
    end
  end

  def test_what_cannot_be_put_back_is_refused
    alone do
      {
        "a Random's state" => [/`OutsideTables::DICE`, changed while the game builds/, -> { OutsideTables::DICE.rand(100) }],
        "a constant set to another object" =>
          [/`OutsideTables::BOX`, changed while the game builds/, -> { OutsideTables.module_exec { remove_const(:BOX) && const_set(:BOX, [2]) }.size }],
        "an object frozen since" => [/`OutsideCount`'s `@items`, changed while the game builds/, -> { (OutsideCount.items << 1).freeze.size }],
        "a module frozen since" => [/`OutsideSealed`'s `@sealed`, changed while the game builds/, -> { OutsideSealed.frozen? ? 1 : OutsideSealed.seal && 1 }]
      }.each do |name, (words, change)|
        reset
        refused(name, words, on: :compiled, &game_reading(&change))
      end
    end
  end

  # An object whose state no Ruby method shows is taken as changed once setup asks something of it, as is one with no
  # Kernel to ask.
  def test_an_object_whose_state_is_not_shown_asked_of_is_refused
    alone do
      [[[1, 2].each, -> { OutsideCount.held.next }], [BasicObject.new, -> { OutsideCount.held.instance_eval { 1 } }]].each do |held, asked|
        reset
        OutsideCount.held = held
        refused("held", /`OutsideCount`'s `@held`, changed while the game builds/, on: :compiled, &game_reading(&asked))
      end
    end
  end

  # ...and is left alone where setup asks nothing of it, or only reads it. A plain Object keeps nothing but its
  # instance variables, so setup may ask it anything.
  def test_an_object_whose_state_is_not_shown_left_alone_builds
    alone do
      agrees_from_the_start("an Enumerator kept", also: -> { OutsideCount.held = [1, 2].each }, &game_reading { 4 })
      agrees_from_the_start("an Enumerator read", also: -> { OutsideCount.held = [1, 2].each }, &game_reading { OutsideCount.held.inspect.size })
      agrees_from_the_start("a plain Object as a key", also: -> { OutsideCount.held = Object.new }, &game_reading { { OutsideCount.held => 1 }.size })
      agrees_from_the_start("a plain Object asked", also: -> { OutsideCount.held = Object.new }, &game_reading { OutsideCount.held.tap { nil } && 1 })
    end
  end

  # A stepped range
  # (`(10..90).step(5)`) is an object whose state no Ruby method shows, but only `next` and its kin
  # move it: `min_by`, `each` and `sum` start over each time, so reading it in setup changes
  # nothing.
  def test_a_stepped_range_read_in_setup_builds_and_one_moved_on_is_refused
    alone do
      reads = {
        "min_by" => -> { OutsideCount.held.min_by { |each| (each - 33).abs } },
        "each" => -> { total = 0; OutsideCount.held.each { |each| total += each }; total }, # rubocop:disable Style/Semicolon
        "sum" => -> { OutsideCount.held.sum },
        "to_a" => -> { OutsideCount.held.to_a.size }
      }
      reads.each do |name, read|
        agrees_from_the_start("a stepped range, #{name}", also: -> { OutsideCount.held = (10..90).step(5) }, &game_reading(&read))
      end
      reset
      OutsideCount.held = (10..90).step(5)
      refused("a stepped range moved on", /`OutsideCount`'s `@held`, changed while the game builds/, on: :compiled,
                                         &game_reading { OutsideCount.held.next })
    end
  end

  # Each method that walks a stepped range a number at a time is a move, as `next` is.
  def test_each_walking_method_of_a_stepped_range_is_refused
    alone do
      { "peek" => -> { OutsideCount.held.peek }, "next_values" => -> { OutsideCount.held.next_values.size },
        "rewind" => -> { OutsideCount.held.rewind && 1 }, "peek_values" => -> { OutsideCount.held.peek_values.size } }.each do |name, walk|
        reset
        OutsideCount.held = (10..90).step(5)
        refused("a stepped range, #{name}", /`OutsideCount`'s `@held`, changed while the game builds/, on: :compiled, &game_reading(&walk))
      end
    end
  end

  # A stepped range and another object whose state no method shows are both kept: the one read is
  # left alone and the other moved on is refused, whichever is asked.
  def test_a_stepped_range_beside_an_enumerator_is_read_and_the_enumerator_moved_on_refused
    alone do
      OutsideCount.items = [(10..90).step(5), [1, 2].each]
      read_range = -> { OutsideCount.items.first.sum }
      agrees_from_the_start("a stepped range read beside an Enumerator", also: -> { OutsideCount.items = [(10..90).step(5), [1, 2].each] },
                            &game_reading(&read_range))
      reset
      OutsideCount.items = [(10..90).step(5), [1, 2].each]
      refused("the Enumerator moved on", /changed while the game builds/, on: :compiled, &game_reading { OutsideCount.items.last.next })
    end
  end

  # Every kind of object whose state no Ruby method shows is watched as an Enumerator part way
  # through is: asked something that can move it, it is refused, and asked only what reads it, or
  # nothing, the game builds. A frozen one cannot take a hook of its own, and is found by tracing
  # the calls instead (Ruby itself stops a move of it).
  def test_each_kind_of_object_whose_state_is_not_shown_is_refused_when_moved
    alone do
      {
        "a Fiber" => [-> { Fiber.new { 1 } }, -> { OutsideCount.held.resume }],
        "a lazy Enumerator" => [-> { (1..3).lazy.map { |each| each * 2 } }, -> { OutsideCount.held.next }],
        "a chained Enumerator" => [-> { [1].each + [2].each }, -> { OutsideCount.held.rewind && 1 }],
        "a plain Enumerator peeked" => [-> { [1, 2].each }, -> { OutsideCount.held.peek }]
      }.each do |name, (make, move)|
        reset
        OutsideCount.held = make.call
        refused(name, /`OutsideCount`'s `@held`, changed while the game builds/, on: :compiled, &game_reading(&move))
        reset
        agrees_from_the_start("#{name} read", also: -> { OutsideCount.held = make.call },
                                              &game_reading { OutsideCount.held.respond_to?(:next) ? 4 : OutsideCount.held.inspect.size })
      end
    end
  end

  # A call that skips the lookup a hook is found by moves the object all the same: an alias of the
  # method, the method asked of its class (`bind_call`), and a Method made before setup.
  def test_a_call_that_skips_the_lookup_of_a_hooked_method_is_refused
    alone do
      aliased = lambda do
        (10..90).step(5).tap { |range| range.singleton_class.alias_method(:take_next, :next) }
      end
      {
        "an alias of next" => [aliased, -> { OutsideCount.held.take_next }],
        "bind_call" => [-> { [1, 2].each }, -> { Enumerator.instance_method(:next).bind_call(OutsideCount.held) }],
        "a Method made before setup" => [-> { [1, 2].each }, -> { OutsideCount.step.call }]
      }.each do |name, (make, move)|
        reset
        OutsideCount.held = make.call
        OutsideCount.step = Enumerator.instance_method(:next).bind(OutsideCount.held)
        refused(name, /`OutsideCount`'s `@held`, changed while the game builds/, on: :compiled, &game_reading(&move))
      end
    end
  end

  # A Proc made from a method, kept outside the build, calls without the lookup a hook is found by,
  # so setup is traced call by call while one is kept.
  def test_a_proc_made_from_a_method_and_kept_outside_is_refused_when_it_moves_the_object
    alone do
      reset
      OutsideCount.held = [1, 2].each
      OutsideCount.step = Enumerator.instance_method(:next).bind(OutsideCount.held).to_proc
      refused("a Proc from a method", /`OutsideCount`'s `@held`, changed while the game builds/, on: :compiled,
                                      &game_reading { OutsideCount.step.call })
    end
  end

  # What only reads an object's variables is not a move, as the compiler itself reads them, and
  # `initialize` sent again to an Enumerator that is kept restarts it.
  def test_reading_the_variables_of_a_kept_enumerator_builds_and_restarting_it_is_refused
    alone do
      agrees_from_the_start("an Enumerator's variables read", also: -> { OutsideCount.held = [1, 2].each },
                                                              &game_reading { OutsideCount.held.instance_variables.size })
      reset
      OutsideCount.held = [1, 2].each
      restart = -> { OutsideCount.held.__send__(:initialize) { |yielder| yielder << 1 } && 1 } # rubocop:disable VBlank/ReachAround -- the call under test is a private `initialize` sent again
      refused("an Enumerator restarted", /`OutsideCount`'s `@held`, changed while the game builds/, on: :compiled,
                                         &game_reading(&restart))
    end
  end

  # A frozen Enumerator cannot take a hook of its own, so setup is traced call by call while it is
  # kept, and it is still left alone where setup only reads it.
  def test_a_frozen_enumerator_read_in_setup_builds
    alone do
      agrees_from_the_start("a frozen Enumerator read", also: -> { OutsideCount.held = [1, 2].each.freeze },
                                                        &game_reading { OutsideCount.held.inspect.size })
    end
  end

  # A local around the game's block is outside it too: in a game's file, a local of the file.
  def test_a_local_around_the_game_s_block_is_changed_once
    alone do
      count = 0
      game = proc do
        count += 1
        k = count
        m = n = 0
        func(:f) { n = once { k } }
        game_loop do
          call :f
          m += 1
        end
      end
      agrees_from_the_start("count += 1 around the block", also: -> { count = 0 }, &game)
    end
  end

  # The locals around the game's block are read for what setup can run: a block of the game's, an object of the game's
  # class, and a block or an object of no file of the game's.
  def test_what_locals_around_the_block_hold_is_read
    alone do
      bag = OutsideTables::BAG
      printer = :to_s.to_proc
      plain = BasicObject.new
      grow = -> { OutsideCount.items << 1 }
      game = proc do
        grow.call
        k = OutsideCount.items.size + bag.weight + printer.call(1).size + (plain.equal?(plain) ? 1 : 0)
        m = n = 0
        func(:f) { n = once { k } }
        game_loop do
          call :f
          m += 1
        end
      end
      agrees_from_the_start("locals around the block", &game)
    end
  end

  # Big data each build copies is told of, and only where setup reads it: a table per-frame code alone reads is never
  # copied.
  def test_big_data_setup_reads_is_told_of
    alone do
      read = copied_warnings do
        k = OutsideTables::BIG.size
        m = 0
        game_loop { m += k }
      end
      unread = copied_warnings do
        m = 0
        game_loop { m += OutsideTables::BIG.size }
      end

      assert_equal 1, read.size
      assert_match(/Setup reads `OutsideTables::BIG`, which holds \d+ objects and is not frozen.*To fix this, freeze it/, read.first)
      assert_empty unread
    end
  end

  # A game file that sets a constant in setup reaches every constant of the game's: Ruby sets it once.
  def test_a_constant_set_in_setup_is_set_once
    require "fixtures/outside_constant_game"
    alone do
      agrees_from_the_start("SET_IN_SETUP = ...", also: -> { OutsideConstantGame.forget }, &OutsideConstantGame::GAME)
    end
  end

  def test_a_module_answering_constants_itself_is_looked_through
    require "fixtures/outside_labels_game"
    alone do
      agrees_from_the_start("Labels.constants", also: -> { OutsideLabelsGame.forget }, &OutsideLabelsGame::GAME)
    end
  end

  # Builds take turns, since each puts back what is outside: a build on a thread that setup starts and waits for would
  # wait for ever, so it is refused in words.
  def test_a_build_on_a_thread_setup_started_is_refused
    test = self
    inner = game_reading { 1 }
    refusals = []
    built_program(:compiled, &game_reading do
      refusals << Thread.new do
        test.instance_exec { built_program(:compiled, &inner) }
        nil
      rescue VBlank::BuildError => e
        e.message
      end.value
      1
    end)

    assert_match(/built on a thread that the build of another game started.*To fix this, build the game after setup ends/, refusals.last)
  end

  # A block made from a Symbol has no locals to put back, and reading one changes nothing.
  def test_a_block_made_from_a_symbol_is_left_alone
    alone do
      agrees_from_the_start("a block made from a Symbol", also: -> { OutsideCount.held = :upcase.to_proc }, &game_reading { OutsideCount.held.call("a").size })
    end
  end

  # A game built more than once whose setup works out +change+ and reads it in a `once` in a `func`.
  # Its builds are counted in @counted. It calls +change+ rather than running it on the builder, since a block run by a
  # name given would let setup reach every constant (OutsideReach), and the case is about what setup names.
  private def game_reading(&change)
    builds = @counted = RubyAnswers::Builds.new
    proc do
      builds << :built
      k = change.call # rubocop:disable Performance/RedundantBlockCall -- the game runs after this method has returned
      m = n = 0
      func(:f) { n = once { k } }
      game_loop do
        call :f
        m += 1
      end
    end
  end

  # Runs the block alone, as a build on the compiler runs: the tests here change what every game keeps outside it.
  private def alone(&)
    VBlank::RubyCompiler.building_alone do
      reset
      yield
    ensure
      reset
    end
  end

  # The warnings a build of +game+ gives of big data it copies.
  private def copied_warnings(&game)
    evaluated = VBlank::Cartridge::EvaluatedGame.new(game_block_for(:compiled, game))
    VBlank::IR::ProgramChecks.findings_for!(evaluated.program, checks: evaluated.checks).warnings.map(&:message).grep(/not frozen/)
  end

  # The case named +name+ answers as Ruby does after each of three passes, played as Ruby and built each from the
  # state the test starts from (#setup), and +also+ sets.
  # A game made by #game_reading is held to being built more than once, or nothing was put back.
  private def agrees_from_the_start(name, also: -> {}, &game)
    counted = @counted
    @counted = nil
    also.call
    ruby = ruby_answers_by_pass(3, %i[n], &game)
    reset
    also.call
    start = ruby_answers(0, %i[n], &game)
    reset
    also.call
    counted&.clear
    differences = differences_by_pass(built_program(:compiled, &game), ruby, start)
    assert_empty differences, "#{name}: the game built does not answer as Ruby does"
    assert_operator counted.count, :>, 1, "#{name}: the game was built once, so nothing was put back" if counted
  end
end
