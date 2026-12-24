# frozen_string_literal: true

module VBlank
  module RubyCompiler
    # The verbs that go on reading a number setup hands them, every frame, for as long as the game
    # runs: a number on a tiled screen's HUD, a see-through layer's amount. Setup runs as Ruby, so
    # such a verb would be handed the number's value once and show it for ever. So in setup, each
    # argument such a verb goes on reading is walked as game code where the call is written, with
    # setup's locals in hand (Walk#setup_argument): a place the game changes is handed over as the
    # game's number and followed, and a value the game never changes folds to the same constant Ruby
    # gave. What the walk does not build is refused naming the line.
    #
    # A scene class's `initialize` is setup too (Setup#watching_scene_initialize): a line of it is
    # walked as a line of the game block is, with the method's own locals and the scene as `self`.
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

      # The verbs that record a statement, which the game runs once as it starts, and the arguments
      # each asks again on every turn of its own: a loop's `stop_when:`. Setup's value would be
      # asked as it stood before the loop ran.
      STATEMENT_ARGUMENTS = { repeat: %i[stop_when].freeze }.freeze

      # The calls given a setting that names the variable the game goes on reading, each with its
      # settings: a menu row's `showing:`. The variable is handed on whatever number a line before
      # set it to.
      VARIABLE_SETTINGS = { item: %i[showing].freeze }.freeze

      # The verbs that draw where they are written, as the game starts, and the arguments each is
      # given: a place and a size. Ruby hands such a verb the number setup holds, the number the
      # game starts from, unless an earlier statement of setup that plays (a `repeat`) has
      # already changed it. Then the statement reads the game's number where it stands
      # (Setup#arguments_read_again, `only: :written`).
      AFTER_PLAYED_ARGUMENTS = {
        pixel: [0, 1].freeze, fill_rect: [0, 1, 2, 3].freeze, draw_rect_at: [0, 1, 2, 3].freeze
      }.freeze

      # The declarations of the IR that hold a value the console reads every frame (a value operand).
      KEPT_KINDS = %i[object see_through_layer].freeze

      # The builder's lists of what it steps every frame, read when the program is finished
      # (Builder#finalize_animation_steps).
      FRAME_LISTS = %i[@animations @pool_animations].freeze

      # Why a method of RECORDERS reads no number setup hands it again, and the test of TestReadingVerbs that shows it.
      ReadOnce = Data.define(:why, :shown_by)

      # Each method of the builder that records one of KEPT_KINDS or adds to one of FRAME_LISTS, and the verbs of
      # ARGUMENTS a game's number reaches it through, or why none does (ReadOnce).
      RECORDERS = Ractor.make_shareable({
        hud_glyph_object: %i[draw_number draw_text],
        make_layer_transparent: %i[layer],
        mark: %i[mark],
        register_animation: %i[sprite],
        hardware_sprite: ReadOnce.new(why: "A sprite's place is its own variables, which `at:` sets once, as the game starts.",
                                      shown_by: :test_a_sprites_start_reads_the_number_once),
        clip_hardware_sprite: ReadOnce.new(why: "A sprite of clips takes its frames and holds from a file, and `at:` once.",
                                           shown_by: :test_a_sprite_of_clips_reads_its_start_once),
        setup_clip_animation: ReadOnce.new(why: "A sprite of clips takes its frames and holds from a file, and `at:` once.",
                                           shown_by: :test_a_sprite_of_clips_reads_its_start_once),
        setup_pool_art: ReadOnce.new(why: "A pool's place and pose are its own fields, and its pictures are `drawn_as`, written in its Struct.",
                                     shown_by: :test_a_pools_pictures_are_no_verb_setup_calls),
        register_pool_animation: ReadOnce.new(why: "A pool's beat is `drawn_as rate:`, written in its Struct, where no local of setup is.",
                                              shown_by: :test_a_pools_pictures_are_no_verb_setup_calls)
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
                 Prism::WhileNode, Prism::UntilNode, Prism::WhenNode].freeze

      # Where a call of setup is: its tree, the scopes around it innermost first, the modules it is written in, and
      # whether it is inside the block of a verb a walk reads (WALKED).
      Site = Data.define(:call, :scopes, :nesting, :walked)

      module_function

      # The call of +name+ at +location+ (a Thread::Backtrace::Location) in a game's file, written
      # in +setup+ (a Source::Found, the game block and the file it is in) or a block inside it, or
      # nil where the line holds none.
      def site(location, name, setup)
        return nil unless File.expand_path(location.path) == File.expand_path(setup.file)

        found = calls_at(location, name).select { |each| own_call?(each.call) && in_setup?(each.scopes, setup.node) }
        found = sites_starting_at_column(found, location) if found.size > 1
        raise Refused.at(place_of(location), "Two calls of `#{name}` on one line", why: "The compiler cannot tell the two apart.", fix: "To fix this, write each call on a line of its own.") if found.size > 1

        found.first
      end

      # Of +found+, the Sites on one line, those that start where the call at +location+ does.
      # A Ruby that gives a backtrace its column (Thread::Backtrace::Location#source_range)
      # tells two calls on a line apart; one that gives the line alone leaves them all.
      def sites_starting_at_column(found, location)
        return found unless location.respond_to?(:source_range)

        at = location.source_range
        same = found.select do |each|
          each.call.location.start_column == at.start_column && each.call.location.start_line == at.start_line
        end
        same.empty? ? found : same
      end

      # Each Site of a call of +name+ on the line of +location+. A build asks this for each call of
      # a verb, so the pass over the file that finds every call of +name+ is made once, and its
      # Sites kept by line until the build ends.
      def calls_at(location, name)
        tree = program(location.path)
        by_line = Source.remembered_by_name(:calls_by_line, tree, name) { calls_by_line(tree, name) }
        by_line.fetch(location.lineno, NO_SITES)
      end

      NO_SITES = [].freeze

      # Each Site of a call of +name+ in +tree+, by the line the call starts on.
      def calls_by_line(tree, name)
        found = []
        collect_calls(tree, name, found)
        found.group_by { |site| site.call.location.start_line }.each_value(&:freeze).freeze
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

      # The node kinds of a value written out, and a constant, which the game cannot change.
      LITERALS = [Prism::IntegerNode, Prism::FloatNode, Prism::StringNode, Prism::SymbolNode, Prism::NilNode, Prism::TrueNode,
                  Prism::FalseNode, Prism::ArrayNode, Prism::ConstantReadNode, Prism::ConstantPathNode].freeze

      def literal?(node) = LITERALS.any? { |kind| node.is_a?(kind) } && node.compact_child_nodes.all? { |child| literal?(child) }

      def place_of(location) = "#{File.basename(location.path)}:#{location.lineno}"

      # The tests around each call of a verb of KEEP_TESTS_AROUND in +setup+'s tree, a game block,
      # each [call, test]: outside the blocks a walk reads. A test that leaves early (`return if`,
      # `next unless`) is around each line after it.
      def tested_calls(setup)
        tested(setup.body) { |node| node.is_a?(Prism::CallNode) && own_call?(node) && KEEP_TESTS_AROUND.include?(node.name) }
      end

      # #tested_calls of the nodes under +body+ that the block picks.
      def tested(body, &picked)
        found = []
        collect_tested(body, [], found, picked)
        found
      end

      def collect_tested(node, tests, found, picked)
        tests.each { |test| found << [node, test] } if picked.call(node)
        return if node.is_a?(Prism::CallNode) && own_call?(node) && WALKED.include?(node.name)
        return collect_tested_in_order(node.body, tests, found, picked) if node.is_a?(Prism::StatementsNode)

        picking = testing?(node) ? tests_of(node) : []
        node.compact_child_nodes.each do |child|
          collect_tested(child, picking.any? { |test| test.equal?(child) } ? tests : [*tests, *picking], found, picked)
        end
      end

      # #collect_tested of +statements+, one after the other: each is also under the tests an earlier
      # one leaves on.
      def collect_tested_in_order(statements, tests, found, picked)
        statements.each do |statement|
          collect_tested(statement, tests, found, picked)
          tests = [*tests, *leaving_tests(statement)]
        end
      end

      def testing?(node) = TESTING.any? { |kind| node.is_a?(kind) }

      # The tests that pick whether +node+, a statement, leaves the list of statements it is in, by
      # `return`, or by `next` or `break` where +local+: in a block or a loop of its own those two
      # leave only that.
      def leaving_tests(node, around = [], local: true)
        case node
        when Prism::ReturnNode then around
        when Prism::NextNode, Prism::BreakNode then local ? around : []
        when Prism::DefNode then []
        else
          local &&= OWN_NEXT.none? { |kind| node.is_a?(kind) }
          picking = testing?(node) ? tests_of(node) : []
          node.compact_child_nodes.flat_map do |child|
            leaving_tests(child, picking.any? { |test| test.equal?(child) } ? around : [*around, *picking], local: local)
          end
        end
      end

      # The nodes a `next` or a `break` inside leaves no further than.
      OWN_NEXT = [Prism::BlockNode, Prism::LambdaNode, Prism::WhileNode, Prism::UntilNode, Prism::ForNode].freeze

      # The parts of +node+, one of TESTING, that pick whether the rest runs: a `when`'s tests, where a `case` names
      # nothing to test.
      def tests_of(node)
        return node.conditions if node.is_a?(Prism::WhenNode)

        [node.respond_to?(:predicate) ? node.predicate : node.left].compact
      end

      def own_call?(node) = node.receiver.nil? || node.receiver.is_a?(Prism::SelfNode)

      def same_node?(one, other) = one.class == other.class && one.location.start_offset == other.location.start_offset

      # The game's file +path+ parsed, once per file and Ractor, and again where it changed.
      def program(path)
        files = (Ractor.current[:ruby_compiler_reading_files] ||= {})
        changed = Source.changed_at(path)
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

      def collect_calls(node, name, found)
        collect(node, [], [], false, found) { |each| each.is_a?(Prism::CallNode) && each.name == name }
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
      # One handed on by `*` or `&`, which the tree does not show, is refused at +place+, and so
      # is a `**`, except where +splats+: then a keyword the verb reads also has each `**` of the
      # call that may hand it on, its node, all in the order written, the later winning.
      def read_arguments(name, call, place, splats: false)
        written = call.arguments&.arguments || []
        if written.any? { |node| [Prism::SplatNode, Prism::ForwardingArgumentsNode].any? { |kind| node.is_a?(kind) } }
          raise Refused.at(place, "`#{name}` given its arguments by `*`", why: "The compiler reads each argument where it is written.", fix: "To fix this, write each argument out.")
        end

        keywords = written.last.is_a?(Prism::KeywordHashNode) ? written.last.elements : []
        refuse_splatted_keywords!(name, place) unless keywords.all? { |pair| keyword_readable?(pair, splats) }

        positional = keywords.empty? ? written : written[0...-1]
        (ARGUMENTS[name] || STATEMENT_ARGUMENTS[name] || AFTER_PLAYED_ARGUMENTS.fetch(name)).flat_map do |what|
          next positional[what] ? [[what, positional[what]]] : [] if what.is_a?(Integer)

          keyword_nodes(keywords, what).map { |node| [what, node] }
        end
      end

      # Is +pair+, a part of a call's keywords, one the compiler can read: a keyword written out,
      # or, where +splats+, a `**` that names what it hands on (a `**` alone is what the method
      # around was given).
      def keyword_readable?(pair, splats)
        return splats && !pair.value.nil? if pair.is_a?(Prism::AssocSplatNode)

        pair.key.is_a?(Prism::SymbolNode)
      end

      # The nodes of +keywords+ that may hand on the keyword +what+, in the order written: its
      # value written out, and each `**`.
      def keyword_nodes(keywords, what)
        keywords.filter_map do |pair|
          next pair if pair.is_a?(Prism::AssocSplatNode)

          pair.value if pair.key.unescaped.to_sym == what
        end
      end

      def refuse_splatted_keywords!(name, place)
        raise Refused.at(place, "`#{name}` given its keywords by `**`", why: "The compiler reads each argument where it is written.", fix: "To fix this, write each keyword out.")
      end

      # [depth, name] where +node+ reads a local, else nil. `it` is one, of the block it is written
      # in, as a name between the bars is.
      def local_read(node)
        case node
        when Prism::LocalVariableReadNode then [node.depth, node.name]
        when Prism::ItLocalVariableReadNode then [0, :it]
        end
      end

      # The names a block takes with no bars written, `it` or `_1` and up, from its +parameters+.
      # Empty for any other block.
      def implicit_names(parameters)
        case parameters
        when Prism::ItParametersNode then [:it]
        when Prism::NumberedParametersNode then (1..parameters.maximum).map { |at| :"_#{at}" }
        else []
        end
      end

      # The locals +node+ reads at each depth, each [depth, name].
      def locals_read(node, found = [])
        read = local_read(node)
        found << read if read
        node.compact_child_nodes.each { |child| locals_read(child, found) }
        found
      end

      # The call whose block is +block+, a block of the game's file +path+: a block in setup is always handed to a call.
      def owner_call(path, block)
        found = []
        collect(program(path), [], [], false, found) { |node| node.is_a?(Prism::CallNode) && !node.block.nil? && same_node?(node.block, block) }
        found.first.call
      end

      # The calls that, given no block, hand back an Enumerator over their receiver, so a block
      # called on one is handed what the receiver holds, or a count.
      ENUMERATING = %i[each each_with_index each_with_object each_slice each_cons reverse_each map collect flat_map times upto step with_index].freeze

      # The values +node+ goes over, where it is a call that hands back an Enumerator
      # (ENUMERATING): its receiver and arguments. Nil for any other node, and for one handed
      # arguments by `*`, `**` or `&`.
      def enumerated_parts(node)
        return nil unless node.is_a?(Prism::CallNode) && node.receiver && node.block.nil? && ENUMERATING.include?(node.name)

        arguments = node.arguments&.arguments || []
        spread = [Prism::SplatNode, Prism::KeywordHashNode, Prism::ForwardingArgumentsNode]
        return nil if arguments.any? { |argument| spread.any? { |kind| argument.is_a?(kind) } }

        [node.receiver, *arguments]
      end

      # The parameters of the `def` +initialize+ whose values +node+, a line of it, reads: read
      # as they are, or through an instance variable a line of it sets to one (`@n = n`).
      def params_read(node, initialize)
        return [] unless initialize.is_a?(Prism::DefNode) && initialize.parameters

        params = param_names(initialize)
        locals = locals_read(node).map { |_depth, local| local }
        fields = SetupWatch.reads_of(node).fields
        (locals + fields.filter_map { |field| field_set_from(initialize, field) }) & params
      end

      def param_names(initialize)
        list = initialize.parameters
        [*list.requireds, *list.optionals, *list.keywords].filter_map { |param| param.name if param.respond_to?(:name) }
      end

      # The local that a line of +initialize+ sets the instance variable +field+ to, or nil.
      def field_set_from(initialize, field)
        found = nil
        each_in_scopes(initialize, []) do |node, _scopes|
          found ||= node.value.name if node.is_a?(Prism::InstanceVariableWriteNode) && node.name == field && node.value.is_a?(Prism::LocalVariableReadNode)
        end
        found
      end

      # The node that the `scene` line +call+ hands the parameter +name+ of +initialize+, or nil:
      # by keyword, or by position after the class.
      def argument_for_param(call, initialize, name)
        given = call.arguments&.arguments || []
        keywords = given.last.is_a?(Prism::KeywordHashNode) ? given.last.elements : []
        list = initialize.parameters
        unless list.keywords.any? { |param| param.name == name }
          at = [*list.requireds, *list.optionals].index { |param| param.respond_to?(:name) && param.name == name }
          return at && (keywords.empty? ? given : given[0...-1])[at + 1]
        end

        value = keywords.grep(Prism::AssocNode).find { |pair| pair.key.is_a?(Prism::SymbolNode) && pair.key.unescaped.to_sym == name }&.value
        value.is_a?(Prism::ImplicitNode) ? value.value : value
      end

      # Is +call+ Ruby's own `Array.new`, written inside the modules +nesting+ (innermost first)?
      # A subclass of Array, or a constant of the game's own named Array, is not. Neither is a
      # path that starts at a local or a call, which is not looked up.
      def array_new?(call, nesting)
        receiver = call.receiver
        return false unless call.name == :new && constants_alone?(receiver)

        RefusalRewrite.resolve_constant(receiver.slice, nesting, Object).equal?(::Array)
      end

      # Is +node+ a path of constants alone (`Array`, `::Array`, `Own::Array`)?
      def constants_alone?(node)
        return true if node.is_a?(Prism::ConstantReadNode)

        node.is_a?(Prism::ConstantPathNode) && (node.parent.nil? || constants_alone?(node.parent))
      end

      # Is +node+ a value made of its parts and nothing else: an Array, a Range, or Ruby's
      # operators on numbers?
      def made_of_parts?(node)
        return CoreEffects::NUMBER_OPERATORS.include?(node.name) && node.block.nil? if node.is_a?(Prism::CallNode)

        PARTS_HOLDERS.any? { |kind| node.is_a?(kind) }
      end

      PARTS_HOLDERS = [Prism::ArrayNode, Prism::RangeNode, Prism::SplatNode, Prism::ParenthesesNode, Prism::StatementsNode,
                       Prism::ArgumentsNode, Prism::KeywordHashNode, Prism::AssocNode].freeze

      # The node kinds a plain working-out holds besides calls and locals.
      PLAIN_PARTS = [*LITERALS, Prism::ArgumentsNode, Prism::ParenthesesNode, Prism::StatementsNode].freeze

      # Does +node+ read nothing but locals and values written out, joined by Ruby's operators on numbers?
      def plain_working_out?(node)
        plain = case node
                when Prism::CallNode then CoreEffects::NUMBER_OPERATORS.include?(node.name) && node.block.nil?
                when Prism::LocalVariableReadNode, Prism::ItLocalVariableReadNode then true
                else PLAIN_PARTS.any? { |kind| node.is_a?(kind) }
                end
        plain && node.compact_child_nodes.all? { |child| plain_working_out?(child) }
      end

      # Each node under +node+, with the scopes around it innermost first, +scopes+ being those
      # around +node+'s own lines.
      def each_in_scopes(node, scopes, &block)
        node.compact_child_nodes.each do |child|
          block.call(child, scopes)
          each_in_scopes(child, Source::SCOPES.any? { |kind| child.is_a?(kind) } ? [child, *scopes] : scopes, &block)
        end
      end

      # Every node under +node+ that sets a local.
      def written_locals(node, found = [])
        found << node if node.class.name.start_with?("Prism::LocalVariable") && !node.is_a?(Prism::LocalVariableReadNode)
        node.compact_child_nodes.each { |child| written_locals(child, found) }
        found
      end

      # Is +given+ a value the game never changes: a known one, or a fraction written out?
      def constant_value?(given) = known_value?(given) || given.is_a?(Float)

      # Is +given+, what a walk gave, a value with nothing the game works out in it?
      def known_value?(given)
        case given
        when Integer, String, Symbol, true, false, nil then true
        when Range then known_value?(given.begin) && known_value?(given.end)
        when Array then given.all? { |item| known_value?(item) }
        else false
        end
      end

      # The builder of a game on the compiler, as setup calls a verb of ARGUMENTS: each argument the verb goes on
      # reading walked as game code. Mixed into PerFrameVerbs, which hands each such verb its arguments.
      module Setup
        include SetupWordTests

        private

        # +given+ and +settings+, the arguments setup handed the verb +name+ from +location+, with each one the verb
        # goes on reading walked as game code, as [given, settings], or nil where the call is anything else's and left
        # as it is: a walk's, VBlank's own, or a method's, which #check_method_frame asks about once the verb is done.
        # With +only+ (:written or :played, #reads_played_local?), only an argument that reads
        # such a local is walked, and a call that is no line of setup's own is left as it is.
        def arguments_read_again(name, given, settings, location, only: nil)
          return nil unless @ruby_compiler_in_setup && read_again?(name)

          location = line_that_asked(location)
          return nil if location.path.start_with?(VBlank::LIBRARY_FOLDER)

          # A line of game code that a once runs while building is setup code of the once's (Once#run_as_setup).
          return nil if ReadingVerbs.calls_at(location, name).any?(&:walked)

          frame = scene_initialize_frame(location)
          setup = frame ? frame.found : Source.tree_of(@ruby_compiler_setup)
          site = ReadingVerbs.site(location, name, setup)
          unless site
            written = only || ReadingVerbs.written_out?(location, name)
            @ruby_compiler_method_frame = [name, location] unless written
            return nil
          end

          # Setup's locals are where the paths to its parts start, as a game block's are (Places#note_root).
          @ruby_compiler_places.note_root(@ruby_compiler_setup_binding)
          if frame
            @ruby_compiler_places.note_block_self(frame.binding.receiver)
            # A Struct this `initialize` made is the scene's (Places#made_by?), and the line asks
            # now.
            InitializeWatch.current.note_open_structs
          end
          reading_locals_of(frame) do
            setup_arguments(name, site, location, given.dup, settings.dup, setup.node, only: only)
          end
        end

        # +location+, or where it is the line of Scene#method_missing that hands a verb asked of a scene on to
        # the game, the line that asked.
        def line_that_asked(location)
          forwarder = DSL::Scene.instance_method(:method_missing).source_location.first
          return location unless location.path == forwarder

          caller_locations.drop_while { |each| each.path != forwarder }.find { |each| each.path != forwarder }
        end

        # An `initialize` of a scene class: its tree (Source::Found), the Binding of its frame, and
        # once it has run, whether the screen it left is a tiled one.
        SceneFrame = Data.define(:found, :binding, :tiled)

        # Runs the block, which makes a scene of +scene_class+, noting each `initialize` of the
        # class that runs in it (SceneFrame), its superclasses' too. A line of one is setup, and
        # reads the locals of its frame. +known+ is given the scene as each one starts.
        def watching_scene_initialize(scene_class, known)
          outer = @ruby_compiler_scene_frames
          frames = @ruby_compiler_scene_frames = []
          traces = written_scene_initializes(scene_class).map do |method|
            found = Source.method_tree(method)
            trace = TracePoint.new(:call) do |point|
              known.call(point.binding.receiver)
              frames << SceneFrame.new(found: found, binding: point.binding, tiled: nil)
            end
            trace.enable(target: method)
            trace
          end
          made = yield
          tiled = Builder::Text::TILE_HARDWARE_MODES.include?(@screen_mode)
          (@ruby_compiler_made_scene_frames ||= []).concat(frames.map { |frame| frame.with(tiled: tiled) })
          made
        ensure
          traces&.each(&:disable)
          @ruby_compiler_scene_frames = outer
        end

        # Each `initialize` of +scene_class+ and its superclasses that is written with `def`.
        def written_scene_initializes(scene_class)
          found = []
          method = scene_class.private_method_defined?(:initialize) && InitializeWatch.written_initialize(scene_class)
          while method && method.owner != DSL::Scene && method.owner != ::BasicObject
            found << method if Source.written_with_def?(method)
            method = InitializeWatch.unwrapped(method.super_method)
          end
          found
        end

        # The SceneFrame whose `def` holds the line +location+, or nil for a line of no scene's
        # `initialize`.
        def scene_initialize_frame(location)
          @ruby_compiler_scene_frames&.find do |frame|
            lines = frame.found.node.location.start_line..frame.found.node.location.end_line
            File.expand_path(location.path) == File.expand_path(frame.found.file) && lines.cover?(location.lineno)
          end
        end

        # Runs the block with the locals of +frame+, a SceneFrame, as the ones an argument reads
        # (#argument_binding): the game block's where it is nil.
        def reading_locals_of(frame)
          outer = @ruby_compiler_argument_binding
          @ruby_compiler_argument_binding = frame&.binding
          yield
        ensure
          @ruby_compiler_argument_binding = outer
        end

        # The Binding that holds the locals the argument being walked reads.
        def argument_binding = @ruby_compiler_argument_binding || @ruby_compiler_setup_binding

        # +given+ and +settings+, with each argument of +name+ at +site+ that the verb goes on reading walked as game code,
        # +setup+ being the game block's node.
        def setup_arguments(name, site, location, given, settings, setup, only: nil)
          place = ReadingVerbs.place_of(location)
          setup_depth = site.scopes.index { |scope| ReadingVerbs.same_node?(scope, setup) }
          walk = setup_walk(site, location.path, argument_binding)
          walked_any = false
          as_ruby_gave = settings.dup
          handed_on = {}.compare_by_identity # What each `**` hands on, walked once however many keywords are read of it
          splats = !STATEMENT_ARGUMENTS.key?(name)
          ReadingVerbs.read_arguments(name, site.call, place, splats: splats).each do |what, node|
            next if only && !reads_played_local?(node, setup_depth, only)

            walked_any = true
            splat = node.is_a?(Prism::AssocSplatNode)
            if ReadingVerbs.locals_read(node).any? { |depth, _local| depth < setup_depth } || SetupWatch.asks_its_frame?(node)
              # Ruby handed the verb no such keyword, so the `**` holds nothing to read again.
              next if splat && !as_ruby_gave.key?(what)

              ReadingVerbs.refuse_splatted_keywords!(name, place) if splat
              refuse_played_block_local!(name, node, site, location.path, setup_depth, place)
              if words?(name, what) && given[what].is_a?(String)
                refuse_unproved_block_words!(node, site, words_source(location.path, setup), setup_depth, place)
              end
              # A keyword walked from a `**` before this one is not the one Ruby handed the verb.
              settings[what] = as_ruby_gave[what] unless what.is_a?(Integer)
              next
            end

            if splat
              keywords = (handed_on[node] ||= setup_argument(walk, node, name, place))
              next unless keywords.key?(what)

              walked = keywords[what]
            else
              walked = setup_argument(walk, node, name, place, test: what == :showing)
            end
            refuse_nil_read_again!(walked, node, name, place) unless STATEMENT_ARGUMENTS.key?(name)
            refuse_words_worked_out!(node, site, words_source(location.path, setup), given[what], place) if words?(name, what) && !Kinds.played?(walked)
            note_constant_argument(name, what, place, location.path, site, node, argument_binding, setup) if ReadingVerbs.constant_value?(walked)
            note_shown_reads(node, name, place)
            what.is_a?(Integer) ? given[what] = walked : settings[what] = walked
          end
          drop_conditions_ruby_made_for(site.call, location.path) if walked_any
          [given, settings]
        end

        # Is +node+ an argument to hand the verb as game code, for +only+? :written, where it reads
        # a local of setup that a statement of setup walked before this line wrote. :played, where
        # it reads a local of the game block itself and none of a block inside setup, which the
        # game may change as it plays.
        def reads_played_local?(node, setup_depth, only)
          reads = ReadingVerbs.locals_read(node)
          return reads.any? { |_depth, local| @ruby_compiler_places.written_local?(local) } if only == :written

          reads.any? && reads.none? { |depth, _local| depth < setup_depth }
        end

        # Ruby worked out each argument of the call +call+ in +file+ before the verb was asked. A
        # test it made on the game's numbers is left over, unused, as the walk made its own. Takes
        # those out of the ones waiting.
        def drop_conditions_ruby_made_for(call, file)
          lines = call.location.start_line..call.location.end_line
          @pending_conditions.reject! do |test|
            path, line = Messages::AuthorSource.path_and_line(test.source)
            line && path == file && lines.cover?(line)
          end
        end

        # A walk of game code at +site+ in +file+, which reads locals through +binding+.
        def setup_walk(site, file, binding)
          Walk.new(self, Source::Found.new(node: site.call, file: file, nesting: site.nesting.filter_map { |path| Source.module_named(path) },
                                           scopes: site.scopes), binding, @ruby_compiler_places, @ruby_compiler_settings, self_object: binding.receiver)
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

        # +node+, an argument of +name+ written at +place+, walked by +walk+.
        def setup_argument(walk, node, name, place, test: false)
          mark = statement_mark
          walked = walk.setup_argument(node, test: test)
          return walked unless recorded_since?(mark)

          raise Refused.at(place, "`#{name}` given a number that the game works out in steps (a test, a loop or a change)",
                           why: "The line reads its number again on each frame, and the steps run one time, where the line is.",
                           fix: "To fix this, work out the number in `game_loop` into a local of setup, and give that local here.")
        end

        # A verb that reads a number again on each frame cannot draw nil, and has no line to stop
        # the game on where the number is nil, as a verb that draws once has.
        def refuse_nil_read_again!(walked, node, name, place)
          given = [walked].flatten
          at = given.index { |each| each.is_a?(Kinds::OrNil) || (each.is_a?(Kinds::Mixed) && each.nilable?) }
          return unless at

          node = node.elements[at] if node.is_a?(Prism::ArrayNode)
          raise Refused.at(place, "`#{name}` given `#{node.slice}`, which can be nil,",
                           why: "The line reads its number again on each frame, and nil is no number.",
                           fix: "To fix this, set a second name in `game_loop`, like `shown = #{node.slice} || 0`, and give `shown` here.")
        end

        # Refuses the words +node+ gives at +site+ unless they are proved fixed (FixedWords): setup
        # made them one time, and words made from a number the game changes show it as it was. An
        # interpolation written on the line itself is walked as game code and follows its numbers,
        # so only the words put into it must be proved.
        def refuse_words_worked_out!(node, site, source, handed, place)
          proved = if node.is_a?(Prism::InterpolatedStringNode)
                     interpolated_words_fixed?(node, site, source)
                   else
                     fixed_words?(node, site, source, handed)
                   end
          return if proved

          raise Refused.at(place, "`draw_text` given words that setup works out",
                           why: "The words can hold a number that the game changes, and the line shows the number as it was.",
                           fix: "To fix this, write the words out as one String. Show a number with `draw_number`.")
        end

        # Where words are read from: the game's +file+, the node of the setup that holds them (the
        # game block, or an `initialize`), and the Binding they are read through.
        WordsSource = Data.define(:file, :setup, :binding) do
          def receiver = binding.receiver
        end

        def words_source(file, setup) = WordsSource.new(file: file, setup: setup, binding: argument_binding)

        # Is +what+ of the verb +name+ the words it shows?
        def words?(name, what) = name == :draw_text && what == 0

        # Is +node+, written at +site+ of +source+, proved to give words that never change, and
        # +held+, what Ruby has there, among them?
        def fixed_words?(node, site, source, held)
          place = FixedWords::Place.new(file: source.file, scopes: site.scopes, nesting: site.nesting,
                                        object_class: object_class_of(source.receiver))
          proof = words_proof(source)
          return false unless proof.fixed?(node, place, held)

          note_setup_words(proof.taken, Source.place(source.file, node))
          true
        end

        def words_proof(source)
          setup = Source.tree_of(@ruby_compiler_setup)
          played = lambda do |klass, name|
            klass == object_class_of(source.receiver) && @ruby_compiler_places.played_field?(source.receiver, name)
          end
          FixedWords.new(game_file: setup.file, game_block: setup.node, game_self: @ruby_compiler_setup_binding.receiver,
                         field_played: played, row_read: ->(node) { walked_value(node, source) })
        end

        # The class whose instance +receiver+ is, or nil for the game itself.
        def object_class_of(receiver) = receiver.is_a?(Builder) ? nil : receiver.class

        # Is each String the interpolation +node+ puts in proved fixed? A number it puts in is
        # walked and followed.
        def interpolated_words_fixed?(node, site, source)
          node.parts.grep(Prism::EmbeddedStatementsNode).all? do |part|
            inner = part.statements&.body&.last
            next true unless inner
            next interpolated_words_fixed?(inner, site, source) if inner.is_a?(Prism::InterpolatedStringNode)

            given = walked_value(inner, source)
            !given.is_a?(String) || fixed_words?(inner, site, source, given)
          end
        end

        # What the walk of +node+, a part of a setup line, gives, or nil where it refuses it.
        def walked_value(node, source)
          mark = undo_mark
          walking_whole { setup_walk(ReadingVerbs.site_of(source.file, node), source.file, source.binding).setup_argument(node) }
        rescue Refused
          nil
        ensure
          undo_to(mark)
        end

        # Refuses +node+, an argument of +name+ at +place+ (in +file+) that reads a local of a block of setup, where the
        # block is a lambda's, or what it is handed or what the argument reads beside the local can change as the game
        # plays. Otherwise Ruby's value is the number, one for each run of the block.
        def refuse_played_block_local!(name, node, site, file, setup_depth, place)
          played = SetupWatch.asks_its_frame?(node, in_block: true) || !ReadingVerbs.plain_working_out?(node)
          played ||= ReadingVerbs.locals_read(node).any? do |depth, local|
            depth >= setup_depth && @ruby_compiler_places.played?(Places.key(file, site.scopes[depth], local))
          end
          played ||= played_block_inputs?(site, file, setup_depth)
          return unless played

          raise_changing_block_local!(name, 0, place)
        end

        def raise_changing_block_local!(name, what, place)
          one = words?(name, what) ? "words" : "number"
          fix = words?(name, what) ? "write one `#{name}` line for each String" : "write a line of its own for each number"
          raise Refused.at(place, "`#{name}` given a local of a block inside setup, where the #{one} can change as the game plays,",
                           why: "The line reads its #{one} again on each frame, and the block hands it the #{one} one time.",
                           fix: "To fix this, #{fix}, outside the block.")
        end

        # Refuses the words +node+ gives in a block of setup unless they are proved fixed: a local
        # of the block, set only by the block's own lines from fixed values
        # (#block_local_words_fixed?), where every list the blocks around it go over holds no
        # words, or words proved fixed (#fixed_words?).
        def refuse_unproved_block_words!(node, site, source, setup_depth, place)
          depth, = ReadingVerbs.local_read(node)
          proved = !depth.nil? && depth < setup_depth && block_words_fixed?(node, site, source, setup_depth)
          raise_changing_block_local!(:draw_text, 0, place) unless proved
        end

        def block_words_fixed?(node, site, source, setup_depth)
          calls = (0...setup_depth).map { |at| block_call(site, source.file, at) }
          depth, name = ReadingVerbs.local_read(node)
          return false unless calls.all? && block_local_words_fixed?(depth, name, site, source, calls)

          calls.each_with_index.all? do |block_call, at|
            block_call.inputs.all? { |input| input_words_fixed?(input, block_call.site, source, calls.drop(at + 1)) }
          end
        rescue Stopped
          false
        end

        # Is what a block of setup is handed, +input+ at +site+, proved to hold no word that
        # changes? +calls+ is the BlockCall of each block around +site+: a local of one of those
        # blocks (`rows.each { |row| row.each ... }`) is in no frame, so it is proved where written.
        def input_words_fixed?(input, site, source, calls)
          return made_fixed?(input, site, source, calls) if ReadingVerbs.locals_read(input).any? { |depth, _name| depth < calls.size }

          given = walked_value(input, source)
          FixedWords.strings_held(given).empty? || fixed_words?(input, site, source, given)
        end

        # Is each line that sets the block local +name+, +depth+ scopes out from +site+, a line of
        # the block's own, run each time, that gives it words from fixed values, and does no line
        # add to it? A parameter with no such line is what the block's call hands it, which is asked
        # at that call. +calls+ is the BlockCall of each block around +site+, innermost first.
        def block_local_words_fixed?(depth, name, site, source, calls)
          scope = site.scopes[depth]
          return false if FixedWords.writes_into?(scope, name)

          own = scope.body.is_a?(Prism::StatementsNode) ? scope.body.body : []
          # A value the block's own line sets is written in that block.
          around = site.with(scopes: site.scopes.drop(depth))
          ReadingVerbs.written_locals(scope).select { |write| write.name == name }.all? do |write|
            own.any? { |line| line.equal?(write) } && write.respond_to?(:value) && made_fixed?(write.value, around, source, calls.drop(depth))
          end
        end

        # Is +node+, a value a line of the block around +site+ sets, made from words written out and
        # fixed numbers?
        def made_fixed?(node, site, source, calls)
          case node
          when Prism::StringNode then true
          when Prism::InterpolatedStringNode
            node.parts.grep(Prism::EmbeddedStatementsNode).all? do |part|
              inner = part.statements&.body&.last
              !inner || made_fixed?(inner, site, source, calls)
            end
          else
            block_locals = ReadingVerbs.locals_read(node).select { |depth, _name| depth < calls.size }
            inside = calls.first.with(at: -1, site: site)
            return fixed_words?(node, site, source, walked_value(node, source)) || number_fixed?(node, inside, source, calls.size) if block_locals.empty?

            block_locals.all? { |depth, name| block_local_words_fixed?(depth, name, site, source, calls) } &&
              fixed_input?(inside, source.file, node, calls.size)
          end
        end

        # Is +node+ sure to give no words and no number the game changes?
        def number_fixed?(node, inside, source, setup_depth)
          fixed_input?(inside, source.file, node, setup_depth) && FixedWords.strings_held(walked_value(node, source)).empty?
        end

        # The call the block +at+ scopes out from +site+ is handed to (+call+), where it is written
        # (+site+), and the values it goes over (+inputs+).
        BlockCall = Data.define(:at, :call, :site, :inputs)

        # Can what a block around +site+ is handed change as the game plays: a lambda's, or one
        # handed a value the game works out?
        #
        # `Array.new` hands its block the count's own numbers, whatever the constant is, and an
        # Enumerator hands on what it goes over, so neither is a value the game works out. They
        # are passed over only where no value of any block around reads a number the game changes
        # (#passed_over_inputs?), which is asked only there.
        def played_block_inputs?(site, file, setup_depth)
          calls = (0...setup_depth).map { |at| block_call(site, file, at) }
          return true unless calls.all?

          first = nil
          calls.any? do |block_call|
            input = block_call.inputs.find { |each| changing_input?(block_call, file, each, setup_depth) }
            first = [block_call, input] if input
          end
          return false unless first

          !(passed_over?(*first) && passed_over_inputs?(site, file, calls, setup_depth))
        end

        # Is every value the blocks of +calls+ go over sure to read no number the game changes?
        def passed_over_inputs?(site, file, calls, setup_depth)
          calls.all? do |block_call|
            inputs = block_call.inputs.reject { |input| array_constant?(block_call, input) }
            inputs.all? { |input| fixed_input?(block_call, file, input, setup_depth) }
          end
        rescue Stopped
          false
        end

        # The call of the block +at+ scopes out from +site+, or nil for a lambda.
        def block_call(site, file, at)
          block = site.scopes[at]
          call = block.is_a?(Prism::BlockNode) && ReadingVerbs.owner_call(file, block)
          return nil unless call

          # The call is written in the scope around the block.
          outer = site.with(call: call, scopes: site.scopes.drop(at + 1))
          BlockCall.new(at: at, call: call, site: outer, inputs: [call.receiver, *call.arguments&.arguments].compact)
        end

        # Can +input+, a value +block_call+ goes over, change as the game plays, as far as the
        # outer blocks' locals and the walk of the input say?
        def changing_input?(block_call, file, input, setup_depth)
          if ReadingVerbs.locals_read(input).any? { |depth, _local| depth + block_call.at + 1 < setup_depth }
            !ReadingVerbs.plain_working_out?(input)
          else
            played_input?(block_call.site, file, input) || changed_scene_array?(block_call, file, input)
          end
        end

        # Is +input+, read in a scene's `initialize`, an Array whose items the game changes? Its
        # walk gives the Array itself, so this asks the places, by a path from the scene
        # (Places#fix_paths).
        def changed_scene_array?(block_call, file, input)
          binding = argument_binding
          return false unless binding.receiver.is_a?(DSL::Scene)

          @ruby_compiler_places.fix_paths([binding.receiver])
          mark = undo_mark
          begin
            given = walking_whole { setup_walk(block_call.site, file, binding).setup_argument(input) }
            given.is_a?(Array) && @ruby_compiler_places.changed_array?(given)
          rescue Refused
            true
          ensure
            undo_to(mark)
          end
        end

        # Is +input+ the `Array` of an `Array.new`, or an Enumerator to look through?
        def passed_over?(block_call, input) = array_constant?(block_call, input) || !ReadingVerbs.enumerated_parts(input).nil?

        def array_constant?(block_call, input)
          nesting = block_call.site.nesting.filter_map { |path| Source.module_named(path) }
          input.equal?(block_call.call.receiver) && ReadingVerbs.array_new?(block_call.call, nesting)
        end

        # Is +node+, a value of +block_call+ or a part of one, sure to read no number the game
        # changes? A part it cannot tell of is not. +seen+ holds the block locals already asked.
        def fixed_input?(block_call, file, node, setup_depth, seen = [])
          parts = ReadingVerbs.enumerated_parts(node)
          parts ||= node.compact_child_nodes if ReadingVerbs.made_of_parts?(node)
          return parts.all? { |part| fixed_input?(block_call, file, part, setup_depth, seen) } if parts
          # A constant can hold an Array the game changes, so the walk is asked of it.
          return true if ReadingVerbs.literal?(node) && !ReadingVerbs.constants_alone?(node)
          return fixed_block_local?(block_call, file, node, setup_depth, seen) if block_local?(block_call, node, setup_depth)
          return false if ReadingVerbs.locals_read(node).any? { |depth, _local| depth + block_call.at + 1 < setup_depth }

          !SetupWatch.asks_its_frame?(node, in_block: true) && !played_input?(block_call.site, file, node)
        end

        def block_local?(block_call, node, setup_depth)
          depth, = ReadingVerbs.local_read(node)
          !depth.nil? && depth + block_call.at + 1 < setup_depth
        end

        # Is the block local +node+ reads fixed: each line that sets it a line of the block's own,
        # run each time (not under a test or in a loop), of a fixed value? A parameter with no
        # such line is what the block's call hands it, which is asked at that call.
        def fixed_block_local?(block_call, file, node, setup_depth, seen)
          depth, name = ReadingVerbs.local_read(node)
          level = block_call.at + 1 + depth
          return true if seen.include?([level, name])

          seen += [[level, name]]
          scope = block_call.site.scopes[depth]
          writes = ReadingVerbs.written_locals(scope).select { |write| write.name == name }
          own = scope.body.is_a?(Prism::StatementsNode) ? scope.body.body : []
          # A value the block's own line sets is written in that block.
          inside = block_call.with(at: level - 1, site: block_call.site.with(scopes: block_call.site.scopes.drop(depth)))
          writes.all? do |write|
            own.any? { |line| line.equal?(write) } && write.respond_to?(:value) && fixed_input?(inside, file, write.value, setup_depth, seen)
          end
        end

        # Does the walk of +input+, written at +site+, whose locals +binding+ holds, give a value the game works out, or
        # work it out in steps?
        def played_input?(site, file, input, binding = argument_binding)
          mark = undo_mark
          given = walking_whole { setup_walk(site, file, binding).setup_argument(input) }
          recorded_since?(mark.statements) || !ReadingVerbs.known_value?(given)
        rescue Refused
          true
        ensure
          undo_to(mark)
        end

        # What an argument a verb of ARGUMENTS was handed read as setup left it, noted where the verb took it: each local
        # and field of `self` it names with what it held, and every object those and the constants it names reach, as
        # they were (Places#reach).
        ShownReads = Data.define(:name, :place, :binding, :locals, :fields, :reached)

        # Notes what +node+, an argument of +name+ at +place+, reads (ShownReads), for #refuse_changed_shown_arguments!.
        # The walk refused a call that reaches places by a name given as a value (Walk::REFLECTION), so its tree names
        # each place it starts from.
        def note_shown_reads(node, name, place)
          reads = SetupWatch.reads_of(node)
          binding = argument_binding
          locals = reads.locals.filter_map { |local| [local, binding.local_variable_get(local)] if binding.local_variable_defined?(local) }
          fields = reads.fields.map { |field| [field, Places.field_start(binding.receiver, field)] }
          roots = [*locals, *fields].map { |named, held| [held, [named]] }
          roots.concat(reads.looked_up.filter_map { |written| SetupWatch.looked_up_root(binding, written) })
          @ruby_compiler_places.fix_paths(roots.map(&:first)) if binding.receiver.is_a?(DSL::Scene)
          @ruby_compiler_shown_arguments << ShownReads.new(name: name, place: place, binding: binding, locals: locals, fields: fields, reached: @ruby_compiler_places.reach(roots))
        end

        # An argument a verb of ARGUMENTS was given as a value the game never changes, as far as its
        # walk could tell there: which one it is (+what+), the call's +site+ in +file+, the
        # argument's +node+, a `**` for one handed on, and the Binding it reads locals through.
        # +setup+ is the node of the setup the call is a line of (the game block, or an
        # `initialize`), nil for a method's call.
        ConstantArgument = Data.define(:name, :what, :place, :file, :site, :node, :binding, :setup)

        def note_constant_argument(name, what, place, file, site, node, binding, setup = nil)
          (@ruby_compiler_constant_arguments ||= []) <<
            ConstantArgument.new(name: name, what: what, place: place, file: file, site: site, node: node, binding: binding, setup: setup)
        end

        # A `scene` line that made +scene+, at +location+ in the game's file.
        SceneLine = Data.define(:scene, :location)

        def note_scene_line(scene, location) = location && (@ruby_compiler_scene_lines ||= []) << SceneLine.new(scene: scene, location: location)

        # Each number a `scene` line hands on from a local the game changes, which the scene shows
        # from `initialize`: the line's scene keeps the number it was handed, as Ruby does, and
        # its HUD stays as it starts (IR::Guardrails::Checks::ChangingNumberHandedOn).
        def scene_numbers_handed_on
          (@ruby_compiler_scene_lines || []).flat_map do |line|
            shown = (@ruby_compiler_constant_arguments || []).select { |argument| argument.setup && argument.binding.receiver.equal?(line.scene) }
            shown.empty? ? [] : numbers_handed_to_shown(line, shown)
          end.uniq
        end

        def numbers_handed_to_shown(line, shown)
          setup = Source.tree_of(@ruby_compiler_setup)
          site = ReadingVerbs.site(line.location, :scene, setup)
          return [] unless site

          setup_depth = site.scopes.index { |scope| ReadingVerbs.same_node?(scope, setup.node) }
          read = shown.flat_map { |argument| ReadingVerbs.params_read(argument.node, argument.setup).map { |param| [argument.setup, param] } }
          read.uniq { |_initialize, param| param }.filter_map do |initialize, param|
            handed = ReadingVerbs.argument_for_param(site.call, initialize, param)
            next unless handed.is_a?(Prism::LocalVariableReadNode) && handed.depth >= setup_depth
            next unless @ruby_compiler_places.played?(Places.key(setup.file, site.scopes[handed.depth], handed.name))

            value = @ruby_compiler_setup_binding.local_variable_get(handed.name)
            next unless value.is_a?(Integer) || value.is_a?(Float)

            ChangingNumbers::HandedOn.new(place: ReadingVerbs.place_of(line.location), written: handed.name.to_s, value: value, made: "scene")
          end
        end

        public

        # Refuses each argument that was taken as a value the game never changes (ConstantArgument),
        # where a walk of it now, with each place the game changes known and reached, gives a number
        # the game works out. An object that shows its own number while its scene has no hold of
        # it yet is one. Asked once the build is settled (RubyCompiler.next_build).
        def refuse_constant_arguments_now_played!
          @ruby_compiler_constant_arguments&.each do |argument|
            next unless walked_as_played?(argument)

            thing, one = words?(argument.name, argument.what) ? %w[words words] : ["a number", "number"]
            raise Refused.at(argument.place, "`#{argument.name}` given #{thing} that the game changes, where the compiler cannot follow it,",
                             why: "The line would show the #{one} as it is when the game is built.",
                             fix: "To fix this, first keep what the line reads in the scene or a local of setup. " \
                                  "Then write the line.")
          end
        end

        private

        def walked_as_played?(argument)
          mark = undo_mark
          given = walking_whole { setup_walk(argument.site, argument.file, argument.binding).setup_argument(argument.node) }
          given = given[argument.what] if argument.node.is_a?(Prism::AssocSplatNode)
          !ReadingVerbs.constant_value?(given)
        rescue Refused
          false
        ensure
          undo_to(mark)
        end

        # Refuses each argument a verb of ARGUMENTS read that setup changed after: the verb took the number as it was
        # then, and the game starts from what setup left. What it read is compared with what is there now, and nothing
        # of the argument runs again.
        def refuse_changed_shown_arguments!
          @ruby_compiler_shown_arguments.each do |shown|
            binding = shown.binding
            changed = shown.locals.reject { |local, held| same_setup_number?(local, binding.local_variable_get(local), held) } +
                      shown.fields.reject { |field, held| Places.field_start(binding.receiver, field).equal?(held) }
            next if changed.empty? && @ruby_compiler_places.changed_part(shown.reached).nil?

            raise changed_later_refusal(shown, changed)
          end
        end

        # The refusal of +shown+, where +changed+ is each name that setup set again, with what it
        # held. With none, something it names was changed where it is, as `upcase!` changes words.
        def changed_later_refusal(shown, changed)
          held = changed.empty? ? [*shown.locals, *shown.fields] : changed
          if shown.name == :draw_text && held.any? { |_name, each| FixedWords.strings_held(each).any? }
            return Refused.at(shown.place, "`draw_text` given words that setup changes on a later line",
                              why: "The line shows the words as they are here, and the game starts from what setup leaves.",
                              fix: "To fix this, change the words before this line.")
          end

          Refused.at(shown.place, "`#{shown.name}` given a number that setup changes on a later line",
                     why: "The line shows the number as it is here, and the game starts from what setup leaves.",
                     fix: "To fix this, give the number its first value before this line.")
        end

        # Refuses a verb of KEEP_TESTS_AROUND written under a test in setup that reads a place the
        # game changes: in the game block, and in the `initialize` of a scene class. Today's front
        # end shows it while the test holds, and Ruby decides the test once, while building.
        def refuse_tested_shows!
          if Builder::Text::TILE_HARDWARE_MODES.include?(@screen_mode)
            refuse_tested_shows_in(Source.tree_of(@ruby_compiler_setup), where: "above `game_loop`",
                                   why: "Setup runs one time", fix: "write the line and the test in a `scene`")
          end
          @ruby_compiler_made_scene_frames&.each do |frame|
            next unless frame.tiled

            reading_locals_of(frame) do
              refuse_tested_shows_in(frame.found, where: "in `initialize`", why: "`initialize` runs one time",
                                                  fix: "write the line and the test in `update`")
            end
          end
        end

        def refuse_tested_shows_in(setup, where:, why:, fix:)
          ReadingVerbs.tested_calls(setup.node).each do |call, test|
            next unless played_test?(setup, test)

            raise Refused.at(Source.place(setup.file, call), "`#{call.name}` under a test of a number that the game changes, #{where},",
                             why: "#{why}, so the test picks one time if the line shows.", fix: "To fix this, #{fix}.")
          end
        end

        # Does +test+, written in +setup+ (Source::Found), read a place the game changes?
        def played_test?(setup, test)
          site = ReadingVerbs.site_of(setup.file, test)
          setup_depth = site.scopes.index { |scope| ReadingVerbs.same_node?(scope, setup.node) }
          reads = ReadingVerbs.locals_read(test)
          # A local of a block inside setup is none of the game's places, and has no binding
          # here: the places of the others say, and the test asked part by part (SetupWordTests).
          if reads.any? { |depth, _local| depth < setup_depth }
            played = reads.any? { |depth, local| depth >= setup_depth && @ruby_compiler_places.played?(Places.key(setup.file, site.scopes[depth], local)) }
            return played || test_reads_game?(setup, test, shown: true)
          end

          !always_true?(site, setup.file, test) && played_input?(site, setup.file, test)
        end

        # Is +test+ a local of setup holding an object, which the game never gives another value?
        def always_true?(site, file, test)
          return false unless test.is_a?(Prism::LocalVariableReadNode)
          return false if @ruby_compiler_places.played?(Places.key(file, site.scopes[test.depth], test.name))

          held = argument_binding.local_variable_get(test.name)
          held != nil && held != false && held != true && !held.is_a?(Numeric) && !held.is_a?(DSL::Value)
        end

        # Once a verb of ARGUMENTS called from a method that setup calls is done (#arguments_read_again), asks of the
        # method's own next line, where its locals and `self` are in hand, whether the number can change as the game
        # plays, and refuses it where it can. A local of the method may hold what its caller handed it, so it can.
        def check_method_frame
          name, location = @ruby_compiler_method_frame
          return unless name

          @ruby_compiler_method_frame = nil
          trace = nil
          trace = TracePoint.new(:line, :return, :b_return) do |point|
            next unless point.path == location.path

            trace.disable
            refuse_played_in_method!(name, location, point.binding)
          end
          trace.enable(target_thread: Thread.current)
        end

        # What Ruby hands a method as a copy: a number, a flag, nil, a Symbol or text. Which place it was read from is
        # lost on the way, so a local of the method holding one may hold a number the game changes.
        HANDED_AS_COPIES = [Numeric, TrueClass, FalseClass, NilClass, Symbol, String].freeze

        # Does +node+ read a local that +binding+, a method's frame, holds a copy in (HANDED_AS_COPIES), or one it does
        # not hold? A part handed over is the part itself, so what +node+ reads of it is the part's own place, which
        # #played_input? finds.
        def reads_handed_copy?(node, binding)
          ReadingVerbs.locals_read(node).any? do |_depth, local|
            !binding.local_variable_defined?(local) || HANDED_AS_COPIES.any? { |kind| binding.local_variable_get(local).is_a?(kind) }
          end
        end

        # Is the argument +what+ of the call at +site+ words written on the line with numbers in
        # them (`"HP #{hp}"`)?
        def walked_as_game_code?(site, what)
          site.call.arguments.arguments[what].is_a?(Prism::InterpolatedStringNode)
        end

        def raise_words_in_method!(name, place)
          raise Refused.at(place, "`#{name}` given words in a method that setup calls, where the words can change as the game plays,",
                           why: "The words can hold a number that the game changes, and a method shows only words that " \
                                "cannot change.",
                           fix: "To fix this, write the words out as one String on the line. Show a number with `draw_number`.")
        end

        # Are the words +node+ gives, written at +site+ of a method that setup calls, proved fixed
        # where +binding+, the method's frame, holds them?
        def method_words_fixed?(node, site, file, binding)
          source = WordsSource.new(file: file, setup: Source.tree_of(@ruby_compiler_setup).node, binding: binding)
          fixed_words?(node, site, source, walked_value(node, source))
        end

        def refuse_played_in_method!(name, location, binding)
          place = ReadingVerbs.place_of(location)
          sites = ReadingVerbs.calls_at(location, name)
          raise Refused.at(place, "Two calls of `#{name}` on one line", why: "The compiler cannot tell the two apart.", fix: "To fix this, write each call on a line of its own.") unless sites.one?

          @ruby_compiler_places.note_root(@ruby_compiler_setup_binding)
          # In a scene's `initialize` the object asking is reached by the scene (Places#fix_paths).
          in_scene = !@ruby_compiler_scene_frames.nil?
          if in_scene
            @ruby_compiler_scene_frames.each { |frame| @ruby_compiler_places.note_block_self(frame.binding.receiver) }
            @ruby_compiler_places.fix_paths([binding.receiver])
          end
          read = ReadingVerbs.read_arguments(name, sites.first.call, place)
          what, = read.find do |each, node|
            # Words are followed nowhere in a method, so they must be proved fixed there; a part's
            # own parameter is one the proof reads the callers of.
            copied = words?(name, each) ? !method_words_fixed?(node, sites.first, location.path, binding) : reads_handed_copy?(node, binding)
            copied || SetupWatch.asks_its_frame?(node) || played_input?(sites.first, location.path, node, binding)
          end
          read.each { |each, node| note_constant_argument(name, each, place, location.path, sites.first, node, binding) } unless what
          return unless what

          # Words written with numbers in them are followed where the line is moved to. Words a name
          # holds are shown only where they are proved not to change, wherever the line is.
          raise_words_in_method!(name, place) if words?(name, what) && !walked_as_game_code?(sites.first, what)

          fix = "write this line in the game block, above `game_loop`"
          fix = "write `#{name}` as a line of `initialize` itself, with no `g.` in front of it" if in_scene
          thing, one = words?(name, what) ? %w[words words] : ["a number", "number"]
          raise Refused.at(place, "`#{name}` given #{thing} in a method that setup calls, where the #{one} can change as the game plays,",
                           why: "The compiler follows the #{one} only where the line is in the game block or in " \
                                "a scene's `initialize`.",
                           fix: "To fix this, #{fix}.")
        end
      end
    end
  end
end
