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

      # The tests around each call of a verb of KEEP_TESTS_AROUND in +setup+'s tree, a game block, each [call, test]:
      # outside the blocks a walk reads.
      def tested_calls(setup)
        found = []
        collect_tested(setup.body, [], found)
        found
      end

      def collect_tested(node, tests, found)
        if node.is_a?(Prism::CallNode) && own_call?(node)
          tests.each { |test| found << [node, test] } if KEEP_TESTS_AROUND.include?(node.name)
          return if WALKED.include?(node.name)
        end
        picking = TESTING.any? { |kind| node.is_a?(kind) } ? tests_of(node) : []
        node.compact_child_nodes.each do |child|
          collect_tested(child, picking.any? { |test| test.equal?(child) } ? tests : [*tests, *picking], found)
        end
      end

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

      # The locals +node+ reads at each depth, each [depth, name].
      def locals_read(node, found = [])
        found << [node.depth, node.name] if node.is_a?(Prism::LocalVariableReadNode)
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
                when Prism::LocalVariableReadNode then true
                else PLAIN_PARTS.any? { |kind| node.is_a?(kind) }
                end
        plain && node.compact_child_nodes.all? { |child| plain_working_out?(child) }
      end

      # Are the words +node+ gives, which the walk found the game does not change,
      # words written out: a String, one with known values in it, a constant, a local
      # that each line of its scope (in +scopes+) sets to one of those or to a test
      # picking one of those, or a field read from a constant's row (#row_field?)? The
      # block answers whether a test reads no place the game changes.
      def words_written_out?(node, scopes, &fixed_test)
        return true if literal?(node) || node.is_a?(Prism::InterpolatedStringNode)
        return true if row_field?(node, scopes)
        return false unless node.is_a?(Prism::LocalVariableReadNode)

        writes = written_locals(scopes.fetch(node.depth)).select { |write| write.name == node.name }
        writes.all? { |write| write.is_a?(Prism::LocalVariableWriteNode) && written_out_words?(write.value, &fixed_test) }
      end

      # Is +node+, a value a local is set to, words written out, or a test whose every side is, and whose test the block
      # finds fixed (`console_title = snes ? "SUPER BOUNCE" : "BOUNCE"`)?
      def written_out_words?(node, &fixed_test)
        return literal?(node) unless node.is_a?(Prism::IfNode)

        sides = [node.statements, node.subsequent&.statements].map { |side| side&.body&.one? ? side.body.first : nil }
        sides.all? { |side| side && written_out_words?(side, &fixed_test) } && fixed_test.call(node.predicate)
      end

      # Is +node+ a field of a row of a constant (`CUT.title`, or `here.title` where `here` is
      # picked from a constant)? Those words were written out where the constant was made.
      def row_field?(node, scopes)
        return false unless node.is_a?(Prism::CallNode) && node.receiver && !node.arguments && !node.block

        from_constant?(node.receiver, scopes)
      end

      # Is +node+ a constant, something picked from one with written arguments and a block that
      # reads only the build, or a local that each line of its scope sets to one of those? A
      # constant or a local the game writes into (`CUT.title = ...`, `CUTS[:z] = ...`) is not:
      # what it holds then can be words worked out from a number.
      def from_constant?(node, scopes)
        case node
        when Prism::ConstantReadNode, Prism::ConstantPathNode then !writes_into?(scopes.last, node.name)
        when Prism::CallNode
          node.receiver && from_constant?(node.receiver, scopes) &&
            (node.arguments.nil? || node.arguments.arguments.all? { |argument| literal?(argument) }) &&
            (node.block.nil? || (node.block.is_a?(Prism::BlockNode) && reads_only_build_facts?(node.block)))
        when Prism::LocalVariableReadNode then local_from_constant?(node, scopes)
        else false
        end
      end

      # Does each line of the scope of the local +node+ reads set it from a constant?
      def local_from_constant?(node, scopes)
        scope = scopes.fetch(node.depth)
        outer = scopes.drop(node.depth)
        writes = written_locals(scope).select { |write| write.name == node.name }
        !writes_into?(scope, node.name) && writes.all? do |write|
          write.is_a?(Prism::LocalVariableWriteNode) && from_constant?(write.value, outer)
        end
      end

      # Does +node+, inside a block, read only the block's own names, constants and what the build
      # is told (`built_for?`)? Then it picks the same row on every pass.
      def reads_only_build_facts?(node)
        case node
        when Prism::LocalVariableReadNode then node.depth.zero?
        when Prism::InstanceVariableReadNode, Prism::GlobalVariableReadNode, Prism::SelfNode then false
        when Prism::CallNode
          (node.receiver || BUILD_QUESTIONS.include?(node.name)) &&
            node.compact_child_nodes.all? { |child| reads_only_build_facts?(child) }
        else node.compact_child_nodes.all? { |child| reads_only_build_facts?(child) }
        end
      end

      # The questions a game asks with no receiver that the build answers once and for all.
      BUILD_QUESTIONS = %i[built_for? built_for_computer? feature?].freeze

      # Does a line under +node+ set a field or an item of the constant or local +name+, or of
      # something picked from it, or add to it?
      def writes_into?(node, name)
        written = written_into(node)
        return true if written && picked_from(written) == name

        node.compact_child_nodes.any? { |child| writes_into?(child, name) }
      end

      # What +node+ writes into: the receiver of a set of a field or an item, or of an adding call.
      def written_into(node)
        case node
        when Prism::CallNode then node.receiver if node.attribute_write? || ADDING_CALLS.include?(node.name)
        when *OPERATOR_WRITES then node.receiver
        end
      end

      # The name of the constant or local +node+ is picked from: `CUTS` of `CUTS[:gba].title`.
      def picked_from(node)
        node = node.receiver while node.is_a?(Prism::CallNode) && node.receiver
        case node
        when Prism::ConstantReadNode, Prism::ConstantPathNode, Prism::LocalVariableReadNode then node.name
        end
      end

      # The methods that add to or change an Array, a Hash or a String where it is.
      ADDING_CALLS = %i[<< push unshift insert concat replace store merge! update].freeze

      # The writes of a field or an item that are not calls: `a.b += 1`, `a[0] ||= 1`, `a.b, c = x`.
      OPERATOR_WRITES = [Prism::CallOperatorWriteNode, Prism::CallAndWriteNode, Prism::CallOrWriteNode,
                         Prism::IndexOperatorWriteNode, Prism::IndexAndWriteNode, Prism::IndexOrWriteNode,
                         Prism::CallTargetNode, Prism::IndexTargetNode].freeze

      # Every node under +node+ that sets a local.
      def written_locals(node, found = [])
        found << node if node.class.name.start_with?("Prism::LocalVariable") && !node.is_a?(Prism::LocalVariableReadNode)
        node.compact_child_nodes.each { |child| written_locals(child, found) }
        found
      end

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
        private

        # +given+ and +settings+, the arguments setup handed the verb +name+ from +location+, with each one the verb
        # goes on reading walked as game code, as [given, settings], or nil where the call is anything else's and left
        # as it is: a walk's, VBlank's own, or a method's, which #check_method_frame asks about once the verb is done.
        # With +only+ (:written or :played, #reads_played_local?), only an argument that reads
        # such a local is walked, and a call that is no line of setup's own is left as it is.
        def arguments_read_again(name, given, settings, location, only: nil)
          return nil unless @ruby_compiler_in_setup && read_again?(name)
          return nil if location.path.start_with?(VBlank::LIBRARY_FOLDER)

          # A line of game code that a once runs while building is setup code of the once's (Once#run_as_setup).
          return nil if ReadingVerbs.calls_at(location, name).any?(&:walked)

          setup = Source.tree_of(@ruby_compiler_setup)
          site = ReadingVerbs.site(location, name, setup)
          unless site
            written = only || ReadingVerbs.written_out?(location, name)
            @ruby_compiler_method_frame = [name, location] unless written
            return nil
          end

          # Setup's locals are where the paths to its parts start, as a game block's are (Places#note_root).
          @ruby_compiler_places.note_root(@ruby_compiler_setup_binding)
          setup_arguments(name, site, location, given.dup, settings.dup, setup.node,
                          only: only)
        end

        # +given+ and +settings+, with each argument of +name+ at +site+ that the verb goes on reading walked as game code,
        # +setup+ being the game block's node.
        def setup_arguments(name, site, location, given, settings, setup, only: nil)
          place = ReadingVerbs.place_of(location)
          setup_depth = site.scopes.index { |scope| ReadingVerbs.same_node?(scope, setup) }
          walk = setup_walk(site, location.path, @ruby_compiler_setup_binding)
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
              # A keyword walked from a `**` before this one is not the one Ruby handed the verb.
              settings[what] = as_ruby_gave[what] unless what.is_a?(Integer)
              next
            end

            if splat
              keywords = (handed_on[node] ||= setup_argument(walk, node, name, place))
              next unless keywords.key?(what)

              walked = keywords[what]
            else
              walked = setup_argument(walk, node, name, place)
            end
            refuse_words_worked_out!(node, site.scopes, location.path, place) if name == :draw_text && what == 0 && !Kinds.played?(walked)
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
            where = test.source&.match(/\A(.*):(\d+)\z/)
            where && where[1] == file && lines.cover?(where[2].to_i)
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
        def setup_argument(walk, node, name, place)
          mark = statement_mark
          walked = walk.setup_argument(node)
          return walked unless recorded_since?(mark)

          raise Refused.at(place, "`#{name}` given a number that the game works out in steps (a test, a loop or a change)",
                           why: "The line reads its number again on each frame, and the steps run one time, where the line is.",
                           fix: "To fix this, work out the number in `game_loop` into a local of setup, and give that local here.")
        end

        # Refuses the words +node+ gives where they are not written out (ReadingVerbs.words_written_out?): setup may have
        # worked them out from a number the game changes, which they then show as it was.
        def refuse_words_worked_out!(node, scopes, file, place)
          return if ReadingVerbs.words_written_out?(node, scopes) { |test| !played_input?(ReadingVerbs.site_of(file, test), file, test) }

          raise Refused.at(place, "`draw_text` given words that setup works out",
                           why: "The words can hold a number that the game changes, and the line shows the number as it was.",
                           fix: "To fix this, write the words out, or keep them in a constant. Show a number with `draw_number`.")
        end

        # Refuses +node+, an argument of +name+ at +place+ (in +file+) that reads a local of a block of setup, where the
        # block is a lambda's, or what it is handed or what the argument reads beside the local can change as the game
        # plays. Otherwise Ruby's value is the number, one for each run of the block.
        def refuse_played_block_local!(name, node, site, file, setup_depth, place)
          played = SetupWatch.asks_its_frame?(node) || !ReadingVerbs.plain_working_out?(node)
          played ||= ReadingVerbs.locals_read(node).any? do |depth, local|
            depth >= setup_depth && @ruby_compiler_places.played?(Places.key(file, site.scopes[depth], local))
          end
          played ||= played_block_inputs?(site, file, setup_depth)
          return unless played

          raise Refused.at(place, "`#{name}` given a local of a block inside setup, where the number can change as the game plays,",
                           why: "The line reads its number again on each frame, and the block hands it the number one time.",
                           fix: "To fix this, write a line of its own for each number, outside the block.")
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
        # Not asked past a block that names its argument `it`, which the walk cannot read.
        def passed_over_inputs?(site, file, calls, setup_depth)
          return false if site.scopes.first(setup_depth).any? { |block| block.parameters.is_a?(Prism::ItParametersNode) }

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
            played_input?(block_call.site, file, input)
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

          !SetupWatch.asks_its_frame?(node) && !played_input?(block_call.site, file, node)
        end

        def block_local?(block_call, node, setup_depth)
          node.is_a?(Prism::LocalVariableReadNode) && node.depth + block_call.at + 1 < setup_depth
        end

        # Is the block local +node+ reads fixed: each line that sets it a line of the block's own,
        # run each time (not under a test or in a loop), of a fixed value? A parameter with no
        # such line is what the block's call hands it, which is asked at that call.
        def fixed_block_local?(block_call, file, node, setup_depth, seen)
          level = block_call.at + 1 + node.depth
          return true if seen.include?([level, node.name])

          seen += [[level, node.name]]
          scope = block_call.site.scopes[node.depth]
          writes = ReadingVerbs.written_locals(scope).select { |write| write.name == node.name }
          own = scope.body.is_a?(Prism::StatementsNode) ? scope.body.body : []
          # A value the block's own line sets is written in that block.
          inside = block_call.with(at: level - 1, site: block_call.site.with(scopes: block_call.site.scopes.drop(node.depth)))
          writes.all? do |write|
            own.any? { |line| line.equal?(write) } && write.respond_to?(:value) && fixed_input?(inside, file, write.value, setup_depth, seen)
          end
        end

        # Does the walk of +input+, written at +site+, whose locals +binding+ holds, give a value the game works out, or
        # work it out in steps?
        def played_input?(site, file, input, binding = @ruby_compiler_setup_binding)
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
        ShownReads = Data.define(:name, :place, :locals, :fields, :reached)

        # Notes what +node+, an argument of +name+ at +place+, reads (ShownReads), for #refuse_changed_shown_arguments!.
        # The walk refused a call that reaches places by a name given as a value (Walk::REFLECTION), so its tree names
        # each place it starts from.
        def note_shown_reads(node, name, place)
          reads = SetupWatch.reads_of(node)
          binding = @ruby_compiler_setup_binding
          locals = reads.locals.filter_map { |local| [local, binding.local_variable_get(local)] if binding.local_variable_defined?(local) }
          fields = reads.fields.map { |field| [field, Places.field_start(binding.receiver, field)] }
          roots = [*locals, *fields].map { |named, held| [held, [named]] }
          roots.concat(reads.looked_up.filter_map { |written| SetupWatch.looked_up_root(binding, written) })
          @ruby_compiler_shown_arguments << ShownReads.new(name: name, place: place, locals: locals, fields: fields, reached: @ruby_compiler_places.reach(roots))
        end

        # Refuses each argument a verb of ARGUMENTS read that setup changed after: the verb took the number as it was
        # then, and the game starts from what setup left. What it read is compared with what is there now, and nothing
        # of the argument runs again.
        def refuse_changed_shown_arguments!
          binding = @ruby_compiler_setup_binding
          @ruby_compiler_shown_arguments.each do |shown|
            changed = shown.locals.any? { |local, held| !binding.local_variable_get(local).equal?(held) } ||
                      shown.fields.any? { |field, held| !Places.field_start(binding.receiver, field).equal?(held) } ||
                      !@ruby_compiler_places.changed_part(shown.reached).nil?
            next unless changed

            raise Refused.at(shown.place, "`#{shown.name}` given a number that setup changes on a later line",
                             why: "The line shows the number as it is here, and the game starts from what setup leaves.",
                             fix: "To fix this, give the number its first value before this line.")
          end
        end

        # Refuses a verb of KEEP_TESTS_AROUND written under a test in setup that reads a place the game changes. Today's
        # front end shows it while the test holds, and Ruby decides the test once, while building.
        def refuse_tested_shows!
          return unless Builder::Text::TILE_HARDWARE_MODES.include?(@screen_mode)

          setup = Source.tree_of(@ruby_compiler_setup)
          ReadingVerbs.tested_calls(setup.node).each do |call, test|
            next unless played_test?(setup, test)

            raise Refused.at(Source.place(setup.file, call), "`#{call.name}` under a test of a number that the game changes, above `game_loop`,",
                             why: "Setup runs one time, so the test picks one time if the line shows.",
                             fix: "To fix this, write the line and the test in a `scene`.")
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

          played_input?(site, setup.file, test)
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

        def refuse_played_in_method!(name, location, binding)
          place = ReadingVerbs.place_of(location)
          sites = ReadingVerbs.calls_at(location, name)
          raise Refused.at(place, "Two calls of `#{name}` on one line", why: "The compiler cannot tell the two apart.", fix: "To fix this, write each call on a line of its own.") unless sites.one?

          @ruby_compiler_places.note_root(@ruby_compiler_setup_binding)
          played = ReadingVerbs.read_arguments(name, sites.first.call, place).any? do |_what, node|
            reads_handed_copy?(node, binding) || SetupWatch.asks_its_frame?(node) || played_input?(sites.first, location.path, node, binding)
          end
          return unless played

          raise Refused.at(place, "`#{name}` given a number in a method that setup calls, where the number can change as the game plays,",
                           why: "The compiler follows such a number only where the line is in the game block.",
                           fix: "To fix this, write this line in the game block, above `game_loop`.")
        end
      end
    end
  end
end
