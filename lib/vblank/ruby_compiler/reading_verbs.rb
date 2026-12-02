# frozen_string_literal: true

module VBlank
  module RubyCompiler
    # The verbs that go on reading a number setup hands them, every frame, for as long as the game runs: a number
    # on a tiled screen's HUD, a see-through layer's amount. Setup runs as Ruby, so such a verb would be handed
    # the number's value once and show it for ever. So in setup, each argument such a verb goes on reading is
    # walked as game code where the call is written, with setup's locals in hand (Walk#setup_argument): a place
    # the game changes is handed over as the game's number and followed, as today's front end follows it, and a
    # value the game never changes folds to the same constant Ruby gave. What the walk does not build is refused
    # naming the line.
    #
    # The list is of what each verb records, not of its name: a verb that keeps the value in a declaration the
    # console reads every frame (a sprite of the HUD, a see-through layer), or in a list the build reads again
    # every frame (a flipbook's beat). A verb that records a statement where it is written reads the number once,
    # as the game starts, and so does Ruby: `sprite at:`, `fade`, `blit`. A test holds the list to the IR's
    # declarations and the builder's lists.
    module ReadingVerbs
      # The verbs, and the arguments each goes on reading: a position, or a keyword.
      ARGUMENTS = {
        draw_number: [0].freeze,                            # A live number of the HUD
        draw_text: [0, :showing].freeze,                    # Words with numbers in them, and the test picking a colour
        layer: %i[transparency shows shows_behind].freeze,  # A see-through layer's amounts
        mark: %i[offset].freeze,                            # Where a mark stands from its sprite
        sprite: %i[rate].freeze                             # A flipbook's beat
      }.freeze

      # The declarations of the IR that hold a value the console reads every frame (a value operand).
      KEPT_KINDS = %i[object see_through_layer].freeze

      # The builder's lists of what it steps every frame, read when the program is finished
      # (Builder#finalize_animation_steps).
      FRAME_LISTS = %i[@animations @pool_animations].freeze

      # Each method of the builder that records one of KEPT_KINDS or adds to one of FRAME_LISTS, and the verbs of
      # ARGUMENTS a game's number reaches it through. One that a game's number does not reach says why.
      RECORDERS = Ractor.make_shareable({
        hud_glyph_object: %i[draw_number draw_text],
        make_layer_transparent: %i[layer],
        mark: %i[mark],
        register_animation: %i[sprite],
        hardware_sprite: "A sprite's place is its own variables, which `at:` sets once, as the game starts.",
        clip_hardware_sprite: "A sprite of clips takes its frames and holds from a file.",
        setup_clip_animation: "A sprite of clips takes its frames and holds from a file.",
        setup_pool_art: "A pool's place and pose are its own fields.",
        register_pool_animation: "A pool's beat is `drawn_as rate:`, written in its Struct, where no local of setup is."
      })

      # The verbs whose number is read again only on a tiled screen, where the HUD is sprites the console
      # draws every frame. On a painted screen they draw once, where they are written.
      ON_TILED_SCREENS = %i[draw_number draw_text].freeze

      # The verbs that keep the tests around them, which a HUD sprite is shown while (Builder#gated_by_open_conditions).
      KEEP_TESTS_AROUND = %i[draw_number draw_text mark].freeze

      # The verbs whose block runs game code, which a walk reads; setup's tests stop there.
      WALKED = BlockTakers::GAME_CODE

      # The tests around a node: the nodes whose first part picks whether the rest runs.
      TESTING = [Prism::IfNode, Prism::UnlessNode, Prism::CaseNode, Prism::CaseMatchNode, Prism::AndNode, Prism::OrNode,
                 Prism::WhileNode, Prism::UntilNode].freeze

      # Where a call of setup is: its tree, the scopes around it innermost first, the modules it is written in, and
      # whether it is inside the block of a verb a walk reads (WALKED).
      Site = Data.define(:call, :scopes, :nesting, :walked)

      module_function

      # The call of +name+ at +location+ (a Thread::Backtrace::Location) in a game's file, written in +setup+ (a
      # Prism node, the game block) or a block inside it, or nil where the line holds none.
      def site(location, name, setup)
        found = calls_at(location, name).select { |each| own_call?(each.call) && in_setup?(each.scopes, setup) }
        raise Refused.not_built_yet(place_of(location), "Two calls of `#{name}` on one line in setup") if found.size > 1

        found.first
      end

      # Each Site of a call of +name+ on the line of +location+.
      def calls_at(location, name)
        found = []
        collect_calls(program(location.path), name, location.lineno, found)
        found
      end

      # Are +scopes+, innermost first, those of a line of +setup+ or of a block inside it, and no method?
      def in_setup?(scopes, setup)
        at = scopes.index { |scope| same_node?(scope, setup) }
        !at.nil? && scopes.first(at).all? { |scope| scope.is_a?(Prism::BlockNode) || scope.is_a?(Prism::LambdaNode) }
      end

      # Is the call of +name+ at +location+, outside setup's own lines, given only values written out in each argument
      # the verb goes on reading, so that Ruby's value is the one there is?
      def written_out?(location, name)
        found = calls_at(location, name)
        !found.empty? && found.all? do |each|
          read_arguments(name, each.call, place_of(location)).all? { |_what, node| literal?(node) }
        end
      end

      # The node kinds of a value written out.
      LITERALS = [Prism::IntegerNode, Prism::FloatNode, Prism::StringNode, Prism::SymbolNode, Prism::NilNode, Prism::TrueNode,
                  Prism::FalseNode, Prism::ArrayNode].freeze

      def literal?(node) = LITERALS.any? { |kind| node.is_a?(kind) } && node.compact_child_nodes.all? { |child| literal?(child) }

      def place_of(location) = "#{File.basename(location.path)}:#{location.lineno}"

      # The tests around each call of a verb of KEEP_TESTS_AROUND in +setup+'s tree, a game block, each [call, test]:
      # outside the blocks a walk reads, and outside methods.
      def tested_calls(setup)
        found = []
        collect_tested(setup.body, [], found) if setup.body
        found
      end

      def collect_tested(node, tests, found)
        case node
        when Prism::CallNode
          tests.each { |test| found << [node, test] } if KEEP_TESTS_AROUND.include?(node.name) && own_call?(node)
          return if WALKED.include?(node.name) && own_call?(node)
        when Prism::DefNode, Prism::ClassNode, Prism::ModuleNode, Prism::LambdaNode then return
        end
        test = TESTING.find { |kind| node.is_a?(kind) } && test_of(node)
        node.compact_child_nodes.each do |child|
          collect_tested(child, child.equal?(test) || test.nil? ? tests : [*tests, test], found)
        end
      end

      # The part of +node+, one of TESTING, that picks whether the rest runs.
      def test_of(node)
        case node
        when Prism::AndNode, Prism::OrNode then node.left
        when Prism::CaseNode, Prism::CaseMatchNode then node.predicate
        else node.predicate
        end
      end

      def own_call?(node) = node.receiver.nil? || node.receiver.is_a?(Prism::SelfNode)

      def same_node?(one, other) = one.class == other.class && one.location.start_offset == other.location.start_offset

      # The game's file +path+ parsed, once per file and Ractor, and again where it changed.
      def program(path)
        files = (Ractor.current[:ruby_compiler_reading_files] ||= {})
        changed = File.mtime(path)
        kept = files[path]
        return kept.last if kept&.first == changed

        files[path] = [changed, Prism.parse_file(path).value]
        files[path].last
      end

      # The Site of +target+, a node of the game's file +path+, by where it starts.
      def site_of(path, target)
        found = []
        collect(program(path), [], [], false, found) { |node| same_node?(node, target) }
        found.first
      end

      def collect_calls(node, name, line, found)
        collect(node, [], [], false, found) { |each| each.is_a?(Prism::CallNode) && each.name == name && each.location.start_line == line }
      end

      # Each node under +node+ the block picks, as a Site. +walked+ is whether a block a walk reads is around it.
      def collect(node, scopes, nesting, walked, found, &wanted)
        found << Site.new(call: node, scopes: scopes.reverse, nesting: nesting.reverse, walked: walked) if wanted.call(node)
        if node.is_a?(Prism::ClassNode) || node.is_a?(Prism::ModuleNode)
          nesting = [*nesting, [nesting.last, node.constant_path.slice].compact.join("::")]
        end
        scopes = [*scopes, node] if Source::SCOPES.any? { |kind| node.is_a?(kind) }
        walks = node.is_a?(Prism::CallNode) && WALKED.include?(node.name) && own_call?(node)
        node.compact_child_nodes.each do |child|
          collect(child, scopes, nesting, walked || (walks && child.equal?(node.block)), found, &wanted)
        end
      end

      # The nodes of +call+'s arguments that +name+ goes on reading, each [what, node]: the argument as written.
      # One handed on by `*`, `**` or `&`, which the tree does not show, is refused at +place+.
      def read_arguments(name, call, place)
        written = call.arguments&.arguments || []
        if written.any? { |node| [Prism::SplatNode, Prism::ForwardingArgumentsNode].any? { |kind| node.is_a?(kind) } }
          raise Refused.not_built_yet(place, "`#{name}` given its arguments by `*`")
        end

        keywords = written.last.is_a?(Prism::KeywordHashNode) ? written.last.elements : []
        if keywords.any? { |pair| !pair.is_a?(Prism::AssocNode) || !pair.key.is_a?(Prism::SymbolNode) }
          raise Refused.not_built_yet(place, "`#{name}` given its keywords by `**`")
        end

        positional = keywords.empty? ? written : written[0...-1]
        ARGUMENTS.fetch(name).filter_map do |what|
          node = what.is_a?(Integer) ? positional[what] : keywords.find { |pair| pair.key.unescaped.to_sym == what }&.value
          [what, node] if node
        end
      end

      # The locals +node+ reads at each depth, each [depth, name].
      def locals_read(node, found = [])
        found << [node.depth, node.name] if node.is_a?(Prism::LocalVariableReadNode)
        node.compact_child_nodes.each { |child| locals_read(child, found) }
        found
      end

      # The builder of a game on the compiler, as setup calls a verb of ARGUMENTS: each argument the verb goes on
      # reading walked as game code. Mixed into PerFrameVerbs, which hands each such verb its arguments.
      module Setup
        private

        # +given+ and +settings+, the arguments setup handed the verb +name+ from +location+, with each one the verb
        # goes on reading walked as game code, as [given, settings], or nil where the call is anything else's and left
        # as it is: a walk's, or VBlank's own.
        def arguments_read_again(name, given, settings, location)
          return nil unless @ruby_compiler_in_setup && read_again?(name)
          return nil if location.path.start_with?(DSL::PlainRuby::BlockChecks.library_folder)

          # A line of game code that a once runs while building is setup code of the once's (Once#run_as_setup).
          return nil if ReadingVerbs.calls_at(location, name).any?(&:walked)

          setup = Source.tree_of(@ruby_compiler_setup)
          site = ReadingVerbs.site(location, name, setup.node)
          place = ReadingVerbs.place_of(location)
          unless site
            return nil if ReadingVerbs.written_out?(location, name)

            raise Refused.not_built_yet(place, "`#{name}` given a number in a method that setup calls")
          end

          scopes = site.scopes
          # Setup's locals are where the paths to its parts start, as a game block's are (Places#note_root).
          @ruby_compiler_places.note_root(@ruby_compiler_setup_binding)
          walk = Walk.new(self, Source::Found.new(node: site.call, file: location.path, nesting: site.nesting.filter_map { |path| Source.module_named(path) },
                                                  scopes: scopes), @ruby_compiler_setup_binding, @ruby_compiler_places, @ruby_compiler_settings,
                          self_object: @ruby_compiler_setup_binding.receiver)
          given = given.dup
          settings = settings.dup
          ReadingVerbs.read_arguments(name, site.call, place).each do |what, node|
            walked = setup_argument(walk, node, scopes.index { |scope| ReadingVerbs.same_node?(scope, setup.node) }, name, place)
            what.is_a?(Integer) ? given[what] = walked : settings[what] = walked
          end
          [given, settings]
        end

        # Runs the block, a verb handed the game's numbers, and gives what it gives. A build that does not know each
        # place the game changes yet hands the verb what setup left, which it may refuse where the game's number would
        # do: the error is kept, and the build goes on to learn more (PerFrameVerbs#keeping_walk_error).
        def verb_given_game_numbers
          given_back = nil
          keeping_walk_error { noting_verb_error { given_back = yield } }
          given_back
        end

        # Does +name+ go on reading its numbers on this screen?
        def read_again?(name) = !ReadingVerbs::ON_TILED_SCREENS.include?(name) || Builder::Text::TILE_HARDWARE_MODES.include?(@screen_mode)

        # +node+, an argument of +name+ written at +place+, walked by +walk+, whose scope of setup is +setup_depth+ scopes out.
        def setup_argument(walk, node, setup_depth, name, place)
          reads = ReadingVerbs.locals_read(node)
          if reads.any? { |depth, _local| depth < setup_depth } || SetupWatch.asks_its_frame?(node)
            raise Refused.not_built_yet(place, "`#{name}` given a local of a block inside setup")
          end

          mark = statement_mark
          walked = walk.setup_argument(node)
          raise Refused.not_built_yet(place, "`#{name}` given a number worked out by code that changes the game") if recorded_since?(mark)

          reads.each { |_depth, local| @ruby_compiler_shown_locals << [local, @ruby_compiler_setup_binding.local_variable_get(local), place] }
          walked
        end

        # Refuses a local of setup that a verb of ARGUMENTS read, and that setup changed after: the verb took the number
        # as it was then, and the game starts from what setup left.
        def refuse_changed_shown_locals!
          @ruby_compiler_shown_locals.each do |local, held, place|
            next if @ruby_compiler_setup_binding.local_variable_get(local).equal?(held)

            raise Refused.not_built_yet(place, "A number shown here that setup changes on a later line (`#{local}`)")
          end
        end

        # Refuses a verb of KEEP_TESTS_AROUND written under a test in setup that reads a place the game changes. Today's
        # front end shows it while the test holds, and Ruby decides the test once, while building.
        def refuse_tested_shows!
          return unless Builder::Text::TILE_HARDWARE_MODES.include?(@screen_mode)

          setup = Source.tree_of(@ruby_compiler_setup)
          ReadingVerbs.tested_calls(setup.node).each do |call, test|
            place = Source.place(setup.file, call)
            next unless played_test?(setup, test)

            raise Refused.at(place, "`#{call.name}` under a test of a number the game changes, above `game_loop`,",
                             why: "Setup runs one time, so the test picks one time whether it shows.",
                             fix: "To fix this, write the test in a `scene` or in `game_loop`, and show the words there.")
          end
        end

        # Does +test+, written in +setup+ (Source::Found), read a place the game changes?
        def played_test?(setup, test)
          site = ReadingVerbs.site_of(setup.file, test)
          setup_depth = site.scopes.index { |scope| ReadingVerbs.same_node?(scope, setup.node) }
          reads = ReadingVerbs.locals_read(test)
          # A local of a block inside setup is none of the game's places, and has no binding here: the places of the others say.
          if reads.any? { |depth, _local| depth < setup_depth }
            return reads.any? { |depth, local| depth >= setup_depth && @ruby_compiler_places.played?(Places.key(setup.file, site.scopes[depth], local)) }
          end

          walk = Walk.new(self, Source::Found.new(node: test, file: setup.file, nesting: site.nesting.filter_map { |path| Source.module_named(path) },
                                                  scopes: site.scopes), @ruby_compiler_setup_binding, @ruby_compiler_places, @ruby_compiler_settings,
                          self_object: @ruby_compiler_setup_binding.receiver)
          mark = undo_mark
          begin
            Kinds.played?(walk.setup_argument(test))
          ensure
            undo_to(mark)
          end
        end
      end
    end
  end
end
