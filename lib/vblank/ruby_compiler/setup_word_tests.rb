# frozen_string_literal: true

require "prism"

module VBlank
  module RubyCompiler
    module ReadingVerbs
      # Setup makes its words one time. The proof (FixedWords) takes a line that changes a name,
      # and a call that hands words to an `initialize`, to be lines setup runs. Once setup has
      # run, this refuses them where a test of something the game changes picks whether they run,
      # or where a change puts such a thing into the words. A test of what the build knows (a
      # setting, a constant, a local setup sets one time) is setup's own.
      #
      # Only what is read where the line is written is asked: a line in a frame the compiler does
      # not hold (a part's `initialize`) has no locals to ask, so there a change under any test is
      # refused.
      #
      # Method: partial evaluation's split of values into static and dynamic, asked of a test
      # (docs/research/ruby-compiler-prior-art.md, 1). Ours says dynamic only where it can show
      # it, since a wrong refusal takes away a game that builds.
      module SetupWordTests
        # A line the proof took (FixedWords::Taken), for words drawn at +place+.
        Proved = Data.define(:line, :place)

        # A setup the compiler holds the locals of: its tree (Source::Found), and the scene frame
        # that holds them, nil for the game block.
        Frame = Data.define(:found, :scene)

        # The nodes that only hold other nodes: what they read is what their parts read.
        HOLDING_NODES = [Prism::ArgumentsNode, Prism::StatementsNode, Prism::BlockNode, Prism::BlockArgumentNode,
                         Prism::BlockParametersNode, Prism::ParametersNode, Prism::KeywordHashNode, Prism::AssocNode,
                         Prism::AssocSplatNode, Prism::SplatNode].freeze

        # The calls that ask how many items an Array has, and nothing of them.
        SIZE_CALLS = %i[size length count empty?].freeze

        # What the walk gives for a number, a test or a name that lives on the console.
        PLAYED_HANDLES = [DSL::Value, DSL::Condition, Kinds::State].freeze

        # The calls whose block makes the values that they put in. Another call's block is a test.
        CALLS_THAT_PUT_BLOCK_VALUES = %i[map! collect! flat_map! fill].freeze

        private

        def note_setup_words(taken, place)
          (@ruby_compiler_setup_words ||= []).concat(taken.map { |line| Proved.new(line: line, place: place) })
        end

        def refuse_played_setup_words!
          verdicts = {}
          # A proof made here can add the lines it took to this Array. Array#each reads the length
          # at each step, so it asks those too, and each line is asked one time.
          places = []
          @ruby_compiler_setup_words.to_a.each do |proved|
            line = proved.line
            asked = [line.file, line.node.location.start_offset, line.change]
            verdicts[asked] = setup_makes_words?(line) unless verdicts.key?(asked)
            places << proved.place unless verdicts[asked]
          end
          places.uniq!
          return if places.empty?

          raise Refused.listing(places.map { |place| played_words_refusal(place) })
        end

        def played_words_refusal(place)
          Refused.at(place, "`draw_text` given words that setup works out",
                     why: "Something the game changes picks these words, or is put into them, and setup makes them one time.",
                     fix: "To fix this, write the words out as one String. Show a number with `draw_number`.")
        end

        # Does +line+ do in the game what it does in setup?
        def setup_makes_words?(line)
          frame = frame_holding(line)
          return unread_setup_makes_words?(line) unless frame

          reading_locals_of(frame.scene) do
            tests = tests_around(frame.found.node.body, line.node)
            next tests.none? { |test| test_reads_game?(frame.found, test) } unless line.change

            tests.all? { |test| read_kind(frame.found, test) == :known && !test_reads_game?(frame.found, test) } &&
              values_put_in(line.node).all? { |node| read_kind(frame.found, node) == :known } &&
              put_words_fixed?(frame.found, line.node)
          end
        end

        # Does +test+ read something the game changes, or a local or instance variable that was set
        # from such a thing, or under a test of one? A local that holds a played test is a played
        # test. +followed+ is what was asked before, so names set from each other end. With +shown+,
        # only a number or a name play changes counts: an object or a value the walk cannot say
        # of does not. Then only the names set inside the blocks around +test+ are followed, since
        # one set before them is a copy, which Ruby holds as it was.
        def test_reads_game?(setup, test, followed = Set.new, shown: false)
          return true if read_kind(setup, test, shown: shown) == :game

          values_behind(setup, test, within: (outermost_block(setup, test) if shown)).any? do |value|
            followed.add?(value.location.start_offset) && test_reads_game?(setup, value, followed, shown: shown)
          end
        end

        # The outermost block inside setup that holds +node+, or +node+ itself where none does.
        def outermost_block(setup, node)
          site = ReadingVerbs.site_of(setup.file, node)
          setup_depth = site.scopes.index { |scope| ReadingVerbs.same_node?(scope, setup.node) }
          setup_depth.positive? ? site.scopes[setup_depth - 1] : node
        end

        # What the lines of setup above +node+ set the locals and instance variables it reads to,
        # with the tests around each of those lines. With +within+, only the lines inside it.
        def values_behind(setup, node, within: nil)
          site = ReadingVerbs.site_of(setup.file, node)
          reads = nodes_under(node) do |each|
            each.is_a?(Prism::LocalVariableReadNode) || each.is_a?(Prism::InstanceVariableReadNode)
          end
          reads.flat_map do |read|
            scope = read.is_a?(Prism::LocalVariableReadNode) ? site.scopes[read.depth] : setup.node
            writes = writes_above(scope, read.name, node)
            writes = writes.select { |write| covers?(within, write) } if within
            writes.flat_map { |write| [write.value, *tests_around(scope.body, write)] }
          end
        end

        # The nodes under +scope+ above +node+ that set +name+: an assignment, or one of several.
        def writes_above(scope, name, node)
          nodes_under(scope) do |each|
            names_set_by(each).include?(name) && each.value && each.location.start_offset < node.location.start_offset
          end
        end

        # +node+ and each node under it that the block picks.
        def nodes_under(node, found = [], &picked)
          found << node if picked.call(node)
          node.compact_child_nodes.each { |child| nodes_under(child, found, &picked) }
          found
        end

        def names_set_by(node)
          return [*node.lefts, *node.rights].filter_map { |each| each.name if each.respond_to?(:name) } if node.is_a?(Prism::MultiWriteNode)

          node.class.name.end_with?("WriteNode") && node.respond_to?(:name) ? [node.name] : []
        end

        # Are the words that the change +change+ puts in made from nothing the game changes?
        def put_words_fixed?(setup, change)
          values_put_in(change).all? do |node|
            next value_words_fixed?(setup, node) unless node.is_a?(Prism::BlockNode)

            !CALLS_THAT_PUT_BLOCK_VALUES.include?(change.name) || value_words_fixed?(setup, node.body&.body&.last)
          end
        end

        # The rule `draw_text` asks of the words on its line (#fixed_words?), asked of the value
        # +node+. A value that holds no words passes: a position, a count. +in_words+ is a part of
        # an interpolation, where a number is words too.
        def value_words_fixed?(setup, node, in_words: false)
          case node
          when nil, Prism::StringNode then true
          when Prism::InterpolatedStringNode then node.parts.all? { |part| value_words_fixed?(setup, part, in_words: true) }
          when Prism::EmbeddedStatementsNode then value_words_fixed?(setup, node.statements&.body&.last, in_words: true)
          when Prism::EmbeddedVariableNode then value_words_fixed?(setup, node.variable, in_words: true)
          else read_words_fixed?(setup, node, in_words)
          end
        end

        def read_words_fixed?(setup, node, in_words)
          site = ReadingVerbs.site_of(setup.file, node)
          setup_depth = site.scopes.index { |scope| ReadingVerbs.same_node?(scope, setup.node) }
          source = words_source(setup.file, setup.node)
          if ReadingVerbs.locals_read(node).any? { |depth, _local| depth < setup_depth }
            return block_words_fixed?(node, site, source, setup_depth) if ReadingVerbs.local_read(node)

            return node.compact_child_nodes.all? { |child| value_words_fixed?(setup, child, in_words: in_words) }
          end

          given = walked_value(node, source)
          fixed_words?(node, site, source, given) || (!in_words && FixedWords.strings_held(given).empty?)
        end

        # #setup_makes_words? of a line no frame is held for. A line in no method is read with no
        # number of the game's yet made.
        def unread_setup_makes_words?(line)
          return true unless line.change

          program = ReadingVerbs.program(line.file)
          return true unless in_method?(program, line.node)

          tests_around(program.statements, line.node).empty? && values_put_in(line.node).all? { |node| ReadingVerbs.literal?(node) }
        end

        def in_method?(program, target)
          found = []
          ReadingVerbs.collect(program, [], [], false, found) { |node| ReadingVerbs.same_node?(node, target) }
          found.any? { |site| site.scopes.any? { |scope| scope.is_a?(Prism::DefNode) } }
        end

        def frame_holding(line)
          game = Frame.new(found: Source.tree_of(@ruby_compiler_setup), scene: nil)
          scenes = @ruby_compiler_made_scene_frames.to_a.map { |scene| Frame.new(found: scene.found, scene: scene) }

          # The smallest first: a scene class may be written inside the game block.
          [*scenes, game].find { |frame| File.expand_path(frame.found.file) == line.file && covers?(frame.found.node, line.node) }
        end

        def covers?(outer, inner)
          outer.location.start_offset <= inner.location.start_offset && inner.location.end_offset <= outer.location.end_offset
        end

        def tests_around(body, target)
          return [] unless body

          ReadingVerbs.tested(body) { |node| ReadingVerbs.same_node?(node, target) }.map(&:last)
        end

        # The values the change +node+ puts where it changes.
        def values_put_in(node)
          return [*node.arguments&.arguments, node.block].compact if node.is_a?(Prism::CallNode)

          node.respond_to?(:value) ? [node.value] : []
        end

        # :game where +node+ of +setup+ (Source::Found) reads something the game changes, :unknown
        # where the walk cannot say, and :known otherwise. A block's own name is in no frame, so
        # where +node+ reads one, its parts are asked each on its own.
        def read_kind(setup, node, shown: false)
          site = ReadingVerbs.site_of(setup.file, node)
          setup_depth = site.scopes.index { |scope| ReadingVerbs.same_node?(scope, setup.node) }
          block_names = ReadingVerbs.locals_read(node).any? { |depth, _local| depth < setup_depth }
          if block_names || HOLDING_NODES.any? { |kind| node.is_a?(kind) }
            counted = counted_field(node) if block_names
            return reads_played_field?(setup, site, setup_depth, counted, size_only: true) ? :game : :known if counted
            return :game if block_names && reads_played_field?(setup, site, setup_depth, node)

            kinds = node.compact_child_nodes.map { |child| read_kind(setup, child, shown: shown) }
            return kinds.include?(:game) ? :game : kinds.find { |kind| kind == :unknown } || :known
          end

          walked_kind(site, setup.file, node, shown: shown)
        end

        # The read that +node+ only asks how many of (`f.path` in `f.path.size`), where it asks that
        # of what a call with no argument gives. Nil for any other node.
        def counted_field(node)
          return unless node.is_a?(Prism::CallNode) && SIZE_CALLS.include?(node.name) && node.arguments.nil? && node.block.nil?

          node.receiver if node.receiver.is_a?(Prism::CallNode) && ReadingVerbs.local_read(node.receiver.receiver)
        end

        # Does +node+ read, through a local of a block inside setup, a field play writes (`boat.x`)?
        # Only the objects that block is handed are asked. Where they cannot be told, it does not.
        # With +size_only+, an Array the field holds counts only where play changes how many items
        # it has.
        def reads_played_field?(setup, site, setup_depth, node, size_only: false)
          return false unless node.is_a?(Prism::CallNode) && node.arguments.nil? && node.block.nil?

          depth, local = ReadingVerbs.local_read(node.receiver)
          return false unless depth && depth < setup_depth

          written = @ruby_compiler_places.played_fields
          objects_handed(setup, site, setup_depth, depth, local).any? do |object|
            field = field_read(object, node.name) or next false

            held = Places.field_start(object, field)
            written.any? { |owner, name| name == field && Places.same?(owner, object) } ||
              (held.is_a?(Array) && @ruby_compiler_places.changed_array?(held) && (!size_only || @ruby_compiler_places.resized_array?(held)))
          end
        end

        # What the block that binds the local +name+, +depth+ scopes out from +site+, binds to it
        # over all its turns: each item of the Array its `each` or `each_with_index` goes over, or
        # that item's part where it takes rows apart. Empty for any other block.
        def objects_handed(setup, site, setup_depth, depth, name)
          handed = block_call(site, setup.file, depth)
          return [] unless handed && %i[each each_with_index].include?(handed.call.name)

          names = bound_names(site.scopes[depth].parameters)
          position = names.index(name) or return []
          rows_apart = handed.call.name == :each && names.size > 1
          return [] unless rows_apart || position.zero?

          items = items_gone_over(setup, handed, setup_depth - depth - 1)
          rows_apart ? items.grep(Array).map { |row| row[position] } : items
        end

        # The names a block of +parameters+ takes its arguments in, in order: nil for one that is no
        # plain name.
        def bound_names(parameters)
          return ReadingVerbs.implicit_names(parameters) unless parameters.is_a?(Prism::BlockParametersNode)

          parameters.parameters&.requireds.to_a.map { |each| each.name if each.is_a?(Prism::RequiredParameterNode) }
        end

        # The items of what +handed+ (BlockCall) goes over: an Array setup holds, or the items of
        # the rows an outer block is handed.
        def items_gone_over(setup, handed, setup_depth)
          over = handed.call.receiver
          return [] unless over

          if ReadingVerbs.locals_read(over).any? { |depth, _name| depth < setup_depth }
            depth, name = ReadingVerbs.local_read(over)
            return [] unless depth

            return objects_handed(setup, handed.site, setup_depth, depth, name).grep(Array).flatten(1)
          end

          held = walked_value(over, words_source(setup.file, setup.node))
          held.is_a?(Array) ? held : []
        end

        # The field that the method +name+ of +object+ only reads: a Struct's member, or an
        # `attr_reader`'s. Nil for any other method.
        def field_read(object, name)
          return unless Kernel.instance_method(:respond_to?).bind_call(object, name)

          method = Kernel.instance_method(:method).bind_call(object, name) # only to see what kind of method it is
          return name if object.is_a?(Struct) && object.members.include?(name) && method.source_location.nil?

          :"@#{name}" if method.source_location && RubyVM::InstructionSequence.of(method).nil?
        end

        def walked_kind(site, file, node, shown:)
          mark = undo_mark
          given = walking_whole { setup_walk(site, file, argument_binding).setup_argument(node) }
          played = shown ? PLAYED_HANDLES.any? { |kind| given.is_a?(kind) } : !ReadingVerbs.known_value?(given)
          recorded_since?(mark.statements) || played ? :game : :known
        rescue Refused::MachineRead
          :known # this machine's answer, which the game cannot change
        rescue Refused
          :unknown
        rescue NameError
          # The walk of a list's own question (`NAMES.any?`) names what it has not made here.
          reads_constants_alone?(node) ? :known : :unknown
        ensure
          undo_to(mark)
        end

        # Does +node+ read nothing but constants and what is written out?
        def reads_constants_alone?(node)
          case node
          when Prism::LocalVariableReadNode, Prism::ItLocalVariableReadNode, Prism::InstanceVariableReadNode,
               Prism::GlobalVariableReadNode, Prism::SelfNode then false
          when Prism::CallNode then !node.receiver.nil? && node.compact_child_nodes.all? { |child| reads_constants_alone?(child) }
          else node.compact_child_nodes.all? { |child| reads_constants_alone?(child) }
          end
        end
      end
    end
  end
end
