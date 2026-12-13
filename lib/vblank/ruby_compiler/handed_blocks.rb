# frozen_string_literal: true

require "prism"

module VBlank
  module RubyCompiler
    # The block that a Symbol or a block handed on stands for, where a call hands one to a walk of Ruby's own
    # (`parts.each(&:hide)`, `3.times(&add)`): written out as the block a person would write in its place,
    # `{ |item| item.hide }` and `{ |item| add.call(item) }`, so the walk builds it as it builds any block.
    #
    # Ruby makes `&:hide` a lambda that calls `hide` on the first value it is handed and hands it the rest,
    # and runs `&add` as the block itself. Both are that written block only where the walk hands the block one
    # value each round, so OwnBlocks#handed_block_call writes one only for such a walk.
    #
    # Every node of the block written out stands where the `&` argument stands in the game's file, so an
    # error names that line, and a place the walk keys by where it is written is that argument's own. The
    # read of the block handed on is that read itself, one scope deeper. A call is written out once per Ractor
    # and kept, as the game's own tree is (Source), so every build of the game walks the same nodes.
    module HandedBlocks
      # What a Symbol stands for, and what a block handed on does.
      SYMBOL_BLOCK = "_ { |handed_item| handed_item.handed_name }"
      HANDED_BLOCK = "_ { |handed_item| handed_block.call(handed_item) }"
      # What a bare `&` stands for: the block the method itself was given.
      FORWARDED_BLOCK = "_ { |handed_item| yield handed_item }"

      module_function

      # +node+, a call whose last argument is `&:name` or `&local`, with that block written out.
      def call_node(node)
        written = Ractor.current[:vblank_ruby_compiler_handed_blocks] ||= ObjectSpace::WeakMap.new
        written[node] ||= node.copy(block: block_node(node.block))
      end

      # Is +node+ the read of a block handed on, in a block written out here?
      def handed_read?(node) = (Ractor.current[:vblank_ruby_compiler_handed_reads] ||= ObjectSpace::WeakMap.new).key?(node)

      # The block +argument+ (`&:name` or `&local`) stands for.
      def block_node(argument)
        expression = argument.expression
        return relocated(template(FORWARDED_BLOCK), argument.location) if expression.nil?
        return relocated(template(SYMBOL_BLOCK), argument.location).then { |block| named(block, expression.unescaped.to_sym) } if expression.is_a?(Prism::SymbolNode)

        relocated(template(HANDED_BLOCK), argument.location).then { |block| reading(block, expression) }
      end

      def template(source) = Prism.parse(source).value.statements.body.first.block

      # +node+ and the nodes under it, each standing at +location+.
      #
      # Only the node's own fields go back to Node#copy, read from Prism::Reflection: from Prism 2,
      # deconstruct_keys also hands the text at each location (`opening` beside `opening_loc`), which copy
      # refuses.
      def relocated(node, location)
        fields = Prism::Reflection.fields_for(node.class).map(&:name)
        changes = node.deconstruct_keys(nil).slice(:location, *fields).to_h do |key, held|
          if key == :location || key.to_s.end_with?("_loc") then [key, held && location]
          elsif held.is_a?(Prism::Node) then [key, relocated(held, location)]
          elsif held.is_a?(Array) then [key, held.map { |each| each.is_a?(Prism::Node) ? relocated(each, location) : each }]
          else [key, held]
          end
        end
        node.copy(**changes)
      end

      # +block+, the Symbol block, calling +name+.
      def named(block, name)
        call = block.body.body.first.copy(name: name)
        (Ractor.current[:vblank_ruby_compiler_symbol_calls] ||= ObjectSpace::WeakMap.new)[call] = true
        block.copy(body: block.body.copy(body: [call]))
      end

      # Is +node+ the call a Symbol stands for? Ruby's Symbol#to_proc calls it from outside the object, wherever the
      # Symbol is written, so it reaches only a public method (Methods#hidden_from?).
      def symbol_call?(node) = (Ractor.current[:vblank_ruby_compiler_symbol_calls] ||= ObjectSpace::WeakMap.new).key?(node)

      # +block+, the handed block, calling what +expression+, a local, holds: read one scope deeper.
      def reading(block, expression)
        read = expression.copy(depth: expression.depth + 1)
        (Ractor.current[:vblank_ruby_compiler_handed_reads] ||= ObjectSpace::WeakMap.new)[read] = true
        call = block.body.body.first
        block.copy(body: block.body.copy(body: [call.copy(receiver: read)]))
      end
    end
  end
end
