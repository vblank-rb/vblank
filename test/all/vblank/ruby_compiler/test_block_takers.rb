# frozen_string_literal: true

require "test_helper"
require "ruby_answers"
require "prism"
require "folder_original"

require "block_takers_unpacking"

# A block setup hands a verb or a handle's method, in a game on the compiler (RubyCompiler::BlockTakers): run as setup,
# compiled, or refused, and never game code that runs once while building.
class TestBlockTakers < Minitest::Test
  include RubyAnswers
  include FolderOriginal

  TAKERS = VBlank::RubyCompiler::BlockTakers

  # --- every one is on a list ---

  def test_each_verb_that_takes_a_block_is_on_a_list
    known = TAKERS::SETUP + TAKERS::GAME_CODE + TAKERS::NOT_BUILT + TAKERS::TAKING_NONE + TAKERS::LIBRARYS_OWN
    taking = TAKERS::VERB_MODULES.flat_map { |each| block_methods(each, each.public_instance_methods(false)) }.uniq

    assert_empty taking - known, "say in BlockTakers what its block is"
    assert_empty known - taking, "BlockTakers lists what takes no block"
  end

  def test_each_handle_method_that_takes_a_block_is_on_a_list
    taking = VBlank::RubyCompiler::Calls::HANDLE_MODULES.flat_map do |each|
      block_methods(each, each.public_instance_methods(false)).map { |name| [each.name.split("::").last, name] }
    end
    known = [TAKERS::HANDLES_GAME_CODE, TAKERS::HANDLES_NOT_BUILT, TAKERS::HANDLES_TAKING_NONE].flat_map { |list| list.flat_map { |owner, names| names.map { |name| [owner, name] } } }

    assert_empty taking - known, "say in BlockTakers what its block is, and refuse the game's block in the method"
    assert_empty known - taking, "BlockTakers lists what takes no block"
  end

  def test_each_effect_that_takes_a_block_is_on_a_list
    packs = VBlank::Effects.constants.map { |name| VBlank::Effects.const_get(name) }.grep(Module)
    taking = packs.flat_map { |each| block_methods(each, each.public_instance_methods(false)) }.uniq

    assert_equal (TAKERS::EFFECTS_NOT_BUILT + TAKERS::EFFECTS_GAME_CODE).sort, taking.sort
  end

  # --- what is not built is refused ---

  # Each block changes a number the old front end would change as the game plays.
  REFUSED = {
    "bounce!" => proc { x = var(:x, 1); v = var(:v, 1); n = 0; x.bounce!(v, 0..9) { n += 1 }; game_loop { n = 0 } },
  }.freeze

  # A `list` reads the block of `sort!` and `sort_by!` once, while building, so a game's is refused naming the Array that works.
  REFUSED_LIST_SORTS = {
    "sort!" => proc { l = list(:l, capacity: 2); l.sort! { |a, b| b <=> a }; game_loop { l.length } },
    "sort_by!" => proc { l = list(:l, capacity: 2); l.sort_by! { |item| -item }; game_loop { l.length } }
  }.freeze

  # Those whose verb is asked of a handle a small game cannot make are refused by the method itself.
  REFUSED.each do |name, game|
    define_method(:"test_a_block_given_to_#{name.delete('!')}#{'_bang' if name.end_with?('!')}_is_refused") do
      refused(name, /A block given to `#{name}` cannot run on the console yet/, on: :compiled, &game)
    end
  end

  REFUSED_LIST_SORTS.each do |name, game|
    define_method(:"test_a_block_given_to_a_list_#{name.delete('!')}_is_refused_naming_the_array_that_works") do
      refused(name, /A block given to `#{name}` cannot run on the console\..*To fix this, sort an Array/m, on: :compiled, &game)
    end
  end

  # The old front end raises the verb's own error for a block given to one that takes none, and so does the compiler,
  # in setup and in game code.
  def test_a_block_given_to_a_verb_that_takes_none_gets_the_verbs_own_error
    {
      "pressed in setup" => proc { n = 0; pressed(:a) { n += 1 }; game_loop { n = 0 } },
      "held in game code" => proc { n = 0; game_loop { held(:left) { n += 1 } } },
      "pulled in game code" => proc { n = 0; game_loop { pulled(:r2) { n += 1 } } }
    }.each do |name, game|
      BOTH.each do |front_end|
        error = assert_raises(ArgumentError, "#{name} built #{front_end}") { built_program(front_end, &game) }
        assert_match(/takes no block/, error.message, "#{name} built #{front_end}")
      end
    end
  end

  def test_the_block_of_a_branch_is_refused
    builder = VBlank::Builder.new
    builder.extend(VBlank::RubyCompiler::PerFrameVerbs)
    block = proc { 1 }
    asked = {
      else: -> { VBlank::DSL::Branch.allocate.tap { |branch| set_builder(branch, builder) }.else(&block) }
    }
    asked.each do |name, call|
      error = assert_raises(VBlank::RubyCompiler::Refused, name.to_s, &call)
      assert_match(/A block given to `#{name}`/, error.message)
    end
  end

  def test_an_unpacking_routine_todays_front_end_read_is_built
    original = folder_original
    player = played_game(2, :compiled) do
      pack = BlockTakersUnpacking.declare(self, original)
      out = table :out, pack[:out]
      m = 0
      game_loop { m = out[0] }
    end

    assert_equal 3, player[:m]
  end

  # --- what is setup is run as Ruby ---

  def test_setup_blocks_run_while_building
    player = played_game(2, :compiled) do
      screen :bitmap
      widths = []
      image(:dot, "#" => :red) { widths << 2 && "##" }
      layers :top
      part(:play) { widths << 3 }
      layer(:top) { widths << 4 }
      inside(0, 0, 8, 8) { widths << 5 }
      total = widths.sum
      m = 0
      game_loop { m += total }
    end

    assert_equal 28, player[:m]
  end

  private

  def set_builder(handle, builder) = handle.instance_variable_set(:@builder, builder) # rubocop:disable VBlank/ReachAround -- a handle made with no game around it

  # The names of +owner+'s methods that take a block, by name or with `yield`.
  def block_methods(owner, names)
    names.select do |name|
      method = VBlank::RubyCompiler::Calls.behind_setup_walker(owner.instance_method(name))
      TAKERS.takes_block?(method) || yields?(definition_of(method))
    end
  end

  def definition_of(method)
    file, line = method.source_location
    return nil unless file && File.file?(file)

    (@definitions ||= {})[file] ||= definitions_in(Prism.parse_file(file).value, {})
    @definitions[file][line]
  end

  def definitions_in(node, found)
    found[node.location.start_line] ||= node if node.is_a?(Prism::DefNode)
    node.compact_child_nodes.each { |child| definitions_in(child, found) }
    found
  end

  def yields?(node)
    return false if node.nil?
    return true if node.is_a?(Prism::YieldNode) || (node.is_a?(Prism::CallNode) && node.name == :block_given?)

    node.compact_child_nodes.any? { |child| yields?(child) }
  end
end
