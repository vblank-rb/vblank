# frozen_string_literal: true

require "set"

module VBlank
  module RubyCompiler
    # The places per-frame code writes, which live on the console as the game plays. Anything else
    # setup made stays Ruby, and per-frame code reads it as it is.
    #
    # A place is played because per-frame code writes it, never because of how a line is spelled
    # or what it is called. So far the places are the locals of setup. A local is keyed by the scope
    # that declares it (the `VBlank.game` block, a block or lambda of setup) and its name, so a block
    # parameter that shadows a local of the same name is another place, and its game variable is
    # named as the local is, starting from the value setup left in it.
    #
    # ### Found by building again
    #
    # A block walked before another block's write of a local was seen read that local as known. So
    # each build notes every place per-frame code wrote (#written), and when a build wrote a place
    # it did not know was played from the start, the game is built again from the start knowing it
    # (RubyCompiler.next_build). The set only grows and the places are finite, so it settles.
    #
    # ### What is refused for now
    #
    # One scope run more than once in setup (a lambda called twice, a loop's block) makes one
    # local for each run, and Ruby keeps each apart. Telling them apart from one build to the next
    # needs the path from setup that the design names each place by, so a place reached through a
    # second run of its scope is refused as not built yet rather than merged with the first.
    class Places
      # A local of setup that per-frame code writes: the file, where the scope that declares it
      # starts in that file, and the local's name. The same from one build of the game to the next.
      Key = Data.define(:file, :scope_start, :name)

      # The kinds of value a local of setup can start a game variable from.
      STARTS = [Integer, Float, Symbol, TrueClass, FalseClass].freeze

      # +known+ is the Keys known to be played from the start of this build.
      def initialize(builder, known)
        @builder = builder
        @known = known
        @variables = {}
        @bindings = {}
        @written = Set.new
      end

      # The Keys per-frame code wrote in this build.
      attr_reader :written

      # The Key of the local +name+ that a block in +file+ reaches in +scope+.
      def self.key(file, scope, name) = Key.new(file: file, scope_start: scope.location.start_offset, name: name)

      # The game variable a read of the local +key+ reads, through +binding+ (a binding of the block
      # reading it), or nil where the local is not played, and reads as Ruby has it.
      def read(key, binding, place)
        return nil unless @known.include?(key) || @variables.key?(key)

        variable(key, binding, place)
      end

      # The game variable a write of the local +key+ goes into.
      def write(key, binding, place)
        @written << key
        variable(key, binding, place)
      end

      private

      def variable(key, binding, place)
        refuse_second_run!(key, binding, place)
        @variables[key] ||= made_variable(key.name, binding.local_variable_get(key.name), place)
      end

      # A local setup gave a `var` handle is that variable, and keeps the name and settings its
      # `var` line gave. Any other is a variable named as the local is, or `name_2` where a variable
      # has that name already.
      def made_variable(name, start, place)
        return start if start.is_a?(DSL::Value) && start.handle?

        refuse_unknown_start!(start, place)
        @builder.var(@builder.reserve_free_variable_name(name), start)
      end

      def refuse_second_run!(key, binding, place)
        first = (@bindings[key] ||= binding)
        return if first.equal?(binding) || same_local?(first, binding, key.name)

        raise Refused.not_built_yet(place, "A local of a block or lambda that setup runs more than once, which the game changes,")
      end

      # Do +one+ and +other+ reach one local +name+, or a local each of its own? Ruby answers this
      # only by a write: a mark put in through one and looked for through the other. The local holds
      # its own value again before this returns, so setup's objects are as setup left them.
      def same_local?(one, other, name)
        held = one.local_variable_get(name)
        mark = Object.new
        one.local_variable_set(name, mark)
        other.local_variable_get(name).equal?(mark)
      ensure
        one.local_variable_set(name, held)
      end

      def refuse_unknown_start!(start, place)
        return if STARTS.any? { |kind| start.is_a?(kind) }

        article = start.class.name.match?(/\A[AEIOU]/) ? "an" : "a"
        raise Refused.not_built_yet(place, "A local that holds #{article} #{start.class} and that the game changes")
      end
    end
  end
end
