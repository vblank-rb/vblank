# frozen_string_literal: true

require "prism"

module VBlank
  module RubyCompiler
    module ReadingVerbs
      # What `draw_text` draws where setup writes it on a tiled screen, and what a line of setup
      # reads of the game. The rule: a line of setup follows a number written in the call, and draws
      # any String made before the call as Ruby holds it.
      #
      # So a String that setup made is drawn as it is, and nothing asks how Ruby made it. A call is
      # refused only where its own argument reads something the game changes in a form the line does
      # not follow (`names[pick]`). Where the build sees such a thing go into the words one step
      # back, it warns (#words_made_from_changed_names): on the line that made them, in a method
      # that makes them, or on the line that hands a method or a block what goes into them.
      # A test around a `draw_text` or a `draw_number` of
      # setup that reads it is refused too (ReadingVerbs::Setup#refuse_tested_shows!).
      #
      # Method: partial evaluation's split of values into static and dynamic, asked of a test
      # (docs/research/ruby-compiler-prior-art.md, 1). Ours says dynamic only where it can show
      # it, since a wrong refusal takes away a game that builds.
      module SetupWordTests
        # The words of one `draw_text` line of setup: where it is written (+place+), the argument's
        # +node+, the setup that holds it (+setup+, Source::Found), the scene frame that holds its
        # locals (nil for the game block), and whether the line follows numbers in it (+followed+).
        SetupWords = Data.define(:place, :node, :setup, :frame, :followed)

        # A `draw_text` of setup whose words were made on line +made_on+, which reads +name+, a
        # name the game changes.
        MadeFromChangedName = Data.define(:place, :made_on, :name)
        # Words that the method +method_name+ makes, which reads +name+.
        ReadByMethod = Data.define(:place, :method_name, :name)
        # What a line of setup, at +place+, hands on into words: the +node+ that a method of setup
        # is given (+method_name+), or that a block goes over (+method_name+ is nil).
        HandedWords = Data.define(:place, :node, :setup, :frame, :method_name)
        # Words made of what a line hands to +handed_to+ (nil for a block), which reads +name+.
        HandedChangedName = Data.define(:place, :handed_to, :name)

        # The nodes that only hold other nodes: what they read is what their parts read.
        HOLDING_NODES = [Prism::ArgumentsNode, Prism::StatementsNode, Prism::BlockNode, Prism::BlockArgumentNode,
                         Prism::BlockParametersNode, Prism::ParametersNode, Prism::KeywordHashNode, Prism::AssocNode,
                         Prism::AssocSplatNode, Prism::SplatNode].freeze

        # The calls that ask how many items an Array has, and nothing of them.
        SIZE_CALLS = %i[size length count empty?].freeze

        # The calls that run code rather than read a name: what `draw_text` is given by one is a
        # String made for the line.
        RUNNING_CALLS = %i[new call].freeze

        # What the walk gives for a number, a test or a name that lives on the console.
        PLAYED_HANDLES = [DSL::Value, DSL::Condition, Kinds::State].freeze

        # Each line of setup whose words an earlier line made from a name the game changes, found
        # once the build is settled (#find_words_made_from_changed_names).
        def words_made_from_changed_names = @ruby_compiler_made_from_changed_names || []

        private

        def note_setup_words(words) = (@ruby_compiler_setup_words ||= []) << words
        def note_handed_words(handed) = (@ruby_compiler_handed_words ||= []) << handed

        # The walk of the words of a line of setup, or nil where the walk does not build them or
        # builds them in steps. The line then draws the String Ruby holds, unless its argument reads
        # something the game changes (#refuse_words_reading_changed!).
        def walk_setup_words(walk, words)
          # Only a number written in the call is followed, so other words are not walked.
          node = words.node
          node = node.body.body.first while node.is_a?(Prism::ParenthesesNode) && node.body.is_a?(Prism::StatementsNode) && node.body.body.one?
          return unless node.is_a?(Prism::InterpolatedStringNode)

          mark = undo_mark
          # Walked whole: a line the walk refuses inside a method must not be kept as an error.
          walked = walking_whole { walk.setup_argument(words.node) }
          return walked unless recorded_since?(mark.statements)

          undo_to(mark)
          nil
        rescue Refused::MachineRead
          raise
        rescue Refused, ArgumentError
          # A scene's `initialize` refuses the test a walk opens, with an ArgumentError.
          undo_to(mark)
          nil
        end

        # +walked+ where the line follows the numbers in it, which is where they are written in the
        # call (`"HP #{hp}"`), or nil where the line draws the String Ruby holds.
        def words_followed(words, walked)
          followed = walked.is_a?(DSL::TextWithNumbers)
          note_setup_words(words.with(followed: followed))
          walked if followed
        end

        # Refuses words drawn as Ruby holds them whose own argument reads something the game
        # changes. Asked once the build is settled, when each place the game changes is known.
        def refuse_words_reading_changed!
          @ruby_compiler_setup_words&.each do |words|
            next if words.followed

            reading_locals_of(words.frame) { raise_words_not_followed!(words) unless played_reads(words.setup, words.node).empty? }
          end
        end

        # One step back only: the last line above each call that sets a name the call reads. Asked
        # once the build is settled, before the program is frozen, since it walks that line.
        def find_words_made_from_changed_names
          made = (@ruby_compiler_setup_words || []).filter_map do |words|
            reading_locals_of(words.frame) { made_from_changed_name(words) || read_by_method(words) }
          end
          handed = (@ruby_compiler_handed_words || []).filter_map do |words|
            reading_locals_of(words.frame) { handed_changed_name(words) }
          end
          @ruby_compiler_made_from_changed_names = (made + handed).uniq
        end

        def handed_changed_name(handed)
          name = played_reads(handed.setup, handed.node).first
          HandedChangedName.new(place: handed.place, handed_to: handed.method_name, name: name) if name
        end

        # A block of setup that writes its parameter into words: what the block goes over, written
        # on its line, is noted for the warning.
        def note_words_of_block_parameters(node, site, found, setup_depth, location)
          ReadingVerbs.locals_read(node).uniq.each do |depth, name|
            next unless depth < setup_depth && parameter_of?(site.scopes[depth], name)

            block = block_call(site, found.file, depth) or next
            handed_to_name(site.scopes[depth], block, name).each do |input|
              note_handed_words(HandedWords.new(place: Source.place(found.file, block.call), node: input, setup: found,
                                                frame: scene_initialize_frame(location), method_name: nil))
            end
          end
        end

        # The calls whose block takes each row apart where it names several parameters.
        ROW_CALLS = %i[each each_with_index map flat_map reverse_each].freeze

        # What changes a String that a name holds, so that it holds more than it was handed.
        APPENDING_CALLS = %i[<< concat insert prepend replace []=].freeze

        # The nodes of what the block of +block+ (BlockCall) goes over that reach the parameter
        # +name+ of +scope+, as far as the line shows. A block that takes each row apart is handed
        # only the item at the name's place, or the key or the value of a pair of a Hash. A name
        # the block writes may hold any of the row.
        def handed_to_name(scope, block, name)
          return block.inputs unless ROW_CALLS.include?(block.call.name) && !changed_in_block?(scope, name)

          path = place_in_row(scope.parameters, block.call.name, name) or return []
          return block.inputs if path.empty?

          [*row_parts(block.inputs.first, path), *block.inputs.drop(1)]
        end

        # Does the block `scope` set +name+ again, or add to what it holds?
        def changed_in_block?(scope, name)
          nodes_under(scope) do |each|
            case each
            when Prism::LocalVariableWriteNode, Prism::LocalVariableTargetNode, Prism::LocalVariableOperatorWriteNode,
                 Prism::LocalVariableOrWriteNode, Prism::LocalVariableAndWriteNode
              each.name == name
            when Prism::CallNode
              APPENDING_CALLS.include?(each.name) &&
                each.receiver.is_a?(Prism::LocalVariableReadNode) && each.receiver.name == name
            end
          end.any?
        end

        # The indexes that lead from a row to what +name+ is handed of it, one for each step into
        # the row: empty where it is handed the whole row, and nil where it is handed the count
        # of `each_with_index`.
        def place_in_row(parameters, call_name, name)
          if parameters.is_a?(Prism::NumberedParametersNode)
            at = bound_names(parameters).index(name)
            # With `each_with_index`, `_1` is the row and `_2` the count.
            return (at.zero? ? [] : nil) if call_name == :each_with_index

            return parameters.maximum == 1 ? [] : [at]
          end
          return [] unless parameters.is_a?(Prism::BlockParametersNode) && parameters.parameters

          required = parameters.parameters.requireds
          at = required.index { |each| place_within(each, name) } or return []
          return (place_within(required[at], name) if at.zero?) if call_name == :each_with_index

          alone = required.one? && !parameters.parameters.rest && parameters.parameters.optionals.empty?
          [*(at unless alone), *place_within(required[at], name)]
        end

        # The indexes that lead into +parameter+, a name or names in brackets, to +name+: nil
        # where it is not there.
        def place_within(parameter, name)
          unless parameter.is_a?(Prism::MultiTargetNode)
            return ([] if parameter.respond_to?(:name) && parameter.name == name)
          end

          parameter.lefts.each_with_index do |each, at|
            within = place_within(each, name)
            return [at, *within] if within
          end
          after = [parameter.rest, *parameter.rights].compact
          names = ->(part) { nodes_under(part) { |node| node.respond_to?(:name) && node.name == name }.any? }
          [] if after.any?(&names)
        end

        # What each row of +rows+, an Array or a Hash written out, holds at the end of +path+.
        def row_parts(rows, path)
          taken = ->(row, steps) { steps.reduce(row) { |value, at| item_taken(value, at) } }
          case rows
          when Prism::ArrayNode then rows.elements.map { |row| taken.call(row, path) }
          when Prism::HashNode
            return [rows] unless rows.elements.all?(Prism::AssocNode)

            at, *within = path
            rows.elements.map { |pair| taken.call(at.zero? ? pair.key : pair.value, within) }
          else [rows]
          end
        end

        def parameter_of?(block, name)
          parameters = block.parameters or return false
          return true if ReadingVerbs.implicit_names(parameters).include?(name)

          nodes_under(parameters) { |each| (each.is_a?(Prism::RequiredParameterNode) || each.is_a?(Prism::OptionalParameterNode)) && each.name == name }.any?
        end

        # A method of setup that writes a parameter into words: what the line that calls it hands
        # that parameter is noted, for the warning. +site+ is the verb's call, +read+ its arguments,
        # and +callers+ the stack the verb was called on. One step back: a calling line that is in
        # another method, or that does not show the argument (a splat, `send`), says nothing.
        # Each call of the method on that line is noted, since any of them can be the one.
        def note_words_of_method_parameters(name, site, read, callers)
          depth = site.scopes.index { |scope| scope.is_a?(Prism::DefNode) } or return
          method = site.scopes[depth]
          locals = read.flat_map { |what, node| words?(name, what) ? ReadingVerbs.locals_read(node) : [] }
          written = locals.filter_map { |at, local| local if at == depth }.uniq
          return if written.empty? || !method.parameters

          caller = callers.find { |each| calls_in_game?(each, method.name) } or return
          frame = scene_initialize_frame(caller)
          setup = frame ? frame.found : Source.tree_of(@ruby_compiler_setup)
          calls = ReadingVerbs.setup_calls(caller, method.name, setup)
          calls.product(written).each do |calling, local|
            argument = argument_for(method.parameters, calling.call, local) or next
            note_handed_words(HandedWords.new(place: ReadingVerbs.place_of(caller), node: argument, setup: setup, frame: frame, method_name: method.name))
          end
        end

        def calls_in_game?(location, name)
          RubyCompiler.game_code_path?(location.path) && File.file?(location.path) && !ReadingVerbs.calls_at(location, name).empty?
        end

        # What +call+ writes for the parameter +name+ of +parameters+, or nil where the line does
        # not show which.
        def argument_for(parameters, call, name)
          written = call.arguments&.arguments
          return if !written || written.any?(Prism::SplatNode)

          keywords, positional = written.partition { |each| each.is_a?(Prism::KeywordHashNode) }
          at = [*parameters.requireds, *parameters.optionals].index { |each| each.respond_to?(:name) && each.name == name }
          return positional[at] if at

          keywords.flat_map(&:elements).find { |pair| pair.is_a?(Prism::AssocNode) && written_key(pair.key) == name }&.value
        end

        # Words that a method of the game's makes, where it reads a field that play writes. A line
        # that follows its numbers shows them as they change.
        def read_by_method(words)
          return if words.followed

          nodes_under(words.node) { |each| each.is_a?(Prism::CallNode) }.each do |call|
            object = object_asked(call) or next
            method_name, field = field_read_in_method(object, call.name, Set.new)
            return ReadByMethod.new(place: words.place, method_name: method_name, name: field) if field
          end
          nil
        end

        # The object that +call+ asks: the one setup runs on, or one that a name of setup holds.
        # Nil for any other, which is not followed.
        def object_asked(call)
          case call.receiver
          when nil, Prism::SelfNode then argument_binding.receiver
          when Prism::LocalVariableReadNode then held_by_name(call.receiver) if argument_binding.local_variables.include?(call.receiver.name)
          when Prism::InstanceVariableReadNode then held_by_name(call.receiver)
          end
        end

        # [method, field] where the method +name+ of +object+, or one that it asks of itself, reads
        # a field that play writes. +seen+ holds the methods already read.
        def field_read_in_method(object, name, seen)
          return unless seen.add?(name) && Kernel.instance_method(:respond_to?).bind_call(object, name, true)

          if (field = field_read(object, name))
            return ([name, field] if @ruby_compiler_places.played_field?(object, field))
          end

          method = Kernel.instance_method(:method).bind_call(object, name) # only to find its source
          file = method.source_location&.first
          # A method of Ruby's own (`<internal:array>`, as `map` is under YJIT) has no file to read.
          return unless file && RubyCompiler.game_code_path?(file) && File.file?(file)

          body = Source.method_tree(method, blocks: true).node
          read = nodes_under(body) { |each| each.is_a?(Prism::InstanceVariableReadNode) }.find { |each| @ruby_compiler_places.played_field?(object, each.name) }
          return [name, read.name] if read

          asked = nodes_under(body) { |each| each.is_a?(Prism::CallNode) && (each.receiver.nil? || each.receiver.is_a?(Prism::SelfNode)) }
          asked.each do |call|
            method_name, field = field_read_in_method(object, call.name, seen)
            # A reader hands the field on, so the method that asks it is the one that reads.
            return [field_read(object, call.name) ? name : method_name, field] if field
          end
          nil
        rescue Refused
          nil # a method whose source the compiler cannot read
        end

        def raise_words_not_followed!(words)
          reads = played_reads(words.setup, words.node).map { |read| "`#{read}`" }.join(" and ")
          raise Refused.at(words.place, "`draw_text` given words that read #{reads}, which the game changes, in a form that the line cannot follow,",
                           why: "The line reads its words again on each frame.",
                           fix: "To fix this, write a number in the call, as in `\"HP \#{hp}\"`. To pick a word, write one " \
                                "`draw_text` line for each word, each under its own test, in a `scene`.")
        end

        # The reads in +node+, a part of +setup+, that the game changes, as written: the innermost
        # of each, so `names[pick]` gives `pick`.
        def played_reads(setup, node)
          inner = node.compact_child_nodes.flat_map { |child| played_reads(setup, child) }.uniq
          return inner unless inner.empty? && read_of_setup?(setup, node) && played_read?(setup, node)

          [node.slice]
        end

        # Is +node+, written in setup, a read of a name that setup can see, or of a field or an item
        # of one (`row.title`, `names[1]`)? A local of a block inside setup is in no frame.
        #
        # A line outside the game block is false too: a game written inside a method can make its
        # words there, and play changes nothing that such a line reads.
        def read_of_setup?(setup, node)
          return false unless read_chain?(node)

          site = ReadingVerbs.site_of(setup.file, node)
          setup_depth = site.scopes.index { |scope| ReadingVerbs.same_node?(scope, setup.node) }
          !setup_depth.nil? && ReadingVerbs.locals_read(node).none? { |depth, _local| depth < setup_depth }
        end

        def read_chain?(node)
          case node
          when Prism::LocalVariableReadNode, Prism::InstanceVariableReadNode then true
          when Prism::CallNode then node.block.nil? && !RUNNING_CALLS.include?(node.name) && !node.receiver.nil? && read_chain?(node.receiver)
          else false
          end
        end

        def played_read?(setup, node)
          held = held_by_name(node)
          return true if (held.is_a?(Array) || held.is_a?(Hash)) && changed_by_play?(held)

          walked_changed_by_play?(setup, node)
        end

        def walked_changed_by_play?(setup, node)
          mark = undo_mark
          given = walking_whole { setup_walk(ReadingVerbs.site_of(setup.file, node), setup.file, argument_binding).setup_argument(node) }
          recorded_since?(mark.statements) || changed_by_play?(given)
        rescue Refused
          false # a form the walk does not build says nothing of what the game changes
        ensure
          undo_to(mark)
        end

        # What setup holds by the name +node+ reads, or nil where +node+ reads no name.
        def held_by_name(node)
          case node
          when Prism::LocalVariableReadNode then ReadingVerbs.local_held(argument_binding, node.name)
          when Prism::InstanceVariableReadNode then Places.field_start(argument_binding.receiver, node.name)
          end
        end

        # Is +given+, what a walk of a read gave, something the game changes? An Array or a Hash
        # setup made is itself, so the places are asked whether the game changes it.
        def changed_by_play?(given)
          case given
          when Array then given.any? { |item| Kinds.played?(item) } || @ruby_compiler_places.changed_array?(given)
          when Hash then !@ruby_compiler_places.played_in(@ruby_compiler_places.reach([[given, [:hash]]])).nil?
          else Kinds.played?(given) || given.is_a?(DSL::TextWithNumbers)
          end
        end

        def made_from_changed_name(words)
          reads = nodes_under(words.node) { |each| each.is_a?(Prism::LocalVariableReadNode) || each.is_a?(Prism::InstanceVariableReadNode) }
          reads.each do |read|
            # A name the line follows shows what the game does with it.
            next unless read_of_setup?(words.setup, read) && holds_words?(held_by_name(read)) && !played_read?(words.setup, read)

            scope = read.is_a?(Prism::LocalVariableReadNode) ? ReadingVerbs.site_of(words.setup.file, read).scopes[read.depth] : words.setup.node
            write = writes_above(scope, read.name, words.node).max_by { |each| each.location.start_offset } or next
            name = played_reads(words.setup, item_taken(value_written(write, read.name), key_taken(words.node, read))).first
            return MadeFromChangedName.new(place: words.place, made_on: write.location.start_line, name: name) if name
          end
          nil
        end

        # Is +held+ a String, or an Array, a Hash or a Struct with one in it?
        def holds_words?(held)
          case held
          when String then true
          when Array, Hash, Struct then held.to_a.flatten.any? { |each| holds_words?(each) }
          else false
          end
        end

        # What the line +write+ sets +name+ to: in `a, *b, c = 1, 2, score` the item of its own.
        def value_written(write, name)
          items = write.value.elements if write.is_a?(Prism::MultiWriteNode) && write.value.is_a?(Prism::ArrayNode)
          return write.value unless items && items.none?(Prism::SplatNode)

          sets_name = ->(each) { each.respond_to?(:name) && each.name == name }
          at = write.lefts.index(&sets_name)
          return items[at] || write.value if at

          at = write.rights.index(&sets_name)
          at && items.size >= write.lefts.size + write.rights.size ? items[items.size - write.rights.size + at] : write.value
        end

        # The key, written out, that +node+ takes one item of +read+ by (`h[:b]`), or nil.
        def key_taken(node, read)
          call = nodes_under(node) { |each| each.is_a?(Prism::CallNode) && each.name == :[] && each.receiver.equal?(read) }.first
          keys = call&.arguments&.arguments
          written_key(keys.first) if keys&.one?
        end

        def written_key(node)
          case node
          when Prism::IntegerNode then node.value
          when Prism::SymbolNode then node.unescaped.to_sym
          when Prism::StringNode then node.unescaped
          end
        end

        # The item at +key+ of +value+, an Array or a Hash written out, or +value+ where the line
        # does not show which item that is.
        def item_taken(value, key)
          case value
          when Prism::ArrayNode
            (key.is_a?(Integer) && value.elements.none?(Prism::SplatNode) && value.elements[key]) || value
          when Prism::HashNode
            pair = value.elements.all?(Prism::AssocNode) && value.elements.find { |each| !key.nil? && written_key(each.key) == key }
            pair ? pair.value : value
          else value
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

        def covers?(outer, inner)
          outer.location.start_offset <= inner.location.start_offset && inner.location.end_offset <= outer.location.end_offset
        end

        def tests_around(body, target)
          return [] unless body

          ReadingVerbs.tested(body) { |node| ReadingVerbs.same_node?(node, target) }.map(&:last)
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

          held = walked_value(over, setup.file)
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
