# frozen_string_literal: true

module VBlank
  module RubyCompiler
    # The method, or the game's block, that a line on Ruby's stack is part of, so a trace can be set
    # on it alone (KeptTraces#watch_frame).
    #
    # The stack gives a frame's file, its line and the name of its method (`Game::Files#declare`),
    # and not the method itself. The name leads to the method, and the file and the lines say it is
    # that one and not another of the same name. Where they do not, or the name leads nowhere (a
    # method of a class with no name, or of one object), the answer is nil.
    module CallerCode
      # `Files#declare`, `Files.make`: the module a method is written in, how it is called, and its
      # name.
      METHOD_NAME = /\A(?<owner>[[:upper:]]\w*(?:::[[:upper:]]\w*)*)(?<call>[#.])(?<name>.+)\z/

      # The method the frame at +location+ (Thread::Backtrace::Location) runs, a block written in it
      # included, as an UnboundMethod; +setup+, the game's block, where the frame is that block's or
      # that of a block in it; or nil.
      def self.at(location, setup)
        method_at(location) || (setup if in_block?(setup, location))
      end

      def self.method_at(location)
        named = METHOD_NAME.match(location.label.split(" in ").last) or return nil
        owner = module_named(named[:owner]) or return nil
        owner = owner.singleton_class if named[:call] == "."
        method = owner.instance_method(named[:name].to_sym)
        # A wrapper in front of the method has its name, and is of another file.
        method = method.super_method until method.nil? || holds_line?(method, location)
        method
      rescue NameError
        nil
      end
      private_class_method :method_at

      def self.module_named(name)
        found = name.split("::").inject(Object) do |scope, each|
          scope.is_a?(Module) && scope.const_defined?(each, false) or return nil
          scope.const_get(each, false)
        end
        found if found.is_a?(Module)
      end
      private_class_method :module_named

      # Is the line in +block+, and in no method written inside it?
      def self.in_block?(block, location)
        return false unless location.label.start_with?("block") && holds_line?(block, location)

        waiting = [RubyVM::InstructionSequence.of(block)]
        while (code = waiting.pop)
          code.each_child do |child|
            return false if !child.label.start_with?("block") && lines_of(child).cover?(location.lineno)

            waiting << child
          end
        end
        true
      end
      private_class_method :in_block?

      def self.holds_line?(callable, location)
        code = RubyVM::InstructionSequence.of(callable) or return false
        code.path == location.path && lines_of(code).cover?(location.lineno)
      end
      private_class_method :holds_line?

      # From the line the code starts on to the last one Ruby reports an event at, its end.
      def self.lines_of(code) = code.first_lineno..(code.trace_points.map(&:first).max || code.first_lineno)
      private_class_method :lines_of
    end
  end
end
