# frozen_string_literal: true

module VBlank
  module RubyCompiler
    # A name or a number that picks a scene and that no line of the game changes: `mode = :title`
    # and `call mode` in a game with one scene so far. The walk reads it as Ruby does, so the
    # builder would be handed `call :title`, which no line wrote, and what asks which scene is up
    # reads the variable that picks. So it is handed over marked (Builder::Scenes::FixedPick), and
    # the place it was read from is noted as one the game keeps: the next build reads a variable
    # there, and builds as it builds a game that changes it.
    #
    # Where it was read from no place that can be a variable (a constant, a local made on each
    # pass, a local of a method or of a block inside setup), the builder keeps the number in a
    # variable of its own.
    #
    # Method: online partial evaluation, as Places does it: a pick is fixed until a line changes it.
    module FixedPicks
      private

      # The +arguments+ and +keywords+ of the `call` at +node+, with the name or the number that
      # picks a routine marked where it is fixed and the line does not write it out.
      def mark_fixed_picks(node, arguments, keywords)
        given = node.arguments&.arguments || []
        picks = arguments.first
        return [[fixed_pick(given.first, picks)], keywords] if picks.is_a?(Symbol) && arguments.one? && !given.first.is_a?(Prism::SymbolNode)

        number = keywords[:number]
        written = number_node(given)
        return [arguments, keywords] unless picks.is_a?(Hash) && number.is_a?(Integer) && written && !written.is_a?(Prism::IntegerNode)

        [arguments, keywords.merge(number: fixed_pick(written, number))]
      end

      # What the line gives as `number:`, or nil.
      def number_node(given)
        keywords = given.grep(Prism::KeywordHashNode).flat_map(&:elements).grep(Prism::AssocNode)
        keywords.find { |each| each.key.is_a?(Prism::SymbolNode) && each.key.unescaped == "number" }&.value
      end

      # +value+, which +node+ picks a routine by, marked as fixed.
      def fixed_pick(node, value) = Builder::Scenes::FixedPick.new(value: value, keep: keep_of(node))

      # Is what +node+ reads written out in the game's lines: a constant, or a local or instance
      # variable of the game block whose every line there gives it a number, a Symbol or such a
      # constant? A value made any other way can come from a `setting`, which each build may give.
      def set_from_literals?(node)
        node = node.value if node.is_a?(Prism::ImplicitNode)
        case node
        when Prism::ConstantPathNode then true
        when Prism::ConstantReadNode then literal_writes_only?(node.name)
        when Prism::LocalVariableReadNode
          return false if pass_local?(node.depth) || place_key(node.depth, node.name) != @builder.game_block_key(node.name)

          literal_writes_only?(node.name, needed: true)
        when Prism::InstanceVariableReadNode
          @self.equal?(@builder) && literal_writes_only?(node.name, needed: true)
        else false
        end
      end

      # Does every line of the game block that writes +name+ give it a value written out? +needed+:
      # one line at least must write it.
      def literal_writes_only?(name, needed: false)
        writes = @builder.writes_in_game_block(name)
        return false if needed && writes.empty?

        writes.all? do |write|
          case write
          when Prism::LocalVariableWriteNode, Prism::InstanceVariableWriteNode, Prism::ConstantWriteNode then literal_pick_value?(write.value)
          else false
          end
        end
      end

      # Is +node+ a number or a Symbol written out, or a constant that stands for one?
      def literal_pick_value?(node)
        case node
        when Prism::IntegerNode, Prism::SymbolNode then true
        when Prism::ConstantReadNode, Prism::ConstantPathNode then set_from_literals?(node)
        else false
        end
      end

      # What notes the place +node+ reads, a local of setup or an instance variable, as one the game
      # keeps (Builder::Scenes::FixedPick), or nil where it reads neither. It answers false where an
      # earlier build noted the place and the read gave a fixed value all the same.
      def keep_of(node)
        key = place_key_read_by(node) or return
        places = @places
        lambda do
          next false if places.known?(key)

          places.note_fixed_pick(key)
          true
        end
      end

      # The key (Places) of the place +node+ reads, or nil. A local counts only where it is the game
      # block's own: setup may run a method or a block inside it more than once, and each run has a
      # local of its own, which cannot be one variable of the game.
      def place_key_read_by(node)
        node = node.value if node.is_a?(Prism::ImplicitNode)
        case node
        when Prism::LocalVariableReadNode
          return if pass_local?(node.depth)

          key = place_key(node.depth, node.name)
          key if key == @builder.game_block_key(node.name)
        when Prism::InstanceVariableReadNode
          @places.field_key_reached(@self, node.name, place(node))
        end
      end

      # What the end of a build asks about the lines that pick a scene, where the game has a
      # FixedPick. Mixed into the builder (PerFrameVerbs).
      module Building
        # The nodes of the game block that write the local, instance variable or constant +name+.
        def writes_in_game_block(name) = @ruby_compiler_setup_parts.writing_nodes(name)

        # A `case` picks by a value fixed while the game is built, and no `when` holds it, so it
        # runs nothing and picks no scene. +message+ refuses it
        # (Builder::Scenes#refuse_missed_case!), and is nil where the value may come from a
        # `setting`.
        def note_missed_case(message) = (@missed_cases ||= []) << message

        private

        def fixed_pick_variables = [*super, *@ruby_compiler_places&.unwritten_picked_variables]

        # The scenes a `call` of the name +by_name+ holds has an arm for: +scenes+, every one. In a
        # game with a fixed pick, a name that only funcs are given has none, so it is no second line
        # that picks a scene (Builder::Scenes#refuse_fixed_pick_beside_another_pick!).
        def scenes_of_name_call(by_name, scenes)
          fixed = fixed_pick_variables.any? || (@picked_calls || []).any? { |picked| declared_scene?(picked.name) }
          return scenes unless fixed

          names_held_by_name_call(by_name).any? { |name| declared_scene?(name) } ? scenes : []
        end

        # A `call` of a name stops the game where the name is none it can run. Where every number
        # the program puts in the variable is a scene's, that stop cannot run: it goes, and the
        # build does not warn of it. Must run once every body is built, since StateFlow reads the
        # whole program.
        def remove_stops_no_name_reaches
          flow = StateFlow.new([@program, *@boot_inits], @zero_filled_lists || []) { |write| under_game_test?(write) }
          @ruby_compiler_scenes_by_name.each do |by_name|
            dispatch, = @ruby_compiler_name_dispatches[by_name]
            name = by_name.handle.node.name
            next if dispatch.nil? || persisted?(name)

            scenes = dispatch.clauses.filter_map { |number, target| number if target.to_s.start_with?("_scene_") }
            next unless flow.trace(name).numbers&.all? { |number| scenes.include?(number) }

            by_name.stop.parent&.children&.reject! { |child| child.equal?(by_name.stop) }
          end
        end
      end
    end
  end
end
