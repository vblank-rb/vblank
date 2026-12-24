# frozen_string_literal: true

module VBlank
  module RubyCompiler
    # Where the nil a number may hold comes from: only a read past the end of an Array, or also a
    # nil the game wrote (`target = nil`, an Array that holds nil, `find`).
    #
    # A number that may be nil keeps a flag beside it, 1 where it is nil (Kinds::OrNil), and the
    # flag goes where the number goes: into another variable's flag, or into a list of flags beside
    # an Array. So the finished program says where each 1 comes from. One is from a read past the
    # end where the compiler wrote it there for such a read (the +past_end+ statements). Every
    # other way a flag can get a 1 is taken for a nil of the game's, so a way this does not know of
    # is warned of, never left unsaid.
    #
    # Method: points-to analysis (Andersen, 1994) of one thing, nil, over the finished program.
    class NilSources
      # What can write a list of flags, and what only reads it or moves its items about.
      LIST_ITEM_KINDS = %i[list_set list_push list_fill].freeze
      LIST_KEEPING_KINDS = %i[list_new list_get list_len list_drop list_sort].freeze

      # The statements that name a variable and do not write it.
      READING_KINDS = %i[var_ref case save_store].freeze

      # +roots+ are the trees that hold every statement of the game that writes a flag, and
      # +past_end+ the `set` statements in them that a read past the end writes one with, held by
      # identity.
      def initialize(roots, past_end:)
        @past_end = past_end
        @from_game = Set.new
        @taken_from = Hash.new { |all, source| all[source] = [] }
        roots.each { |root| root.walk { |node| note(node) } }
        spread
      end

      # Can the flag in the variable +name+ be 1 only where a read past the end made it so?
      def past_end_alone?(name) = !@from_game.include?([:variable, name])

      private

      def note(node)
        case node.kind
        when :set then note_written([:variable, node.var], node.value, node)
        when :copy then @taken_from[[:variable, node.src]] << [:variable, node.dest]
        when *LIST_ITEM_KINDS then note_written([:list, node.name], node.value, node)
        when :list_new then note_new_list(node)
        else note_named_elsewhere(node)
        end
      end

      # A list made full of a flag holds the game's nil where that flag is 1 (`Array.new(4)`,
      # `[nil, nil]`): no statement writes it.
      def note_new_list(node)
        note_named_elsewhere(node)
        @from_game << [:list, node.name] if node.full_of && !node.full_of.zero?
      end

      # +value+ is written into +target+ by +node+: nought, a 1 of a read past the end, or what
      # another flag holds. Anything else is taken for the game's.
      def note_written(target, value, node)
        case value.kind
        when :int then @from_game << target unless value.value.zero? || @past_end.key?(node)
        when :var_ref then @taken_from[[:variable, value.name]] << target
        when :list_get then @taken_from[[:list, value.name]] << target
        else @from_game << target
        end
      end

      def note_named_elsewhere(node)
        return if READING_KINDS.include?(node.kind)

        Array(IR::Reach::VARIABLES_OF[node.kind]&.call(node)).each { |name| @from_game << [:variable, name] }
        return if LIST_KEEPING_KINDS.include?(node.kind)

        node.named_operands.each do |_field, held|
          Array(held).flatten.grep(Symbol).each { |name| @from_game << [:list, name] }
        end
      end

      # A place that takes a flag from one the game's nil reaches has the game's nil too.
      def spread
        waiting = @from_game.to_a
        until waiting.empty?
          source = waiting.pop
          @taken_from.fetch(source, []).each { |target| waiting << target if @from_game.add?(target) }
        end
      end
    end
  end
end
