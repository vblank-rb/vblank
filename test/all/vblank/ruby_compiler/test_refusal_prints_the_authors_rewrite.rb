# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A kind of enemy, a guard that holds one, and a field of a status bar.
RewriteKind = Struct.new(:name, :shootable)
RewriteGuard = Struct.new(:kind, :from, :alive)
RewriteField = Struct.new(:name, :label)
RewriteArt = Struct.new(:rule_width)

# Methods that read only constants.
class RewriteConstantOnly
  KINDS = [RewriteKind.new(:dog, true), RewriteKind.new(:wall, false)].freeze
  ALL = KINDS

  def shootable_kinds = KINDS.select(&:shootable).map(&:name)

  def all = ALL.select(&:shootable)

  def shootable? = KINDS.select(&:shootable).any?
end

# The same methods, written as the refusals say.
class RewriteConstantOnlyFixed
  KINDS = [RewriteKind.new(:dog, true), RewriteKind.new(:wall, false)].freeze
  ALL = KINDS
  SHOOTABLE_KINDS = KINDS.select(&:shootable).map(&:name).freeze
  ALL_ANSWER = ALL.select(&:shootable).freeze
  SHOOTABLE = KINDS.select(&:shootable).any?.freeze

  def shootable_kinds = SHOOTABLE_KINDS

  def all = ALL_ANSWER

  def shootable? = SHOOTABLE
end

# Class methods that read only constants.
class RewriteBar
  FIELDS = [RewriteField.new(:score, "SCORE"), RewriteField.new(:face, nil)].freeze

  def self.labelled = FIELDS.reject { |field| field.label.nil? }

  def self.boundaries(art, across: 240)
    FIELDS.each_cons(2).map { |before, after| [before.name, after.name, art.rule_width, across] }
  end

  def self.layout(art)
    at = 0
    FIELDS.to_h { |field| [field.name, at].tap { at += art.rule_width } }
  end
end

# The same method, written as the refusal says.
class RewriteBarFixed
  FIELDS = RewriteBar::FIELDS
  LABELLED = FIELDS.reject { |field| field.label.nil? }.freeze

  def self.labelled = LABELLED
end

# Methods that read fields setup sets, or fields the game changes.
class RewriteGuards
  KINDS = [RewriteKind.new(:dog, true), RewriteKind.new(:ss, true)].freeze

  def initialize(guards)
    @guards = guards
    @score = 0
  end

  attr_reader :score

  def bump = @score += 1

  def kinds = KINDS.select { |kind| @guards.any? { |guard| guard.kind == kind.name } }.map(&:name)

  def living = @guards.select(&:alive)

  def from(wanted) = @guards.select { |guard| guard.from >= wanted }

  def kill_first = @guards.first.alive = false

  def any_shot? = @guards.select(&:alive).any?

  def early
    return [] if @guards.empty?

    KINDS.select { |kind| @guards.any? { |guard| guard.kind == kind.name } }.map(&:name)
  end

  def counted(count = 2)
    KINDS.select { |kind| @guards.any? { |guard| guard.kind == kind.name } }.map(&:name).take(count)
  end
end

# The same methods, written as the refusals say.
class RewriteGuardsFixed
  KINDS = [RewriteKind.new(:dog, true), RewriteKind.new(:ss, true)].freeze

  def initialize(guards)
    @guards = guards
    @kinds = KINDS.select { |kind| @guards.any? { |guard| guard.kind == kind.name } }.map(&:name)
    @from_answer = from(2)
    @any_shot = @guards.select(&:alive).any?
  end

  attr_reader :kinds, :from_answer

  def any_shot? = @any_shot

  def from(wanted) = @guards.select { |guard| guard.from >= wanted }
end

# A method that hands each cell to a block, or gives an Enumerator.
class RewriteCells
  def initialize
    @width = 2
    @height = 2
  end

  def each_cell
    return enum_for(:each_cell) unless block_given?

    @height.times { |y| @width.times { |x| yield x, y } }
  end

  def area(x, y) = (x + y) % 2
end

# The same method, written as the refusal says.
class RewriteCellsFixed
  def initialize
    @width = 2
    @height = 2
    @each_cell_list = each_cell.to_a
  end

  attr_reader :each_cell_list

  def each_cell
    return enum_for(:each_cell) unless block_given?

    @height.times { |y| @width.times { |x| yield x, y } }
  end
end

# A method that asks another of its own methods, and one that calls the two levels.
class RewriteOuter
  KINDS = [RewriteKind.new(:dog, true)].freeze

  def inner = KINDS.select(&:shootable).map(&:name)

  def outer = inner.length
end

# A method that builds a collection is refused with a fix written from the method's own code, where
# the compiler can show the fix is right, and with the plain reason where it cannot.
class TestRefusalPrintsTheAuthorsRewrite < Minitest::Test
  include RubyAnswers
  include KeptCallsOff

  COMPILER = RubyAnswers::COMPILER
  RefusalRewrite = VBlank::RubyCompiler::RefusalRewrite
  runs_on_the_main_ractor!

  # --- tests ---

  def test_a_method_that_reads_only_constants_is_given_a_constant
    words = refusal_of do
      screen :bitmap
      part = RewriteConstantOnly.new
      total = 0
      game_loop { total = part.shootable_kinds.length }
    end

    assert_match(/\.rb:\d+: `\w+` in `RewriteConstantOnly#shootable_kinds` cannot run/, words)
    assert_includes words, "SHOOTABLE_KINDS = KINDS.select(&:shootable).map(&:name).freeze"
    assert_includes words, "def shootable_kinds = SHOOTABLE_KINDS"
    assert_match(/Called from .*test_refusal_prints_the_authors_rewrite\.rb:\d+/, words)
    assert_match(/^It builds a new collection/, words)
  end

  def test_the_constants_the_refusals_name_give_rubys_answer
    agrees("constants", reads: %i[total], passes: 2, on: COMPILER) do
      screen :bitmap
      part = RewriteConstantOnlyFixed.new
      total = 0
      game_loop do
        total = part.shootable_kinds.length + part.all.length
        total += 10 if part.shootable?
      end
    end
  end

  def test_a_constant_is_named_so_that_it_clashes_with_none
    words = refusal_of do
      screen :bitmap
      part = RewriteConstantOnly.new
      total = 0
      game_loop { total = part.all.length }
    end

    assert_includes words, "ALL_ANSWER = ALL.select(&:shootable).freeze"
    refute_includes words, "  ALL = ALL"
  end

  def test_a_name_that_ends_in_a_question_mark_is_given_valid_code
    words = refusal_of do
      screen :bitmap
      part = RewriteConstantOnly.new
      total = 0
      game_loop { total = part.shootable? ? 1 : 0 }
    end

    assert_includes words, "SHOOTABLE = KINDS.select(&:shootable).any?.freeze"
    assert_includes words, "def shootable? = SHOOTABLE"
  end

  def test_a_class_method_keeps_its_self
    words = refusal_of do
      screen :bitmap
      total = 0
      game_loop { total = RewriteBar.labelled.length }
    end

    assert_includes words, "RewriteBar.labelled"
    assert_includes words, "LABELLED = FIELDS.reject { |field| field.label.nil? }.freeze"
    assert_includes words, "def self.labelled = LABELLED"
  end

  def test_the_class_method_the_refusal_names_gives_rubys_answer
    agrees("class method", reads: %i[total], passes: 2, on: COMPILER) do
      screen :bitmap
      total = 0
      game_loop { total = RewriteBarFixed.labelled.length }
    end
  end

  def test_a_method_with_a_return_is_given_no_code
    words = refusal_of do
      screen :bitmap
      part = RewriteGuards.new([RewriteGuard.new(:dog, 1, true)])
      total = 0
      game_loop { total = part.early.length }
    end

    assert_includes words, "so no code is printed"
    refute_includes words, "EARLY ="
  end

  def test_a_default_argument_the_call_does_not_give_is_read_in_the_body_so_no_code_is_printed
    words = refusal_of do
      screen :bitmap
      part = RewriteGuards.new([RewriteGuard.new(:dog, 1, true)])
      total = 0
      game_loop { total = part.counted.length }
    end

    refute_includes words, "COUNTED ="
    assert_includes words, "so no code is printed"
  end

  def test_a_method_that_reads_fields_setup_sets_is_given_a_field
    words = refusal_of do
      screen :bitmap
      part = RewriteGuards.new([RewriteGuard.new(:dog, 1, true)])
      total = 0
      game_loop { total = part.kinds.length }
    end

    assert_includes words, "`select` in `RewriteGuards#kinds`"
    assert_includes words, "@kinds = KINDS.select { |kind|"
    assert_includes words, "attr_reader :kinds"
    assert_includes words, "Delete `def kinds`."
  end

  def test_the_fields_the_refusals_name_give_rubys_answer
    agrees("fields", reads: %i[total], passes: 2, on: COMPILER) do
      screen :bitmap
      part = RewriteGuardsFixed.new([RewriteGuard.new(:dog, 3, true), RewriteGuard.new(:ss, 1, 0)])
      total = 0
      game_loop do
        total = part.kinds.length + part.from_answer.length
        total += 10 if part.any_shot?
      end
    end
  end

  def test_a_name_that_ends_in_a_question_mark_is_given_a_reader_that_is_valid_code
    words = refusal_of do
      screen :bitmap
      part = RewriteGuards.new([RewriteGuard.new(:dog, 1, true)])
      total = 0
      game_loop { total = part.any_shot? ? 1 : 0 }
    end

    assert_includes words, "@any_shot = @guards.select(&:alive).any?"
    assert_includes words, "def any_shot? = @any_shot"
  end

  def test_a_field_whose_items_the_game_changes_has_no_fixed_answer
    words = refusal_of do
      screen :bitmap
      part = RewriteGuards.new([RewriteGuard.new(:dog, 1, true), RewriteGuard.new(:ss, 1, true)])
      total = 0
      game_loop do
        part.kill_first
        total = part.living.length
      end
    end

    assert_includes words, "No fixed answer exists"
    assert_includes words, "alive"
    assert_includes words, "work the answer out on each pass"
    refute_includes words, "@living ="
  end

  def test_a_call_given_plain_values_is_given_the_call_in_setup
    words = refusal_of do
      screen :bitmap
      part = RewriteGuards.new([RewriteGuard.new(:dog, 1, true)])
      total = 0
      game_loop { total = part.from(2).length }
    end

    assert_includes words, "@from_answer = from(2)"
    assert_includes words, "attr_reader :from_answer"
  end

  def test_a_call_given_a_value_the_game_works_out_says_which_argument_decides
    words = refusal_of do
      screen :bitmap
      part = RewriteGuards.new([RewriteGuard.new(:dog, 1, true)])
      total = 0
      game_loop do
        total += 1
        total = part.from(total).length
      end
    end

    assert_includes words, "depends on what it is given (`total`)"
    refute_includes words, "@from_answer ="
  end

  def test_a_class_method_given_an_object_says_which_argument_decides
    words = refusal_of do
      screen :bitmap
      art = RewriteArt.new(2)
      total = 0
      game_loop { total = RewriteBar.layout(art).length }
    end

    assert_includes words, "depends on what it is given (`art`)"
  end

  def test_a_class_method_that_pairs_neighbours_names_its_line
    words = refusal_of do
      screen :bitmap
      art = RewriteArt.new(2)
      total = 0
      game_loop { total = RewriteBar.boundaries(art).length }
    end

    assert_match(/`\w+` in `RewriteBar\.boundaries` cannot run/, words)
  end

  def test_a_method_that_gives_cells_to_a_block_is_given_a_list
    words = refusal_of do
      screen :bitmap
      part = RewriteCells.new
      total = 0
      game_loop { total = part.each_cell.count }
    end

    assert_includes words, "`enum_for` in `RewriteCells#each_cell`"
    assert_includes words, "@each_cell_list = each_cell.to_a"
    assert_includes words, "attr_reader :each_cell_list"
  end

  def test_the_list_the_refusal_names_gives_rubys_answer
    agrees("cells", reads: %i[total], passes: 2, on: COMPILER) do
      screen :bitmap
      part = RewriteCellsFixed.new
      total = 0
      game_loop { total = part.each_cell_list.length }
    end
  end

  def test_the_method_that_builds_is_named_where_a_method_calls_it
    words = refusal_of do
      screen :bitmap
      part = RewriteOuter.new
      total = 0
      game_loop { total = part.outer }
    end

    assert_includes words, "`RewriteOuter#inner`"
    refute_includes words, "RewriteOuter#outer"
  end

  def test_a_refusal_with_a_fix_of_its_own_keeps_it
    error = assert_raises(VBlank::RubyCompiler::Refused) do
      VBlank.game("ROOMPART", consoles: [game_console], rooms: { RewriteDot => 8 }) do
        screen :bitmap
        level = RewriteRoomLevel.new
        total = 0
        game_loop { total = level.total }
      end.program(console: game_console)
    end

    assert_includes error.message, "rooms: { #{RewriteDot.name} => 140 }"
    refute_includes error.message, "It builds a new collection"
  end

  def test_a_refused_call_that_builds_no_collection_is_given_no_fix
    definition = Prism.parse("def m = list.sum_of_squares { |x| x }").value.statements.body.first
    call = definition.body.body.first
    refused = VBlank::RubyCompiler::Refused.not_built_yet("f.rb:1", "`sum_of_squares`")
    error = refused.pointed_at(call, "f.rb")

    assert_nil RefusalRewrite.fix_message(error, definition, Object.new, nil, nil)
  end

  def test_a_refusal_that_does_not_point_at_a_line_is_given_no_fix
    definition = Prism.parse("def m = list.select { |x| x }").value.statements.body.first
    error = VBlank::RubyCompiler::Refused.not_built_yet("f.rb:1", "`select`")

    assert_nil RefusalRewrite.fix_message(error, definition, Object.new, nil, nil)
  end

  private def refusal_of(&game)
    error = assert_raises(VBlank::RubyCompiler::Refused) { built_program(:compiled, &game) }
    error.message
  end
end

# A dot, and a level of two Arrays of them, as the room test's.
RewriteDot = Struct.new(:x, :y)

# Two Arrays in the fields of one part.
class RewriteRoomLevel
  def initialize
    @a = Array.new(70) { |i| RewriteDot.new(i, i) }
    @b = Array.new(70) { |i| RewriteDot.new(i, i) }
  end

  def total = @a.map(&:x).length + @b.map(&:x).length
end

# A constant whose items the game changes, and the method as the refusal would say it, were it
# printed.
RewriteLiveKind = Struct.new(:kind, :alive) do
  # Left unfrozen on purpose: the suite freezes each constant it can, and these items must change.
  def freeze = self
end
REWRITE_LIVE_KINDS = [RewriteLiveKind.new(:a, true), RewriteLiveKind.new(:b, true)].freeze

# A method that selects among a constant's items.
class RewriteLive
  def live = REWRITE_LIVE_KINDS.select(&:alive)
end

# A level that sets its width after it is made, and gives its cells to a block.
class RewriteLate
  def load(width)
    @width = width
  end

  def each_cell
    return enum_for(:each_cell) unless block_given?

    @width.times { |x| yield x }
  end
end

# The same level, written as the refusal says.
class RewriteLateFixed
  def load(width)
    @width = width
    @each_cell_list = each_cell.to_a
  end

  attr_reader :each_cell_list

  def each_cell
    return enum_for(:each_cell) unless block_given?

    @width.times { |x| yield x }
  end
end

# A method named by an operator, given a plain argument.
class RewriteIndexed
  def initialize(guards) = @guards = guards

  def [](wanted) = @guards.select { |guard| guard.from >= wanted }
end

# Helpers that apply the code a refusal prints to a copy of a class and play it beside the original.
module RewritePastedFixes
  # Plays +steps+ on a new original and a new fixed object, and asks that both answer the same after
  # each pass.
  def assert_same_each_pass(make_original, make_fixed, passes: 4, &observe)
    original = make_original.call
    fixed = make_fixed.call
    passes.times do |pass|
      assert_equal observe.call(original, pass), observe.call(fixed, pass), "pass #{pass}"
    end
  end

  # The code a refusal's message prints, applied to a copy of +original+ as an author would paste
  # it: the lines set a field in +hook+ (a method of the class, `initialize` unless the fields are
  # set elsewhere), or a constant, then the definitions follow. A "Delete `def name`" line removes
  # the old method first. One copy is made on top of the last for each message.
  def pasted(original, *messages, hook: :initialize)
    messages.reduce(original) do |copy, words|
      code = words.lines.drop_while { |line| !line.start_with?("To fix this") }.drop(1)
      code = code.take_while { |line| line.start_with?("  ") }
      definitions_at = code.index { |line| line.match?(/\A  (attr_reader|def) /) } || code.size
      setup = code.first(definitions_at).join
      layer = Class.new(copy)
      deleted = words[/Delete `def ([^`]+)`/, 1]
      layer.class_eval { undef_method(deleted) } if deleted
      layer.class_eval(code.drop(definitions_at).join)
      if setup.lstrip.start_with?("@")
        layer.class_eval("def #{hook}(*args, &block)\n super\n#{setup}\nend")
      else
        layer.class_eval(setup)
      end
      defined_here = layer.instance_methods(false) + layer.singleton_methods(false) +
                     layer.constants(false)
      refute_empty defined_here, "the printed code defined nothing:\n#{words}"
      layer
    end
  end
end

# Every fix the refusals print, played in Ruby beside the method it replaces while the game changes
# what else it holds, pass by pass.
class TestRefusalFixesAgreeInRuby < Minitest::Test
  include RubyAnswers
  include KeptCallsOff
  include RewritePastedFixes

  runs_on_the_main_ractor!

  def test_the_constants_fix_the_refusals_print_answers_as_the_methods_do
    messages = [
      refusal_of do
        screen :bitmap
        part = RewriteConstantOnly.new
        total = 0
        game_loop { total = part.shootable_kinds.length }
      end,
      refusal_of do
        screen :bitmap
        part = RewriteConstantOnly.new
        total = 0
        game_loop { total = part.all.length }
      end,
      refusal_of do
        screen :bitmap
        part = RewriteConstantOnly.new
        total = 0
        game_loop { total = part.shootable? ? 1 : 0 }
      end
    ]
    copy = pasted(RewriteConstantOnly, *messages)
    assert_same_each_pass(-> { RewriteConstantOnly.new }, -> { copy.new }) do |part, pass|
      [part.shootable_kinds, part.all, part.shootable?, pass * 10]
    end
  end

  def test_the_class_method_fix_the_refusal_prints_answers_as_the_method_does
    words = refusal_of do
      screen :bitmap
      total = 0
      game_loop { total = RewriteBar.labelled.length }
    end
    copy = pasted(RewriteBar, words)
    assert_same_each_pass(-> { RewriteBar }, -> { copy }) { |part, _pass| part.labelled }
  end

  def test_the_fields_fix_the_refusals_print_answer_as_the_methods_do_beside_a_changing_score
    messages = [
      refusal_of do
        screen :bitmap
        part = RewriteGuards.new([RewriteGuard.new(:dog, 1, true)])
        total = 0
        game_loop do
          part.bump
          total = part.kinds.length
        end
      end,
      refusal_of do
        screen :bitmap
        part = RewriteGuards.new([RewriteGuard.new(:dog, 1, true)])
        total = 0
        game_loop do
          part.bump
          total = part.from(2).length
        end
      end,
      refusal_of do
        screen :bitmap
        part = RewriteGuards.new([RewriteGuard.new(:dog, 1, true)])
        total = 0
        game_loop do
          part.bump
          total = part.any_shot? ? 1 : 0
        end
      end
    ]
    copy = pasted(RewriteGuards, *messages)
    guards = -> { [RewriteGuard.new(:dog, 3, true), RewriteGuard.new(:ss, 1, 0)] }
    make = ->(klass) { -> { klass.new(guards.call) } }
    assert_same_each_pass(make.call(RewriteGuards), make.call(copy)) do |part, _pass|
      part.bump
      from = part.respond_to?(:from_answer) ? part.from_answer : part.from(2)
      [part.kinds, from, part.any_shot?, part.score]
    end
  end

  def test_the_list_fix_the_refusal_prints_answers_as_the_method_does
    words = refusal_of do
      screen :bitmap
      part = RewriteCells.new
      total = 0
      game_loop { total = part.each_cell.count }
    end
    copy = pasted(RewriteCells, words)
    assert_same_each_pass(-> { RewriteCells.new }, -> { copy.new }) do |part, _pass|
      part.respond_to?(:each_cell_list) ? part.each_cell_list : part.each_cell.to_a
    end
  end

  def test_the_list_fix_the_refusal_prints_for_a_width_set_later_answers_as_the_method_does
    words = refusal_of do
      screen :bitmap
      level = RewriteLate.new
      level.load(3)
      total = 0
      game_loop { total = level.each_cell.count }
    end
    copy = pasted(RewriteLate, words, hook: :load)
    make = ->(klass) { -> { klass.new.tap { |level| level.load(3) } } }
    assert_same_each_pass(make.call(RewriteLate), make.call(copy)) do |level, _pass|
      level.respond_to?(:each_cell_list) ? level.each_cell_list : level.each_cell.to_a
    end
  end

  def test_a_constant_fix_would_be_wrong_where_the_game_changes_the_items
    fixed = REWRITE_LIVE_KINDS.select(&:alive).freeze
    REWRITE_LIVE_KINDS[0].alive = false
    begin
      refute_equal fixed.length, RewriteLive.new.live.length
    ensure
      REWRITE_LIVE_KINDS[0].alive = true
    end
  end

  def test_a_constant_whose_items_the_game_changes_has_no_fixed_answer
    words = refusal_of do
      screen :bitmap
      kinds = REWRITE_LIVE_KINDS
      part = RewriteLive.new
      total = 0
      game_loop do
        kinds[0].alive = false
        total = part.live.length
      end
    end

    assert_includes words, "No fixed answer exists"
    assert_includes words, "REWRITE_LIVE_KINDS[0].alive"
    assert_includes words, "keep the list, and change it where the game changes what it reads"
    refute_includes words, "LIVE ="
  end

  def test_a_constant_written_to_in_the_game_has_no_code_printed_while_another_line_is_refused
    error = assert_raises(VBlank::RubyCompiler::Refused) do
      built_program(:compiled) do
        screen :bitmap
        part = RewriteLive.new
        total = 0
        game_loop do
          REWRITE_LIVE_KINDS[0].alive = false
          total = part.live.length
        end
      end
    end

    refute_includes error.message, "LIVE = "
    assert_includes error.message, "fix the other refusal first and build again"
  end

  def test_a_place_is_written_as_ruby_writes_it
    words = refusal_of do
      screen :bitmap
      part = RewriteGuards.new([RewriteGuard.new(:dog, 1, true), RewriteGuard.new(:ss, 1, true)])
      total = 0
      game_loop do
        part.kill_first
        total = part.living.length
      end
    end

    refute_match(/\.\d/, words.lines.grep(/No fixed answer/).join)
  end

  def test_the_list_fix_says_to_make_it_where_the_fields_it_reads_are_set
    words = refusal_of do
      screen :bitmap
      level = RewriteLate.new
      level.load(3)
      total = 0
      game_loop { total = level.each_cell.count }
    end

    assert_includes words, "in `initialize` or where the fields it reads are set"
    assert_includes words, "@each_cell_list = each_cell.to_a"
  end

  def test_a_method_named_by_an_operator_is_given_no_code
    words = refusal_of do
      screen :bitmap
      part = RewriteIndexed.new([RewriteGuard.new(:dog, 1, true)])
      total = 0
      game_loop { total = part[0].length }
    end

    assert_includes words, "so no code is printed"
    refute_includes words, "@[]"
    refute_includes words, "[] ="
  end

  private def refusal_of(&game)
    error = assert_raises(VBlank::RubyCompiler::Refused) { built_program(:compiled, &game) }
    error.message
  end
end

# Constants read through the nesting a method is written in.
module RewriteNest
  RULES = [RewriteKind.new(:dog, true), RewriteKind.new(:wall, false)].freeze

  # A class nested in the module, so RULES is found by lexical scope.
  class Nested
    def kinds = RULES.select(&:shootable).map(&:name)

    def rules = RULES

    def path_rules = RewriteNest::RULES
  end
end

# A class written with a compact path, which does not put RewriteNest in its nesting.
class RewriteNest::Compact
  OWN = [RewriteKind.new(:ss, true)].freeze

  def own = OWN.select(&:shootable).map(&:name)

  def outer_rules = (RULES rescue :unresolved) # rubocop:disable Style/RescueModifier

  def nesting = Module.nesting
end

# A part whose helper takes fields of the part as arguments.
class RewriteLayout
  def initialize(art, across)
    @art = art
    @across = across
  end

  def layout(art, across: 0)
    RewriteBar::FIELDS.each_cons(2).map do |before, after|
      [before.name, after.name, art.rule_width + across]
    end
  end

  def drawn = layout(@art, across: @across)

  def moving = layout(@art, across: @across + 1)
end

# What a refusal reads for a method written inside a module, where a printed fix is needed more
# than once, and what it does with arguments that are fields.
class TestRefusalReadsConstantsAsRubyDoes < Minitest::Test
  include RubyAnswers
  include KeptCallsOff
  include RewritePastedFixes

  RefusalRewrite = VBlank::RubyCompiler::RefusalRewrite
  runs_on_the_main_ractor!

  def definition_named(name)
    tree = Prism.parse_file(__FILE__).value
    found = nil
    RefusalRewrite.each_node(tree) do |node|
      found ||= node if node.is_a?(Prism::DefNode) && node.name == name
    end
    found
  end

  def scopes_of(name) = RefusalRewrite.lexical_scopes(definition_named(name), __FILE__)

  def test_a_class_nested_in_a_module_finds_the_modules_constants_as_ruby_does
    scopes = scopes_of(:rules)

    assert_equal [RewriteNest::Nested, RewriteNest], scopes
    assert_same RewriteNest::RULES,
                RefusalRewrite.resolve_constant("RULES", scopes, RewriteNest::Nested)
    assert_same RewriteNest::RULES, RewriteNest::Nested.new.rules
  end

  def test_a_class_with_a_compact_path_does_not_find_the_outer_modules_constants_as_ruby_does
    scopes = scopes_of(:outer_rules)

    assert_equal [RewriteNest::Compact], scopes
    assert_equal :unresolved, RewriteNest::Compact.new.outer_rules
    assert_nil RefusalRewrite.resolve_constant("RULES", scopes, RewriteNest::Compact)
    assert_same RewriteNest::Compact::OWN,
                RefusalRewrite.resolve_constant("OWN", scopes, RewriteNest::Compact)
  end

  def test_a_constant_path_is_resolved_part_by_part
    scopes = scopes_of(:path_rules)

    assert_same RewriteNest::RULES,
                RefusalRewrite.resolve_constant("RewriteNest::RULES", scopes, RewriteNest::Nested)
    assert_nil RefusalRewrite.resolve_constant("RewriteNest::MISSING", scopes, RewriteNest::Nested)
  end

  def test_a_refusal_in_a_class_nested_in_a_module_prints_its_fix_and_does_not_crash
    words = refusal_of do
      screen :bitmap
      part = RewriteNest::Nested.new
      total = 0
      game_loop { total = part.kinds.length }
    end

    assert_includes words, "KINDS = RULES.select(&:shootable).map(&:name).freeze"
  end

  def test_a_fault_in_the_printer_gives_way_to_the_refusal_outside_the_tests
    definition = definition_named(:kinds)
    refused = VBlank::RubyCompiler::Refused.not_built_yet("f.rb:1", "`select`")
    error = refused.pointed_at(definition.body.body.first.receiver, __FILE__)
    saved = ENV.delete(RefusalRewrite::RAISE_FAULTS)
    begin
      assert_nil RefusalRewrite.safe_fix_words(error, definition, RewriteNest::Nested.new, nil, nil)
    ensure
      ENV[RefusalRewrite::RAISE_FAULTS] = saved
    end
  end

  def test_a_fault_in_the_printer_is_raised_in_the_tests
    definition = definition_named(:kinds)
    refused = VBlank::RubyCompiler::Refused.not_built_yet("f.rb:1", "`select`")
    error = refused.pointed_at(definition.body.body.first.receiver, __FILE__)

    assert_raises(NoMethodError) do
      RefusalRewrite.safe_fix_words(error, definition, RewriteNest::Nested.new, nil, nil)
    end
  end

  def test_arguments_that_are_fields_setup_sets_are_given_a_field_with_the_call
    words = refusal_of do
      screen :bitmap
      part = RewriteLayout.new(RewriteArt.new(2), 5)
      total = 0
      game_loop { total = part.drawn.length }
    end

    assert_includes words, "@drawn = layout(@art, across: @across)"
    assert_includes words, "attr_reader :drawn"
  end

  def test_the_field_the_refusal_prints_for_arguments_that_are_fields_answers_as_the_call_does
    words = refusal_of do
      screen :bitmap
      part = RewriteLayout.new(RewriteArt.new(2), 5)
      total = 0
      game_loop { total = part.drawn.length }
    end
    copy = pasted(RewriteLayout, words)
    make = ->(klass) { -> { klass.new(RewriteArt.new(2), 5) } }
    assert_same_each_pass(make.call(RewriteLayout), make.call(copy)) { |part, _pass| part.drawn }
  end

  def test_an_argument_the_method_builds_from_a_field_is_part_of_the_field_it_prints
    words = refusal_of do
      screen :bitmap
      part = RewriteLayout.new(RewriteArt.new(2), 5)
      total = 0
      game_loop { total = part.moving.length }
    end

    assert_includes words, "@moving = layout(@art, across: @across + 1)"
  end

  def test_an_argument_the_game_works_out_is_given_no_code
    words = refusal_of do
      screen :bitmap
      part = RewriteLayout.new(RewriteArt.new(2), 5)
      total = 1
      game_loop do
        total += 1
        total = part.layout(RewriteArt.new(2), across: total).length
      end
    end

    refute_includes words, "attr_reader"
    assert_includes words, "depends on what it is given"
  end

  def test_two_helper_refusals_that_write_nothing_both_print_their_fix
    messages = two_helper_refusals

    assert_equal 2, messages.size
    assert_includes messages.first, "@kinds = KINDS.select"
    assert_includes messages.last, "@from_answer = from(2)"
  end

  def test_the_two_fixes_printed_together_answer_as_the_methods_do
    copy = pasted(RewriteGuards, *two_helper_refusals)
    guards = -> { [RewriteGuard.new(:dog, 3, true), RewriteGuard.new(:ss, 1, 0)] }
    make = ->(klass) { -> { klass.new(guards.call) } }
    assert_same_each_pass(make.call(RewriteGuards), make.call(copy)) do |part, pass|
      [part.kinds, part.respond_to?(:from_answer) ? part.from_answer : part.from(2), pass]
    end
  end

  def test_another_refusal_that_is_not_a_helper_holds_the_fix_back
    error = assert_raises(VBlank::RubyCompiler::Refused) do
      built_program(:compiled) do
        screen :bitmap
        part = RewriteGuards.new([RewriteGuard.new(:dog, 1, true)])
        total = 0
        game_loop do
          REWRITE_LIVE_KINDS[0].alive = false
          total = part.kinds.length
        end
      end
    end

    refute_includes error.message, "@kinds ="
    assert_includes error.message, "fix the other refusal first and build again"
  end

  # The words of the two refusals a build with two helper calls gives, in the order of their lines.
  def two_helper_refusals
    error = assert_raises(VBlank::RubyCompiler::Refused) do
      built_program(:compiled) do
        screen :bitmap
        part = RewriteGuards.new([RewriteGuard.new(:dog, 1, true)])
        total = 0
        game_loop do
          total = part.kinds.length
          total += part.from(2).length
        end
      end
    end
    error.message.split("\n\n").grep(/^\S+\.rb:\d+: `/)
  end

  private def refusal_of(&game)
    error = assert_raises(VBlank::RubyCompiler::Refused) { built_program(:compiled, &game) }
    error.message
  end
end

# A part whose helper gives the part itself back, and so a chained call can change it.
class RewriteTapped
  def initialize
    @guards = [RewriteGuard.new(:a, 1, true), RewriteGuard.new(:b, 2, true)]
    @floor = 1
  end

  def me = tap { @guards.select { |guard| guard.from <= @floor } }

  def bump
    @floor += 1
    0
  end

  def floor = @floor
end

# A part whose helper reads a field that another of its methods changes.
class RewriteFloor
  def initialize
    @guards = [RewriteGuard.new(:a, 1, true), RewriteGuard.new(:b, 2, true)]
    @floor = 1
  end

  def kinds = @guards.select { |guard| guard.from <= @floor }.map(&:kind)

  def bump
    @floor += 1
    0
  end

  def frame_same = kinds.length + bump
end

# The same part, with the fix its refusal prints pasted in.
class RewriteFloorPasted < RewriteFloor
  def initialize
    super
    @kinds = @guards.select { |guard| guard.from <= @floor }.map(&:kind)
  end

  attr_reader :kinds
end

# What a refusal does where the walk stopped at the refused call and did not reach what follows it.
class TestRefusalWhereTheWalkWasCutShort < Minitest::Test
  include RubyAnswers
  include KeptCallsOff

  runs_on_the_main_ractor!

  def test_the_pasted_fix_is_wrong_where_a_write_follows_in_the_same_statement
    original = RewriteFloor.new
    pasted = RewriteFloorPasted.new
    answers = Array.new(3) { [original.kinds.length + original.bump, pasted.kinds.length + pasted.bump] }

    assert_equal [[1, 1], [2, 1], [2, 1]], answers
  end

  def test_a_write_after_the_call_in_the_same_statement_leaves_no_code
    words = refusal_of do
      screen :bitmap
      part = RewriteFloor.new
      total = 0
      game_loop { total = part.kinds.length + part.bump }
    end

    assert_cut_short words
  end

  def test_a_write_in_the_body_of_a_condition_that_calls_it_leaves_no_code
    words = refusal_of do
      screen :bitmap
      part = RewriteFloor.new
      total = 0
      game_loop do
        part.bump if part.kinds.length > 0
        total = 1
      end
    end

    assert_cut_short words
  end

  def test_a_write_in_an_if_after_a_condition_that_calls_it_leaves_no_code
    words = refusal_of do
      screen :bitmap
      part = RewriteFloor.new
      total = 0
      game_loop do
        if part.kinds.length > 0
          part.bump
        end
        total = 1
      end
    end

    assert_cut_short words
  end

  def test_a_write_later_in_a_block_that_repeats_leaves_no_code
    words = refusal_of do
      screen :bitmap
      part = RewriteFloor.new
      total = 0
      game_loop do
        2.times do
          total = part.kinds.length
          part.bump
        end
      end
    end

    assert_cut_short words
  end

  def test_a_write_later_in_a_while_leaves_no_code
    words = refusal_of do
      screen :bitmap
      part = RewriteFloor.new
      total = 0
      game_loop do
        round = 0
        while round < 2
          total = part.kinds.length
          part.bump
          round += 1
        end
      end
    end

    assert_cut_short words
  end

  def test_a_write_after_the_call_in_a_method_the_game_calls_leaves_no_code
    words = refusal_of do
      screen :bitmap
      part = RewriteFloor.new
      total = 0
      game_loop { total = part.frame_same }
    end

    assert_cut_short words
  end

  def test_a_chained_call_on_a_game_object_the_helper_gives_back_leaves_no_code
    words = refusal_of do
      screen :bitmap
      part = RewriteTapped.new
      total = 0
      game_loop { total = part.me.bump }
    end

    assert_includes words, "on a line of its own"
    refute_includes words, "@me ="
  end

  def test_a_chained_read_with_no_block_still_prints_code
    words = refusal_of do
      screen :bitmap
      part = RewriteGuards.new([RewriteGuard.new(:dog, 1, true)])
      total = 0
      game_loop { total = part.kinds.first }
    end

    refute_includes words, "on a line of its own"
  end

  def test_a_write_before_the_call_in_the_same_statement_is_traced
    words = refusal_of do
      screen :bitmap
      part = RewriteFloor.new
      total = 0
      game_loop { total = part.bump + part.kinds.length }
    end

    assert_includes words, "No fixed answer exists"
  end

  def test_only_what_the_result_is_asked_after_the_call_still_prints_code
    words = refusal_of do
      screen :bitmap
      part = RewriteGuards.new([RewriteGuard.new(:dog, 1, true)])
      total = 0
      game_loop { total = part.kinds.length + 1 }
    end

    assert_includes words, "@kinds = KINDS.select"
  end

  private def assert_cut_short(words)
    refute_includes words, "@kinds ="
    assert_includes words, "on a line of its own"
  end

  private def refusal_of(&game)
    error = assert_raises(VBlank::RubyCompiler::Refused) { built_program(:compiled, &game) }
    error.message
  end
end

# A chain of three methods that ends in a String that grows, as an archive of recordings does.
class RewriteChunks
  def initialize(chunks)
    @chunks = chunks
    @index = [[0, 4], [2, 2]]
  end

  def gather(from, length)
    bytes = +""
    at = from
    while bytes.bytesize < length && at < @chunks.length
      bytes << @chunks[at]
      at += 1
    end
    bytes[0, length]
  end

  def sound(index)
    start, length = @index.fetch(index)
    gather(start, length)
  end
end

# The part that asks for a recording, and a part that asks it for how long one lasts.
class RewriteTakes
  def initialize(chunks) = @chunks = chunks

  def recording(index) = @chunks.sound(index)

  def frames(index) = recording(index).length
end

# The part the game asks for the wait.
class RewriteCues
  def initialize(takes) = @takes = takes

  def done_frames = @takes.frames(1)
end

# The part whose method the game calls each pass.
class RewriteLift
  def initialize(cues) = @cues = cues

  def wait_frames = @cues ? @cues.done_frames : 0
end

# A part that lays out fields from its art and width, by class methods.
class RewritePlate
  def self.layout(art, across: 10)
    RewriteBar::FIELDS.each_cons(2).map do |before, after|
      [before.name, after.name, art.rule_width + across]
    end
  end

  def self.centred(field, wide, art, across: 10) = layout(art, across: across).length + wide

  def initialize(art, across)
    @art = art
    @across = across
  end

  def column(field, wide) = RewritePlate.centred(field, wide, @art, across: @across)

  def spans = self.class.layout(@art, across: @across)
end

# A level that makes its cells as an Enumerator, and a part that lists some of them once.
class RewriteGrid
  def initialize(width) = @width = width

  def each_cell
    return enum_for(:each_cell) unless block_given?

    @width.times { |x| yield x }
  end
end

# A part that keeps the cells it picks, the first time it is asked.
class RewriteStairs
  def initialize(grid) = @grid = grid

  def secret_cars = @secret_cars ||= @grid.each_cell.select(&:even?)
end

# A part that keeps its list the first time it is asked, and forgets it when told.
class RewriteForgetful
  def initialize = @items = [RewriteGuard.new(:a, 1, true), RewriteGuard.new(:b, 1, true)]

  def kinds = @kinds ||= @items.select(&:alive)

  def forget = @kinds = nil
end

# A part that keeps its list the first time it is asked, with a writer the game clears it by.
class RewriteClearable
  attr_writer :shown

  def initialize = @items = [RewriteGuard.new(:a, 1, true), RewriteGuard.new(:b, 1, true)]

  def shown = @shown ||= @items.select(&:alive)
end

# A part that keeps its list under the same field name as RewriteForgetful, and clears nothing.
class RewriteKeeper
  def initialize = @items = [RewriteGuard.new(:a, 1, true), RewriteGuard.new(:b, 1, true)]

  def kinds = @kinds ||= @items.select(&:alive)
end

# A part whose helper builds its list from a constant, with a chained call after the building one.
class RewriteGuardNames
  KINDS = [RewriteKind.new(:dog, true), RewriteKind.new(:ss, true)].freeze

  def initialize(guards) = @guards = guards

  def kinds = KINDS.select { |kind| @guards.any? { |guard| guard.kind == kind.name } }.map(&:name)
end

# The refusal is given at the outermost call that gives one answer, and a chained call after the
# refused one inside that call is part of the answer.
class TestRefusalFixAtTheOutermostCall < Minitest::Test
  include RubyAnswers
  include KeptCallsOff
  include RewritePastedFixes

  runs_on_the_main_ractor!

  def lift_words
    refusal_of do
      screen :bitmap
      lift = RewriteLift.new(RewriteCues.new(RewriteTakes.new(RewriteChunks.new(%w[ab cd ef gh]))))
      total = 0
      game_loop { total = lift.wait_frames }
    end
  end

  def test_a_chain_that_ends_in_a_growing_string_is_fixed_at_the_call_the_game_makes
    words = lift_words

    assert_match(/\.rb:\d+: `wait_frames` in `RewriteLift#wait_frames` reaches a line/, words)
    assert_includes words, "A String that grows as the game plays"
    assert_includes words, "@wait_frames = @cues ? @cues.done_frames : 0"
    assert_includes words, "Delete `def wait_frames`."
  end

  def test_the_field_printed_at_the_outermost_call_answers_as_the_chain_does
    copy = pasted(RewriteLift, lift_words)
    make = lambda do |klass|
      -> { klass.new(RewriteCues.new(RewriteTakes.new(RewriteChunks.new(%w[ab cd ef gh])))) }
    end
    assert_same_each_pass(make.call(RewriteLift), make.call(copy)) do |lift, pass|
      [lift.wait_frames, pass]
    end
  end

  def test_arguments_that_are_fields_through_self_class_are_given_a_field_with_the_call
    words = refusal_of do
      screen :bitmap
      plate = RewritePlate.new(RewriteArt.new(2), 5)
      total = 0
      game_loop { total = plate.spans.length }
    end

    assert_includes words, "@spans = self.class.layout(@art, across: @across)"
    assert_includes words, "attr_reader :spans"
  end

  def test_the_field_printed_for_a_class_method_given_fields_answers_as_the_call_does
    words = refusal_of do
      screen :bitmap
      plate = RewritePlate.new(RewriteArt.new(2), 5)
      total = 0
      game_loop { total = plate.spans.length }
    end
    copy = pasted(RewritePlate, words)
    make = ->(klass) { -> { klass.new(RewriteArt.new(2), 5) } }
    assert_same_each_pass(make.call(RewritePlate), make.call(copy)) do |plate, _pass|
      plate.spans
    end
  end

  def test_a_method_the_game_gives_its_own_values_to_prints_no_code_for_the_class_method_it_calls
    words = refusal_of do
      screen :bitmap
      plate = RewritePlate.new(RewriteArt.new(2), 5)
      total = 0
      game_loop do
        total += 1
        total = plate.column(RewriteBar::FIELDS[0], total)
      end
    end

    refute_includes words, "@layout_answer"
    assert_includes words, "depends on what it is given"
  end

  def test_a_method_that_keeps_its_first_answer_is_given_a_field_set_in_setup
    words = refusal_of do
      screen :bitmap
      stairs = RewriteStairs.new(RewriteGrid.new(6))
      total = 0
      game_loop { total = stairs.secret_cars.length }
    end

    assert_includes words, "@secret_cars = @grid.each_cell.select(&:even?)"
    assert_includes words, "Delete `def secret_cars`."
  end

  def test_the_field_printed_for_a_method_that_keeps_its_first_answer_answers_as_the_method_does
    words = refusal_of do
      screen :bitmap
      stairs = RewriteStairs.new(RewriteGrid.new(6))
      total = 0
      game_loop { total = stairs.secret_cars.length }
    end
    copy = pasted(RewriteStairs, words)
    make = ->(klass) { -> { klass.new(RewriteGrid.new(6)) } }
    assert_same_each_pass(make.call(RewriteStairs), make.call(copy)) do |stairs, pass|
      [stairs.secret_cars, pass]
    end
  end

  def test_a_method_that_keeps_its_answer_in_a_field_the_game_clears_prints_no_fixed_answer
    words = refusal_of do
      screen :bitmap
      part = RewriteForgetful.new
      total = 0
      game_loop do
        part.forget
        total = part.kinds.length
      end
    end

    assert_includes words, "No fixed answer exists"
    assert_includes words, "@kinds"
    refute_includes words, "attr_reader"
  end

  def test_a_method_that_keeps_its_answer_in_a_field_with_a_writer_prints_no_fixed_answer
    words = refusal_of do
      screen :bitmap
      part = RewriteClearable.new
      total = 0
      game_loop do
        part.shown = nil
        total = part.shown.length
      end
    end

    assert_includes words, "No fixed answer exists"
    refute_includes words, "attr_reader"
  end

  def test_a_memo_is_not_cleared_by_another_class_that_writes_a_field_of_the_same_name
    words = refusal_of do
      screen :bitmap
      part = RewriteKeeper.new
      total = 0
      game_loop { total = part.kinds.length }
    end

    assert_includes words, "@kinds = @items.select(&:alive)"
  end

  def test_a_chained_call_inside_the_helper_after_the_refused_call_does_not_cut_the_fix_short
    words = refusal_of do
      screen :bitmap
      names = RewriteGuardNames.new([RewriteGuard.new(:dog, 1, true)])
      total = 0
      game_loop { total = names&.kinds.length }
    end

    refute_includes words, "build stopped"
    assert_includes words, "@kinds = KINDS.select"
  end

  def test_the_words_never_ask_for_what_is_already_so
    words = refusal_of do
      screen :bitmap
      part = RewriteFloor.new
      total = 0
      game_loop { total = part.kinds.length + part.bump }
    end

    assert_includes words, "put `part.kinds` on a line of its own before `total = part.kinds.length"
    refute_match(/line of its own[^`]*`[^`]*`[^`]*the call/, words)
  end

  private def refusal_of(&game)
    error = assert_raises(VBlank::RubyCompiler::Refused) { built_program(:compiled, &game) }
    error.message
  end
end

# Two kinds of part, one of them held by a constant that setup reads through no field of its own.
class RewriteChosenKept
  def initialize(number) = @number = number
  attr_reader :number
end

class RewriteChosenHeld
  LIST = [RewriteChosenKept.new(3)].freeze
end

# The words of a refusal never advise the old source rewrite, and name the fix for an object no
# field or local of setup holds, such as a Hash a method makes on first use.
class TestRefusalWordsForAFieldMadeOnFirstUse < Minitest::Test
  include RubyAnswers

  runs_on_the_main_ractor!

  def test_the_words_name_setting_the_field_in_initialize
    error = assert_raises(VBlank::RubyCompiler::Refused) do
      built_program(:compiled) do
        screen :bitmap
        m = 0
        @c = RewriteChosenKept.new(1)
        game_loop do
          m += 1
          @c = m > 2 ? RewriteChosenHeld::LIST.first : RewriteChosenKept.new(1)
          m += @c.number
        end
      end
    end

    assert_includes error.message, "set the field in `initialize`"
    refute_includes error.message, "rewritten"
    refute_includes error.message, "an object in an instance variable"
  end
end
