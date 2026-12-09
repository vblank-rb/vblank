# frozen_string_literal: true

require "test_helper"
require "prism"

# The compiler stands on its own pieces. Today's front end, DSL::PlainRuby, is deleted once nothing
# builds through it, so nothing the compiler's files do may name it: what both need lives in
# RubyCompiler, or in a module outside dsl/plain_ruby*.
class TestNoOldFrontEndPieces < Minitest::Test
  def test_no_compiler_file_names_the_old_front_end
    named = compiler_files.flat_map { |path| old_front_end_names_in(path) }

    assert_empty named, "The compiler names today's front end (DSL::PlainRuby) in code at: #{named.join(', ')}"
  end

  private

  def compiler_files
    root = VBlank.root.join("lib", "vblank")
    [root.join("ruby_compiler.rb"), *Dir[root.join("ruby_compiler", "**", "*.rb")]]
  end

  # Where +path+ reads the constant PlainRuby, as "file:line". Comments are not code and may say where a rule came from.
  def old_front_end_names_in(path)
    found = []
    walk = lambda do |node|
      found << "#{path.to_s.delete_prefix("#{VBlank.root}/")}:#{node.location.start_line}" if old_front_end_node?(node)
      node.compact_child_nodes.each(&walk)
    end
    walk.call(Prism.parse_file(path.to_s).value)
    found
  end

  def old_front_end_node?(node)
    case node
    when Prism::ConstantReadNode then node.name == :PlainRuby
    when Prism::ConstantPathNode then node.name == :PlainRuby
    else false
    end
  end
end
