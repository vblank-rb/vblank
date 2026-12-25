# frozen_string_literal: true

module VBlank
  module RubyCompiler
    # Numbers setup hands on that the game changes later, which the part given one keeps as Ruby does.
    #
    # Setup is real Ruby, so `Ball.new(selection: @menu.selection)` gives the ball the number the
    # menu holds while the game is built, and the ball keeps it. The game then changes the menu's
    # `selection` as it plays, and the ball does not follow. Ruby has always done this, but a game
    # written for an older VBlank that read the line as a link between the two places had the ball
    # follow the menu, and its picture changes with nothing said. A short tape may never press the
    # button that shows it.
    #
    # ### How it is found
    #
    # The rule reads trees and objects when the last build is done, and watches nothing while setup runs: a
    # trace on every call costs a setup that unpacks data many times what plain Ruby takes, and
    # `test_setup_trace_cost.rb` holds setup to that.
    #
    # It reads the lines setup runs: the game block, the `initialize` of each class that made an object in
    # setup (a scene class's and a part's), and the methods of the same class that those lines call with no
    # receiver (`declare`, which `initialize` calls). In them it looks for a call with a receiver and no
    # arguments (`@menu.selection`) that is handed on whole: an argument of `new`, a setter or `<<` and its
    # relatives, or the right side of an assignment, alone or in an Array or a Hash that is handed on. The
    # receiver must be an instance variable of the game block or of the part, or a local of the game block,
    # so that the object can be found now. If the reader answers a whole number or a fraction held in a field,
    # and the game changes that field (Places#played_field?), the line is reported.
    #
    # A line that works the number out (`@menu.selection + 1`), compares it or only tests it is no
    # hand-over. A line that means the number it has now writes `.dup` after it (`@menu.selection.dup`),
    # which is one more call and so no hand-over either. The warning says so.
    #
    # ### What the rule cannot see
    #
    # - A receiver that is a parameter or a local of a method, a call (`@a.b.c`) or a constant: the object is
    #   not known when the build is done.
    # - A field read as `@selection` in setup, which is no call.
    # - A reader whose body does more than read one field, and a Struct's or a Data's member.
    # - A line inside a block (`3.times { ... }`), which may be per-frame code as a game verb's block is.
    # - A method that another class's `initialize` calls, or that a method of a game's calls with a receiver.
    # - A part made as the game plays: it reads the number then, as the game plays.
    # - The number shown is the one the field holds when setup ends. Where setup changes the field after the
    #   line, it is not the number the part was given.
    #
    # Method: our own. An older VBlank let a game read a copy of a number as a link to it, and
    # nothing read has to tell a game of such a change.
    class ChangingNumbers
      # One line that hands on a number its game changes: +place+ is "game.rb:12", +written+ the call as written
      # ("@menu.selection") and +value+ the number it held. +made+ is what was handed it: "part",
      # or "scene" for a number on a `scene` line (ReadingVerbs#scene_numbers_handed_on).
      HandedOn = Data.define(:place, :written, :value, :made)

      # The words of a call that keep what they are given.
      KEEPING_CALLS = %i[new << push append unshift prepend add insert store].freeze

      # Containers a number can be handed on inside.
      CONTAINERS = [Prism::ArrayNode, Prism::HashNode, Prism::KeywordHashNode].freeze

      WRITES = [Prism::LocalVariableWriteNode, Prism::InstanceVariableWriteNode, Prism::GlobalVariableWriteNode,
                Prism::ClassVariableWriteNode, Prism::ConstantWriteNode, Prism::LocalVariableOrWriteNode,
                Prism::InstanceVariableOrWriteNode, Prism::MultiWriteNode].freeze

      # Nodes that hold code run later, or as the game plays, which the scan leaves alone.
      OWN_CODE = [Prism::BlockNode, Prism::LambdaNode, Prism::DefNode].freeze

      READERS = %i[attr_reader attr_accessor].freeze

      # The pieces of a build the rule reads: its +places+ (Places), the game block +setup+ (a Proc, or nil) and the
      # +binding+ it ran in (nil if it never ran), the builder +game+ whose fields the block names, and +made+, the
      # objects whose `initialize` ran in setup.
      def initialize(places:, setup:, binding:, game:, made:)
        @places = places
        @setup = setup
        @binding = binding
        @game = game
        @made = made
        @trees = {}
        @found = {}
      end

      # Each line that hands on a number the game changes.
      def handed_on
        scan_game_block
        by_class = @made.group_by(&:class)
        by_class.each_key { |kind| scan_class(kind, instances_of(kind, by_class)) }
        @found.values
      end

      private

      def scan_game_block
        return unless @setup

        found = Source.tree_of(@setup)
        handed_calls(found.node) { |call| report(found.file, call, receivers_of_game_block(call.receiver)) }
      rescue Refused
        nil
      end

      # Scans the `initialize` of +kind+ and each method of it that a scanned method calls with no receiver.
      # +instances+ are the made objects of +kind+, found once: setup can make many thousands, and each method
      # scanned reads them.
      def scan_class(kind, instances)
        scanned = []
        queue = [initialize_of(kind)].compact
        until queue.empty?
          method = queue.shift
          next if scanned.include?(method)

          scanned << method
          found = def_found(method) or next
          handed_calls(found.node) { |call| report(found.file, call, instances.filter_map { |object| field_object(object, call.receiver) }) }
          queue.concat(self_calls(found.node).filter_map { |name| game_method(kind, name) })
        end
      end

      # The made objects of +kind+, subclasses too, in the order setup made them. +by_class+ holds
      # them by exact class, so a class with no subclass among them is read from it at once. Setup
      # can make millions of objects (a data pack's unpacking does), and a pass over all of them
      # for each class is far too many.
      def instances_of(kind, by_class)
        within = by_class.keys.select { |made_kind| made_kind <= kind }
        return by_class.fetch(within.first) if within.one?

        @made.select { |object| within.include?(object.class) }
      end

      def initialize_of(kind) = kind.private_method_defined?(:initialize) ? InitializeWatch.written_initialize(kind) : nil

      def game_method(kind, name) = kind.method_defined?(name) || kind.private_method_defined?(name) ? InitializeWatch.unwrapped(kind.instance_method(name)) : nil

      def def_found(method)
        path, = method.source_location
        return nil unless path && game_file?(path)

        Source.method_tree(method)
      rescue Refused
        nil
      end

      # The names of the methods +node+ calls with no receiver.
      def self_calls(node, found = [])
        found << node.name if node.is_a?(Prism::CallNode) && (node.receiver.nil? || node.receiver.is_a?(Prism::SelfNode))
        node.compact_child_nodes.each { |child| self_calls(child, found) }
        found
      end

      def game_file?(path) = File.file?(path) && SetupNotice::LIBRARY_FOLDERS.none? { |folder| path.start_with?(folder) }

      # Yields each call under +node+ that has a receiver and no arguments and is handed on whole. A block, a
      # lambda or a `def` under it is not entered: the blocks of the game verbs (`game_loop`, `func`, a routine a
      # part declares) are per-frame code, and a line there is read as the game plays.
      def handed_calls(node, ancestors = [], &)
        chain = [node, *ancestors]
        yield(node) if node.is_a?(Prism::CallNode) && node.receiver && node.arguments.nil? && node.block.nil? && handed_whole?(chain)
        node.compact_child_nodes.each { |child| handed_calls(child, chain, &) unless OWN_CODE.any? { |kind| child.is_a?(kind) } }
      end

      # Is the call at the head of +chain+ (it and its ancestors, nearest first) handed on as it is?
      def handed_whole?(chain)
        node, parent = chain
        case parent
        when Prism::AssocNode then parent.value.equal?(node) && handed_whole?(chain.drop(1))
        when Prism::ArgumentsNode then keeping_call?(chain[2])
        when Prism::StatementsNode then parent.body.last.equal?(node) && handed_whole?(chain.drop(1))
        when Prism::ParenthesesNode then handed_whole?(chain.drop(1))
        when *CONTAINERS then handed_whole?(chain.drop(1))
        when *WRITES then true
        else false
        end
      end

      def keeping_call?(call)
        call.is_a?(Prism::CallNode) && (KEEPING_CALLS.include?(call.name) || call.name.end_with?("="))
      end

      # The objects the receiver +node+ of a call in the game block names now.
      def receivers_of_game_block(node)
        case node
        when Prism::InstanceVariableReadNode then [Places.field_start(@game, node.name)]
        when Prism::LocalVariableReadNode
          return [] unless @binding && ReadingVerbs.local_defined?(@binding, node.name)

          [ReadingVerbs.local_held(@binding, node.name)]
        else []
        end
      end

      # What the instance variable +node+ holds in +object+, or nil where +node+ is no instance variable.
      def field_object(object, node)
        node.is_a?(Prism::InstanceVariableReadNode) ? Places.field_start(object, node.name) : nil
      end

      # Notes the line of +call+, written in +file+, for each of +receivers+ whose reader answers a number held in a
      # field that the game changes.
      def report(file, call, receivers)
        receivers.each do |receiver|
          next unless Kernel === receiver # rubocop:disable Style/CaseEquality -- any object

          field = reader_field(receiver, call.name) or next
          value = Places.field_start(receiver, field)
          next unless (value.is_a?(Integer) || value.is_a?(Float)) && @places.played_field?(receiver, field)

          place = "#{File.basename(file)}:#{call.location.start_line}"
          @found[[place, call.slice]] ||= HandedOn.new(place: place, written: call.slice, value: value, made: "part")
        end
      end

      # The field the reader +name+ of +object+ answers: the one `attr_reader` reads, or the one the last line of
      # a method of the game's reads. Nil for any other method.
      def reader_field(object, name)
        return nil unless name.match?(/\A[a-z_]\w*\z/) && object.class.method_defined?(name)

        path, line = InitializeWatch.unwrapped(object.class.instance_method(name)).source_location
        return nil unless path && game_file?(path)

        tree = (@trees[path] ||= Prism.parse_file(path).value)
        case (node = node_starting_at(tree, line, name))
        when Prism::DefNode then last_field_of(node)
        when Prism::CallNode then :"@#{name}"
        end
      end

      def node_starting_at(node, line, name)
        if node.location.start_line == line
          return node if node.is_a?(Prism::DefNode) && node.name == name
          return node if node.is_a?(Prism::CallNode) && READERS.include?(node.name)
        end
        node.compact_child_nodes.each do |child|
          found = node_starting_at(child, line, name)
          return found if found
        end
        nil
      end

      def last_field_of(node)
        body = node.body
        last = body.is_a?(Prism::StatementsNode) ? body.body.last : body
        last.is_a?(Prism::InstanceVariableReadNode) ? last.name : nil
      end
    end
  end
end
