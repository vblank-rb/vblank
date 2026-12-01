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
    known = TAKERS::SETUP + TAKERS::GAME_CODE + TAKERS::NOT_BUILT + TAKERS::LIBRARYS_OWN
    taking = TAKERS::VERB_MODULES.flat_map { |each| block_methods(each, each.public_instance_methods(false)) }.uniq

    assert_empty taking - known, "say in BlockTakers what its block is"
    assert_empty known - taking, "BlockTakers lists what takes no block"
  end

  def test_each_handle_method_that_takes_a_block_is_on_a_list
    taking = VBlank::RubyCompiler::Calls::HANDLE_MODULES.flat_map do |each|
      block_methods(each, each.public_instance_methods(false)).map { |name| [each.name.split("::").last, name] }
    end
    known = [TAKERS::HANDLES_NOT_BUILT, TAKERS::HANDLES_TAKING_NONE].flat_map { |list| list.flat_map { |owner, names| names.map { |name| [owner, name] } } }

    assert_empty taking - known, "say in BlockTakers what its block is, and refuse the game's block in the method"
    assert_empty known - taking, "BlockTakers lists what takes no block"
  end

  def test_each_effect_that_takes_a_block_is_on_a_list
    packs = VBlank::Effects.constants.map { |name| VBlank::Effects.const_get(name) }.grep(Module)
    taking = packs.flat_map { |each| block_methods(each, each.public_instance_methods(false)) }.uniq

    assert_equal TAKERS::EFFECTS_NOT_BUILT.sort, taking.sort
  end

  # --- what is not built is refused ---

  # Each block changes a number the old front end would change as the game plays.
  REFUSED = {
    "on_tick" => proc { n = 0; t = timer(:t, per_second: 1); t.on_tick { n += 1 }; game_loop { n = 0 } },
    "scroll_each_row" => proc { screen :tiled; image(:sky, "#" => :red) { (["########"] * 8).join("\n") }; tiles(:t, "~" => :sky); b = background(:b, tiles: :t, map: "~"); b.scroll_each_row { |row| row }; game_loop { n = 0 } },
    "bounce!" => proc { x = var(:x, 1); v = var(:v, 1); n = 0; x.bounce!(v, 0..9) { n += 1 }; game_loop { n = 0 } },
    "each" => proc { l = list(:l, capacity: 2); n = 0; l.each { |item| n += item }; game_loop { n = 0 } },
    "each_with_index" => proc { l = list(:l, capacity: 2); n = 0; l.each_with_index { |item, at| n += item + at }; game_loop { n = 0 } },
    "sort!" => proc { l = list(:l, capacity: 2); l.sort! { |a, b| b <=> a }; game_loop { l.length } },
    "sort_by!" => proc { l = list(:l, capacity: 2); l.sort_by! { |item| -item }; game_loop { l.length } },
    "pressed" => proc { n = 0; pressed(:a) { n += 1 }; game_loop { n = 0 } },
    "draw_in_order" => proc { draw_in_order(1, 2) { |thing| thing }; game_loop { clear_screen :red } },
    "drawing_for_local_player" => proc { n = 0; drawing_for_local_player { |me| n += me }; game_loop { n = 0 } },
    "redraw_on_change" => proc { n = 0; redraw_on_change(:hud) { n += 1 }; game_loop { n = 0 } }
  }.freeze

  # Those whose verb is asked of a handle a small game cannot make are refused by the method itself.
  REFUSED.each do |name, game|
    define_method(:"test_a_block_given_to_#{name.delete('!')}#{'_bang' if name.end_with?('!')}_is_refused") do
      refused(name, /A block given to `#{name}` cannot run on the console yet/, on: :compiled, &game)
    end
  end

  def test_the_block_of_a_pool_a_light_and_a_branch_is_refused
    builder = VBlank::Builder.new
    builder.extend(VBlank::RubyCompiler::PerFrameVerbs)
    block = proc { 1 }
    asked = {
      each: -> { VBlank::DSL::Pool.allocate.tap { |pool| set_builder(pool, builder) }.each(&block) },
      func: -> { VBlank::DSL::Pool.allocate.tap { |pool| set_builder(pool, builder) }.func(:a, &block) },
      shape: -> { VBlank::DSL::Spotlight.allocate.tap { |light| set_builder(light, builder) }.shape(&block) },
      else: -> { VBlank::DSL::Branch.allocate.tap { |branch| set_builder(branch, builder) }.else(&block) }
    }
    asked.each do |name, call|
      error = assert_raises(VBlank::RubyCompiler::Refused, name.to_s, &call)
      assert_match(/A block given to `#{name}`/, error.message)
    end
  end

  # An unpacking's `if` on a byte of the copy would be true whatever the byte is.
  def test_an_unpacking_routine_is_refused
    original = folder_original
    refused("fill_from_copy", /A block given to `fill_from_copy` cannot run/, on: :compiled) do
      data_pack(from: original, version: "1") do |slots|
        slots.numbers :out, count: 1, width: :byte, signed: false
        slots.fill_from_copy { |_copy, pack| pack[:out][0] = 1 }
      end
      game_loop { wait_vblank }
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
      method = owner.instance_method(name)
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
