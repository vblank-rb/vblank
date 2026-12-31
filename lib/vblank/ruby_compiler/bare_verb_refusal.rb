# frozen_string_literal: true

module VBlank
  module RubyCompiler
    # The refusal of a verb of the library's called by its bare name in a method of a class of the
    # game's own. The verb is a method of the game, which is `self` in the game block and nowhere
    # else, so Ruby finds no such method on the object. The words say whose the verb is, and show
    # the lines to write for the object at hand:
    #
    # - An object setup made can keep the game in a field: `Ball.new(self)`, then `@game.draw_rect_at`.
    # - One made as the game plays cannot (a room keeps numbers, and no game), and a class has no
    #   `new` to take it. The method is given the game where it is called: `ball.draw(self)`. Where
    #   other methods of the object call it, each of those takes the game too, and hands it on.
    class BareVerbRefusal
      # The names the lines shown can give the game, the first that the class does not use yet.
      GAME_NAMES = %w[game the_game console_game game_of_vblank].freeze

      # Walk's side: what asks for the refusal as the game's code is walked.
      module Walking
        private

        # Refuses the call at +node+ where +receiver+, the object whose method the line is in, is
        # asked by a bare name for a verb of the game that its class does not have.
        def refuse_verb_of_game!(node, receiver)
          return if library_walk? || !BareVerbRefusal.bare_call?(node)
          return unless made?(receiver) || BareVerbRefusal.of_game_class?(receiver)
          return unless BareVerbRefusal.verb?(@builder, node.name) || (@builder.respond_to?(node.name) && game_pack_method?(node.name))

          kind = receiver.is_a?(Module) ? receiver : made_kind(receiver)
          return if BareVerbRefusal.has_method?(receiver, kind, node.name)

          definition = @found.node.is_a?(Prism::DefNode) ? @found.node : nil
          fields = made?(receiver) ? receiver.fields : BareVerbRefusal.fields_of(receiver)
          refusal = BareVerbRefusal.for(receiver, game: @builder, node: node, definition: definition, kind: kind,
                                                  fields: fields, can_keep_game: !made?(receiver))
          raise refusal.refusal(place(node))
        end
      end

      # The refusal for +error+, a NameError of a line that setup ran, where the line calls a verb
      # of +game+ in a method of the game's own class. Nil for any other error, which stays Ruby's.
      def self.refusal_in_setup(error, game)
        line = error.backtrace_locations&.first
        receiver = receiver_of(error)
        return if line.nil? || receiver.nil? || !of_game_class?(receiver) || !verb?(game, error.name) || !Refused.game_file?(line)
        return if line.path.start_with?(VBlank::LIBRARY_FOLDER) || !File.file?(line.path)

        node, definition = call_at(Prism.parse_file(line.path).value, error.name, line.lineno)
        return if node.nil?

        # Setup runs in the first reading of the game, which does not know yet whether the game
        # also makes objects of the class as it plays. The form that hands the game builds either
        # way.
        self.for(receiver, game: game, node: node, definition: definition, can_keep_game: false).refusal(Refused.game_line(line))
      end

      # The refusal for +receiver+, the object, class or module whose method calls the verb. The
      # message keeps the game in a field only where +can_keep_game+, and then only for an object of
      # a class whose objects the game does not also make as it plays.
      def self.for(receiver, game:, node:, definition:, can_keep_game:, kind: receiver.is_a?(Module) ? receiver : receiver.class,
                   fields: fields_of(receiver))
        of_class = receiver.is_a?(Module)
        new(game: game, node: node, definition: definition, kind: kind, fields: fields, of_class: of_class,
            keeps_game: can_keep_game && !of_class && !game.room_class?(kind))
      end

      def self.receiver_of(error)
        error.receiver
      rescue ArgumentError # an error that a game raised itself, with no receiver
        nil
      end

      # The bare call of +name+ on the line +line+ of +tree+, and the method it is written in.
      def self.call_at(tree, name, line)
        waiting = [[tree, nil]]
        until waiting.empty?
          node, definition = waiting.pop
          return [node, definition] if bare_call?(node) && node.name == name && line.between?(node.location.start_line, node.location.end_line)

          definition = node if node.is_a?(Prism::DefNode)
          node.compact_child_nodes.each { |child| waiting << [child, definition] }
        end
      end

      def self.bare_call?(node) = node.is_a?(Prism::CallNode) && (node.receiver.nil? || node.receiver.is_a?(Prism::SelfNode))

      # Is +receiver+ a class of the game's own, or an object of one?
      def self.of_game_class?(receiver) = Module === receiver || Kinds::MadeVariable.keepable?(receiver) # rubocop:disable Style/CaseEquality -- any object

      # Is +name+ a verb that a game can call?
      def self.verb?(game, name)
        game.respond_to?(name) && (Calls.verb?(game, name) || Calls.walked_library_verb?(game, name))
      end

      def self.has_method?(receiver, kind, name)
        return receiver.respond_to?(name, true) if receiver.is_a?(Module)

        kind.method_defined?(name) || kind.private_method_defined?(name)
      end

      def self.fields_of(receiver) = receiver.is_a?(Module) ? {} : Kinds::MadeVariable.fields_of(receiver)

      # +node+ is the call, in the method +definition+ (nil where it is made from a block) of
      # +kind+, a method of the class or module itself where +of_class+. +fields+ are the object's,
      # name to value. +keeps_game+ says whether an object of the class can keep the game in a
      # field.
      def initialize(game:, node:, definition:, kind:, fields:, of_class:, keeps_game:)
        @game = game
        @node = node
        @definition = definition
        @kind = kind
        @fields = fields
        @of_class = of_class
        @keeps_game = keeps_game
        @trees = {}
      end

      def refusal(place)
        owner = @of_class ? @kind : Kinds::Variable.kind_words(@kind)
        Refused.new("#{place}: `#{@node.name}` belongs to the game and not to #{@kind}. A method of #{owner} cannot call it by its bare name.\n" \
                    "Ruby looks for a bare name on the object that the method belongs to. Here that is #{@kind}. In the game block it is the game.\n" \
                    "#{fix}")
      end

      private

      def fix
        holder = @fields.to_h.find { |_, held| held.equal?(@game) }&.first
        return "To fix this, call it on the game, which `#{holder}` holds: `#{holder}.#{call_written}`." if holder

        (@keeps_game && kept_game_fix) || handed_game_fix
      end

      # The lines that keep the game in the object, or nil where the class has a form of its own
      # that they do not fit.
      def kept_game_fix
        holder, *lines = @kind < Struct || @kind < Data ? member_lines : field_lines
        return nil if holder.nil?

        "To fix this, give the game to the object when you make it, and keep it as `#{holder}`:\n" \
          "#{code(*lines)}\n" \
          "Then call the verb on it:\n" \
          "#{code("#{holder}.#{call_written}")}"
      end

      # What holds the game in a Struct or a Data, and the lines that give it one. None where the
      # class has an `initialize` of its own.
      def member_lines
        return nil unless [Struct, Data].include?(own_initialize.owner)

        named = @kind < Struct && @kind.keyword_init?
        members = [game_name.to_sym, *@kind.members].map(&:inspect)
        members << "keyword_init: true" if named
        maker = @kind < Struct ? "Struct.new" : "Data.define"
        made = "#{maker}(#{members.join(', ')})"
        opening = [Struct, Data].include?(@kind.superclass) ? "#{@kind} = #{made} do" : "class #{@kind} < #{made}"
        [game_name, opening, "  # ...the methods it has now", "end", new_line(more: !@kind.members.empty?, named: named)]
      end

      # What holds the game in an object of a class, and the lines that give it one.
      def field_lines
        written = own_initialize
        definition = written.owner.equal?(BasicObject) ? nil : Source.method_tree(written).node
        return nil unless definition.nil? || definition.is_a?(Prism::DefNode)

        given = parameters(definition)
        ["@#{game_name}", "def initialize(#{[game_name, *given].join(', ')})", "  @#{game_name} = #{game_name}",
         *("  # ...the lines it has now" if definition&.body), "end", new_line(more: !given.nil?)]
      end

      # The `initialize` the game wrote, or Ruby's own, under any that VBlank put in front of it.
      def own_initialize
        found = @kind.instance_method(:initialize)
        found = found.super_method while found.source_location&.first&.start_with?(VBlank::LIBRARY_FOLDER) && found.super_method
        found
      end

      def new_line(more:, named: false) = "#{@kind}.new(#{"#{game_name}: " if named}self#{', ...' if more}) # in the game block"

      # The lines that give the game to the method of the line, and to each method of the object
      # that calls it, the one that the game block calls first.
      def handed_game_fix
        chain = @definition ? call_chain : []
        made = chain.first&.name == :initialize && !@of_class
        where = made ? "`initialize` when you make the object" : "the method when you call it"
        "To fix this, give the game to #{where}, and call the verb on it:\n" \
          "#{code(*handed_methods(chain), outer_call(chain.first))}" \
          "#{"\nDo the same in each other method that calls one of these." if @other_callers}"
      end

      def handed_methods(chain)
        return ["def #{'self.' if @of_class}draw(#{game_name})", "  #{game_name}.#{call_written}", "end"] if chain.empty?

        chain.each_with_index.flat_map do |method, at|
          inner = chain[at + 1]
          call = inner ? bare_call_in(method, inner.name) : call_in(method)
          line = inner ? handed_on(call) : "#{game_name}.#{call_written}"
          ["def #{'self.' if @of_class}#{method.name}(#{[game_name, *parameters(method)].join(', ')})",
           *body_lines(method, call, line).map { |each| "  #{each}" }, "end"]
        end
      end

      # `show` at +call+, as it is written once it hands the game on.
      def handed_on(call)
        block = " { ... }" if call.block.is_a?(Prism::BlockNode)
        "#{call.name}(#{[game_name, one_line(call.arguments&.slice)].compact.join(', ')})#{block}"
      end

      # The body of +method+ with +line+ in place of the statement that holds +call+.
      def body_lines(method, call, line)
        statements = method.body.is_a?(Prism::StatementsNode) ? method.body.body : [method.body].compact
        at = statements.index { |each| call && covers?(each, call) }
        return [line] if at.nil?

        [*("# ...the lines before it" if at.positive?), line, *("# ...the lines after it" if at < statements.size - 1)]
      end

      def covers?(outer, inner) = outer.location.start_offset <= inner.location.start_offset && outer.location.end_offset >= inner.location.end_offset

      # The line that calls the outermost method, +outer+, with the game.
      def outer_call(outer)
        more = ", ..." if outer && parameters(outer)
        return "#{@kind}.new(self#{more}) # where the game block makes it" if outer&.name == :initialize && !@of_class

        "#{called_on}.#{outer&.name || :draw}(self#{more}) # in the game block"
      end

      # What the call of the method is made on: the class for a method of its own, else a name for
      # an object of it.
      def called_on
        return @kind.to_s if @of_class

        RubyCompiler.snake_case(@kind.to_s.split("::").last)
      end

      # The method of the line, after those of the object that call it, directly or through
      # another: the outermost first.
      def call_chain
        chain = [@definition]
        loop do
          callers = own_definitions.select { |method| chain.none? { |each| each.name == method.name } && bare_call_in(method, chain.first.name) }
          return chain if callers.empty?

          @other_callers ||= callers.size > 1
          chain.unshift(callers.first)
        end
      end

      def bare_call_in(method, name) = nodes_of(method).find { |node| BareVerbRefusal.bare_call?(node) && node.name == name }

      # The verb's call in +method+. The walk's tree of the method can be another reading of the
      # file than this one, so the call is found by what it says.
      def call_in(method)
        named = nodes_of(method).select { |node| BareVerbRefusal.bare_call?(node) && node.name == @node.name }
        named.find { |node| node.slice == @node.slice } || named.first
      end

      def nodes_of(node)
        found = [node]
        found.each { |each| found.concat(each.compact_child_nodes) }
      end

      # The `def` of each method that the game wrote in the object's class.
      def own_definitions
        @own_definitions ||= method_names.filter_map { |name| definition_of(name) }
      end

      def method_names
        return @kind.singleton_methods(false) + @kind.singleton_class.private_instance_methods(false) if @of_class

        @kind.instance_methods + @kind.private_instance_methods
      end

      def definition_of(name)
        method = @of_class ? @kind.method(name) : @kind.instance_method(name)
        file, line = method.source_location
        return if [Object, Kernel, BasicObject].include?(method.owner) || file.nil? || file.start_with?(VBlank::LIBRARY_FOLDER) || !File.file?(file)

        @trees[file] ||= nodes_of(Prism.parse_file(file).value)
        @trees[file].find { |node| node.is_a?(Prism::DefNode) && node.name == method.original_name && node.location.start_line == line }
      end

      # The first of GAME_NAMES that the class has no parameter, local, field, member or method of.
      def game_name = @game_name ||= GAME_NAMES.find { |name| !used_name?(name) } || GAME_NAMES.last

      def used_name?(name)
        return true if @fields.to_h.keys.any? { |field| field.to_s.delete_prefix("@") == name }
        return true if !@of_class && (@kind.method_defined?(name) || @kind.private_method_defined?(name))

        [@definition, *own_definitions].compact.any? do |method|
          method.locals.include?(name.to_sym) ||
            nodes_of(method).any? { |node| node.type.start_with?("instance_variable") && node.name == :"@#{name}" }
        end
      end

      def parameters(definition) = one_line(definition&.parameters&.slice)

      # The call on one line, with no receiver.
      def call_written
        text = @node.slice
        text = "#{text.byteslice(0...(@node.block.location.start_offset - @node.location.start_offset)).strip} { ... }" if @node.block.is_a?(Prism::BlockNode)
        one_line(text).sub(/\Aself ?&?\. ?/, "")
      end

      # +text+ with its line breaks joined, and the spaces inside a line, so inside a String too,
      # as written.
      def one_line(text) = text&.gsub(/[ \t]*\n\s*/, " ")

      def code(*lines) = lines.map { |line| "    #{line}" }.join("\n")
    end
  end
end
