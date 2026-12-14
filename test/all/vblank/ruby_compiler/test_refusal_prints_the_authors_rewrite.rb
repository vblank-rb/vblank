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
      VBlank.game("ROOMPART", consoles: [game_console], plain_ruby: :compiled) do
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

# Every fix the refusals print, played in Ruby beside the method it replaces while the game changes
# what else it holds, pass by pass.
class TestRefusalFixesAgreeInRuby < Minitest::Test
  include RubyAnswers

  runs_on_the_main_ractor!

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
