# frozen_string_literal: true

module VBlank
  module RubyCompiler
    class StaleFields
      # What to write where a later line of setup uses a field the console changes. Where the
      # console has nothing the block needs, `times` does the same in Ruby, and the refusal gives
      # that text. Else it says in words what is safe: a later line moved for the author can work
      # out another number.
      class Fix
        # A block of these alone asks the console for nothing.
        PLAIN = %i[repeat if else set add sub int var_ref binop neg bit_not absolute clamped].freeze
        private_constant :PLAIN

        def initialize(field)
          @field = field
          @writers = field.writers.flat_map do |writer, statements|
            call = repeat_at(writer)
            statements.map { |statement| [call, statement] }
          end
        end

        def words
          times_words || "use `#{@field.written}` only in the `game_loop`. Or count it with Ruby's own `times`, " \
                         "as in `5.times { ... }`, where the block needs nothing from the console."
        end

        # The way out where the object was frozen: +found+ are the lines of the `freeze`
        # (Lines::FreezeLines).
        def freeze_words(found)
          frozen = case @field.object
                   when Array then "Array"
                   when Hash then "Hash"
                   else "object"
                   end
          which = found.certain ? "the `freeze` on line #{found.lines.first.number}" : "the `freeze` that freezes it"
          times_words || "take out #{which}. The console cannot change a frozen #{frozen}."
        end

        private

        def times_words
          # A field that a routine writes has no `repeat` to put another word in place of.
          return if @writers.empty?
          return unless @writers.all? { |call, statement| call && plain?(statement) }

          written = @writers.map { |call, _| "`#{with_times(call)}` in place of `#{head_of(call)}`" }
          "write #{written.uniq.join(' and ')}. Ruby then counts while the game builds."
        end

        def plain?(statement)
          return false unless statement.kind == :repeat && statement.count.kind == :int

          nodes = statement.walk.to_a
          set = nodes.filter_map { |node| node.operand_named(IR::Unchanging::VARIABLE_WRITERS[node.kind]) if IR::Unchanging::VARIABLE_WRITERS.key?(node.kind) }
          nodes.all? { |node| PLAIN.include?(node.kind) && (node.kind != :var_ref || set.include?(node.name)) }
        end

        def repeat_at(writer)
          path, line = Messages::AuthorSource.path_and_line(writer)
          return unless File.file?(path)

          Lines.nodes_under(Source.parsed_program(path)).find do |node|
            node.is_a?(Prism::CallNode) && node.name == :repeat && node.block && node.location.start_line == line
          end
        end

        def count_of(call) = call.arguments&.arguments&.first

        def with_times(call)
          count = count_of(call)
          count.is_a?(Prism::IntegerNode) ? "#{count.slice}.times" : "(#{count.slice}).times"
        end

        def head_of(call) = "#{call.receiver && "#{call.receiver.slice}."}repeat(#{count_of(call)&.slice})"
      end
    end
  end
end
