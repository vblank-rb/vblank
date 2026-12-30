# frozen_string_literal: true

module VBlank
  module RubyCompiler
    # A Proc that setup made, called by per-frame code, mixed into Walk: its body is walked where it
    # is called, as a method's is, with the locals and the `self` of where it was made.
    #
    # A lambda takes just the values it names, and `return` and `next` give its answer. A proc
    # takes any number, with nil for one it is not given, `next` gives its answer, and its `return`
    # would leave the code it was made in.
    module Procs
      # What calls a Proc.
      CALLS = %i[call [] yield].freeze

      # The binding of +block+, or nil where it has none: one made from a method or a Symbol, or made to be shared between
      # Ractors, holds no local of where it was made.
      def self.binding_of(block)
        block.binding
      rescue ArgumentError
        nil
      end

      # Was +block+ made of a method (`part.method(:add).to_proc`), and not written as a block or
      # lambda? Such a Proc has no code of its own or, since Ruby 4.1, the method's. A
      # `def` opens no block where it is written, but a method made by `define_method` has a
      # block's code, so that one is told by being written where a method of the Proc's `self` is,
      # while none of the locals around it is in the Proc's binding. A block or lambda the game
      # wrote has those locals, or is written where no method of its `self` is. The methods are
      # asked for by Kernel's own `methods`, `private_methods` and `method`, since an object of the
      # game's may have its own by those names (a Struct's field, say).
      #
      # Must not compare compiled code by dumping it (`InstructionSequence#to_a`): Ruby 4.1.0 can
      # crash when Ractors dump the code of one method at once.
      def self.made_from_method?(block)
        return true if RubyVM::InstructionSequence.of(block).nil? || !Source.written_as_block?(block)
        return false unless block.lambda?

        binding = binding_of(block)
        return false unless binding&.local_variables&.empty?

        receiver = binding.receiver
        return false unless Object === receiver

        names = [*Kernel.instance_method(:methods).bind_call(receiver), *Kernel.instance_method(:private_methods).bind_call(receiver)].uniq
        method_of = Kernel.instance_method(:method)
        written = written_at(block)
        names.any? { |name| written_at(method_of.bind_call(receiver, name)) == written }
      end

      # Where the code of +made+, a Proc or a Method, is written: its file, and where it starts and
      # ends there. Nil where Ruby has no code of its own for it, as for a reader.
      def self.written_at(made)
        range = made.source_range or return nil
        [range.path, range.absolute_path, range.start_line, range.start_column, range.end_line, range.end_column]
      end
      private_class_method :written_at

      # Is +name+ on +receiver+ a call of a Proc?
      def proc_call?(receiver, name) = (receiver.instance_of?(Proc) || receiver.instance_of?(Method)) && CALLS.include?(name)

      # Walks the body of +block+, the Proc this walk was made for, given +arguments+, and gives its
      # answer, or nil where it is not +wanted+ (#call_method).
      def call_proc(block, arguments, node, wanted:, keywords: {})
        @next_answers = true
        walk_body_for_answer(node, wanted, returns: block.lambda?) { proc_locals(block, arguments, node, keywords) }
      end

      # What stands for the Proc of a method made by `define_method` in #proc_locals: it takes
      # just the values it names.
      MadeMethodBlock = Data.define do
        def lambda? = true
      end

      # Walks the body of the block this walk was made for, the one `define_method` made a method
      # of, given +arguments+, and gives its answer, or nil where it is not +wanted+. As a
      # lambda's, its `return` gives the answer.
      def call_made_method_block(arguments, node, wanted:, keywords: {})
        @next_answers = true
        walk_body_for_answer(node, wanted, returns: true) { proc_locals(MadeMethodBlock.new, arguments, node, keywords) }
      end

      # The name a Proc made from a Symbol (`:succ.to_proc`) calls, or nil for any other Proc. Ruby
      # shows it in the Proc's own description, `(&:succ)`.
      def self.symbol_proc_name(block) = block.inspect[/\(&:([^)\s]+)\)/, 1]&.to_sym

      private

      # The call of +block+ at +node+, in a walk of its own. +self_object+ is its
      # `self` where it is not the one of where the Proc was made (`instance_exec`).
      def walk_proc(node, block, arguments, keywords, self_object: nil)
        return call_method_value(node, block.receiver, block.name, arguments, keywords) if block.instance_of?(Method)

        refuse_not_built!(node, "Keywords given to `#{call_word(node)}` of a proc") unless keywords.empty? || block.lambda?
        # One made from a method or a Symbol is no block the game wrote, so there is none to walk:
        # a Symbol's says its method, and any other is refused.
        made_from_method = Procs.made_from_method?(block)
        return call_symbol_proc(node, block, arguments, keywords) if made_from_method && Procs.symbol_proc_name(block)
        refuse_method_proc!(node) if made_from_method
        refuse_not_built!(node, "A Proc of VBlank's own") if block.source_location.first.start_with?(VBlank::LIBRARY_FOLDER)

        binding = Procs.binding_of(block) or refuse_not_built!(node, "A Proc made to be shared between Ractors")
        in_called_walk(node, Source.tree_of(block), binding, self_object || binding.receiver, arguments, keywords) do |walk, given, given_keywords|
          walk.call_proc(block, given, node, wanted: !unused?(node), keywords: given_keywords)
        end
      end

      # `proc.call(receiver, *arguments)` of a Proc made from a Symbol: the Symbol's method of the
      # first argument, given the rest.
      def call_symbol_proc(node, block, arguments, keywords)
        refuse_not_built!(node, "A Proc made from a Symbol, given no receiver,") if arguments.empty?

        apply(node, settled(arguments.first, node), Procs.symbol_proc_name(block), arguments.drop(1), keywords)
      end

      # `method.call(*arguments)` of a Method (`part.method(:add)`): the method of its object,
      # called as Ruby calls it, which reaches a private method too.
      def call_method_value(node, receiver, name, arguments, keywords)
        held = @method_value_call
        @method_value_call = node
        apply(node, receiver, name, arguments, keywords)
      ensure
        @method_value_call = held
      end

      # Is +node+ the call of a Method, which reaches the private methods of its object?
      def method_value_call?(node) = @method_value_call.equal?(node) || HandedBlocks.method_call?(node)

      # The refusal of a Proc made of a method, by `curry` or by `>>`, wherever it is called or
      # handed on: none has a block the game wrote. A game writes the block instead, since
      # recovering what such a Proc calls is costly, and differs by Ruby.
      def refuse_method_proc!(node)
        raise Refused.not_built_with_fix(place(node), "A Proc made from a method, or by `curry` or `>>`,",
                                         why: "A Proc from `method(:add).to_proc`, `curry` or `>>` does not say which method or block of the game it calls.",
                                         fix: "To fix this, write a block that calls the method: `{ |v| part.add(v) }`. " \
                                              "A Method with no `to_proc` works too: `add = part.method(:add)`, then `add.call(v)`.")
      end

      # The locals of +block+'s body, given +arguments+.
      def proc_locals(block, arguments, node, keywords)
        written = @found.node.parameters
        taken = written.is_a?(Prism::BlockParametersNode) ? written.parameters : nil
        return method_locals(taken, arguments, node, keywords) if block.lambda? && (written.nil? || written.is_a?(Prism::BlockParametersNode))

        names = parameter_names(@found.node)
        if block.lambda?
          refuse_arity!(node, arguments) unless names.size == arguments.size
        elsif names.size > 1 && arguments.size == 1 && array?(arguments.first)
          refuse_not_built!(node, "An Array taken apart into the names of a proc")
        end
        names.each_with_index.to_h { |name, at| [name, parameter(name, arguments[at], node, block: true)] }
      end
    end
  end
end
