# frozen_string_literal: true

require "prism"

module VBlank
  module RubyCompiler
    # Whether the words `draw_text` is given in setup can ever change. Setup runs one time, so words
    # made from a number the game changes would show the number as it was, with nothing to tell the
    # author. So the build shows such words only where it can prove they are fixed, and the proof is
    # one rule, the same for a local, an instance variable, a parameter, a local closed over from
    # outside the game block and a part's own field:
    #
    # A name is fixed when it is written once in all the code that can write it, that write is in
    # straight-line code (under no test, loop, block or `rescue`), and its right side is fixed by
    # this same rule. A String, a Symbol or a number written out is fixed, and so is a constant.
    # An interpolation and a ternary are fixed when every part, the test too, is. A line of setup
    # that changes a name where it is (`names << "TWO"`, `title.upcase!`) is one more line of
    # setup: the words are those the name holds where they are drawn. A read of
    # anything else is not: a method's answer, a Struct's field (a row of a constant aside), a
    # copy of one. A parameter is fixed when each argument handed to it is: by the `scene` line
    # for a scene class's own `initialize`, by `super` for a parent's, by `new` for a part's, with
    # its default where nothing is handed. What the build cannot read is not fixed.
    #
    # The values the rule allows are compared with what Ruby holds at the line, so words changed by
    # a road the rule does not read are refused too.
    #
    # Method: online partial evaluation (Jones, Gomard and Sestoft). Ours proves only a name
    # written once, since a wrong answer shows old words with nothing told.
    class FixedWords
      # Where a node is read: its file, the scopes around it innermost first, the modules it is
      # written in, and the class whose object runs it, nil for the game block.
      Place = Data.define(:file, :scopes, :nesting, :object_class)

      # A line that writes an instance variable, and whether it is straight-line code.
      FieldWrite = Data.define(:node, :place, :straight)

      # An `initialize` written with `def`: its node, its file, the modules it is written in, and
      # the scopes of a line of it.
      Definition = Data.define(:node, :file, :nesting, :scopes)

      # A call that hands arguments to an `initialize`: a `scene` line, a `new` or a `super`.
      # +offset+ is how many arguments come before the first parameter's (a `scene` line's class).
      Handing = Data.define(:call, :place, :offset)

      # A line that changes a name where it is, and the nodes it is written under, outermost first.
      Change = Data.define(:node, :above)

      # A line of setup the proof took to be one that setup runs, in +file+: a change of a name, or
      # a call that hands words to an `initialize`. A test around it may still be one the game
      # changes (ReadingVerbs::SetupWordTests).
      Taken = Data.define(:node, :file, :change)

      # The verbs of a handle that run their block as the game plays.
      HANDLE_BLOCKS_PLAYED = %i[on_tick scroll_each_row].freeze

      # The nodes whose parts run only sometimes, or more than one time.
      SOMETIMES = [Prism::IfNode, Prism::UnlessNode, Prism::CaseNode, Prism::CaseMatchNode, Prism::AndNode, Prism::OrNode,
                   Prism::WhileNode, Prism::UntilNode, Prism::ForNode, Prism::BlockNode, Prism::LambdaNode,
                   Prism::RescueNode, Prism::RescueModifierNode].freeze

      FIELD_WRITES = [Prism::InstanceVariableWriteNode, Prism::InstanceVariableTargetNode, Prism::InstanceVariableOperatorWriteNode,
                      Prism::InstanceVariableOrWriteNode, Prism::InstanceVariableAndWriteNode].freeze

      # The methods that add to or change an Array, a Hash or a String where it is.
      ADDING_CALLS = %i[<< push unshift prepend insert concat replace store merge! update clear setbyte].freeze

      # The methods that take from an Array, a Hash or a String, or put into it in other ways, asked
      # only of a line that changes a name (#changes_of). A String's `delete` gives a copy, so
      # these are not writes where a read is proved (.writes_into?).
      REMOVING_CALLS = %i[pop shift delete delete_at delete_if keep_if fill append].freeze

      # The writes of a field or an item that are not calls: `a.b += 1`, `a[0] ||= 1`, `a.b, c = x`.
      OPERATOR_WRITES = [Prism::CallOperatorWriteNode, Prism::CallAndWriteNode, Prism::CallOrWriteNode,
                         Prism::IndexOperatorWriteNode, Prism::IndexAndWriteNode, Prism::IndexOrWriteNode,
                         Prism::CallTargetNode, Prism::IndexTargetNode].freeze

      # The questions a game asks with no receiver that the build answers one time for all.
      BUILD_QUESTIONS = %i[built_for? built_for_computer? feature?].freeze

      # The operators of Ruby's on numbers and flags the proof works out.
      OPERATORS = %i[! == != < > <= >= + - * / %].freeze

      # The calls that give their receiver's words again, to be changed apart from it (`+"one"`).
      COPYING_CALLS = %i[+@ dup].freeze

      # The most ways the parts of one interpolation may combine before the build gives up.
      MOST_VALUES = 64

      # Every String +value+ is or holds.
      def self.strings_held(value)
        case value
        when String then [value]
        when Array, Struct, Hash then value.to_a.flat_map { |each| strings_held(each) }
        else []
        end
      end

      # What +node+ writes into: the receiver of a set of a field or an item, of an adding call, or
      # of a call that changes a value where it is (`upcase!`).
      def self.written_into(node)
        case node
        when Prism::CallNode
          node.receiver if node.attribute_write? || ADDING_CALLS.include?(node.name) || (node.name.end_with?("!") && node.name != :!)
        when *OPERATOR_WRITES then node.receiver
        end
      end

      # .written_into, and what +node+ takes from (REMOVING_CALLS).
      def self.changed_by(node)
        return node.receiver if node.is_a?(Prism::CallNode) && REMOVING_CALLS.include?(node.name)

        written_into(node)
      end

      # The name of the constant, local or instance variable +node+ is picked from: `CUTS` of
      # `CUTS[:gba].title`.
      def self.picked_from(node)
        node = node.receiver while node.is_a?(Prism::CallNode) && node.receiver
        case node
        when Prism::ConstantReadNode, Prism::ConstantPathNode, Prism::LocalVariableReadNode,
             Prism::InstanceVariableReadNode then node.name
        when Prism::ItLocalVariableReadNode then :it
        end
      end

      # Does a line under +node+ set a field or an item of the constant, local or instance
      # variable +name+, or of something picked from it, or add to it?
      def self.writes_into?(node, name)
        written = written_into(node)
        return true if written && picked_from(written) == name

        node.compact_child_nodes.any? { |child| writes_into?(child, name) }
      end

      # +game_file+ and +game_block+ are the game's own setup, +game_self+ the object its lines run
      # on. +field_played+ answers whether the game changes an instance variable of the object of a
      # class, and +row_read+ gives what Ruby holds where a node reads a row of a constant.
      def initialize(game_file:, game_block:, game_self:, field_played:, row_read:)
        @game_file = File.expand_path(game_file)
        @game_block = game_block
        @game_self = game_self
        @field_played = field_played
        @row_read = row_read
        @reading = {}.compare_by_identity # The nodes being proved, so that a name set from itself ends
        @taken = []
        @changed = false
      end

      # The lines the last #fixed? took to be lines setup runs (Taken).
      attr_reader :taken

      # Is +node+, read at +place+, proved fixed, and is what Ruby holds there, +held+, one of the
      # values the rule allows?
      def fixed?(node, place, held)
        @taken = []
        @changed = false
        values = values_of(node, place) or return false
        return true if @changed # setup made them where they are: they are what it holds

        written = self.class.strings_held(values)

        self.class.strings_held(held).all? { |string| written.include?(string) }
      end

      # The values +node+ can give, or nil where it is not fixed.
      private def values_of(node, place)
        return nil if @reading.key?(node)

        @reading[node] = true
        begin
          values_by_kind(node, place)
        ensure
          @reading.delete(node)
        end
      end

      private def values_by_kind(node, place)
        case node
        when Prism::StringNode then [node.unescaped]
        when Prism::SymbolNode then [node.unescaped.to_sym]
        when Prism::IntegerNode, Prism::FloatNode then [node.value]
        when Prism::TrueNode then [true]
        when Prism::FalseNode then [false]
        when Prism::NilNode then [nil]
        when Prism::ConstantReadNode, Prism::ConstantPathNode then constant_values(node, place)
        when Prism::LocalVariableReadNode then name_values(node.name, place.scopes.fetch(node.depth), place.with(scopes: place.scopes.drop(node.depth)))
        when Prism::InstanceVariableReadNode then field_values(node.name, place)
        when Prism::ArrayNode then array_values(node, place)
        when Prism::InterpolatedStringNode then interpolated_values(node, place)
        when Prism::ParenthesesNode then one_statement_values(node.body, place)
        when Prism::StatementsNode, Prism::EmbeddedStatementsNode, Prism::ElseNode then one_statement_values(node, place)
        when Prism::IfNode then tested_values(node.predicate, [node.statements, node.subsequent], place)
        when Prism::UnlessNode then tested_values(node.predicate, [node.statements, node.else_clause], place)
        when Prism::CallNode then call_values(node, place)
        end
      end

      private def one_statement_values(node, place)
        node = node.statements unless node.is_a?(Prism::StatementsNode) || node.nil?
        values_of(node.body.first, place) if node && node.body.one?
      end

      # A ternary, or an `if` with an `else` used for its value: the test fixed and both sides.
      private def tested_values(test, sides, place)
        return nil unless values_of(test, place)

        sides.reduce([]) do |all, side|
          values = side && one_statement_values(side, place) or return nil
          all | values
        end
      end

      # The one value of an Array written out holds every value its items can give.
      private def array_values(node, place)
        items = node.elements.reduce([]) do |all, element|
          values = values_of(element, place) or return nil
          all.concat(values)
        end
        [items]
      end

      private def interpolated_values(node, place)
        node.parts.reduce([""]) do |made, part|
          values = case part
                   when Prism::StringNode then [part.unescaped]
                   when Prism::EmbeddedStatementsNode then part.statements ? one_statement_values(part, place) : [""]
                   when Prism::EmbeddedVariableNode then values_of(part.variable, place)
                   else values_of(part, place)
                   end
          return nil unless values && made.size * values.size <= MOST_VALUES

          made.product(values).map { |before, after| "#{before}#{after}" }
        end
      end

      # A call is a method's answer, which is not fixed, but for Ruby's plain operators on fixed
      # numbers and flags, what the build is asked (`built_for?`), and a field of a constant's row.
      private def call_values(node, place)
        if node.receiver.nil?
          asked = BUILD_QUESTIONS.include?(node.name) && node.arguments&.arguments.to_a.all? { |argument| ReadingVerbs.literal?(argument) }
          return asked ? [true, false] : nil
        end
        return nil unless node.block.nil?
        return operator_values(node, place) if OPERATORS.include?(node.name)
        return values_of(node.receiver, place) if COPYING_CALLS.include?(node.name) && node.arguments.nil?

        row_values(node, place) if node.arguments.nil?
      end

      private def operator_values(node, place)
        operands = [node.receiver, *node.arguments&.arguments].map { |each| values_of(each, place) or return nil }
        return nil if operands.flatten(1).any? { |value| value.is_a?(String) } || operands.map(&:size).reduce(:*) > MOST_VALUES

        first, *rest = operands
        first.product(*rest).map { |value, other| apply_operator(node.name, value, other) or return nil }.map(&:first).uniq
      end

      # [what Ruby's operator +name+ gives], or nil where it raises or is not one of OPERATORS.
      private def apply_operator(name, value, other)
        [case name
         when :! then !value
         when :== then value == other
         when :!= then value != other
         when :< then value < other
         when :> then value > other
         when :<= then value <= other
         when :>= then value >= other
         when :+ then value + other
         when :- then value - other
         when :* then value * other
         when :/ then value / other
         when :% then value % other
         end]
      rescue ArgumentError, NoMethodError, TypeError, ZeroDivisionError
        nil
      end

      # A field of a row of a constant (`CUT.title`, or `here.title` where `here` is picked from a
      # constant): the words written where the constant was made.
      private def row_values(node, place)
        return nil unless from_constant?(node.receiver, place.scopes)

        row = @row_read.call(node.receiver)
        return nil unless (row.is_a?(Struct) || row.is_a?(Data)) && row.to_h.key?(node.name)

        sets = values_set(ReadingVerbs.program(place.file), self.class.picked_from(node)) || []
        written = sets.flat_map { |value| strings_written(value) }
        written.empty? ? [row.to_h[node.name]] : written
      end

      private def constant_values(node, place)
        program = ReadingVerbs.program(place.file)
        return nil unless changed_by_setup_only?(program, node.name, place.file)

        sets = values_set(program, node.name)
        return nil unless sets&.all? { |value| ReadingVerbs.locals_read(value).empty? }

        written = sets.flat_map { |value| strings_written(value) }
        return written unless written.empty?

        held = RefusalRewrite.resolve_constant(node.slice, modules_of(place.nesting), Object)
        [held] unless held.nil?
      end

      # The values of the local +name+ that +scope+ declares; +place+ is a line of +scope+.
      private def name_values(name, scope, place)
        writes = local_writes(scope, name)
        return nil unless changed_by_setup_only?(scope, name, place.file)
        return writes.empty? ? parameter_values(name, scope, place) : nil if parameter_names(scope).include?(name)

        write = writes.first
        return nil unless writes.one? && write.is_a?(Prism::LocalVariableWriteNode) && straight_in?(scope, write)

        values_of(write.value, place)
      end

      # Each node under +scope+ that writes the local +name+ that +scope+ declares.
      private def local_writes(scope, name, node = scope, levels = 0, found = [])
        node.compact_child_nodes.each do |child|
          next if Source::CLOSED_SCOPES.any? { |kind| child.is_a?(kind) }

          writes = Source::LOCAL_NODES.any? { |kind| child.is_a?(kind) } && !child.is_a?(Prism::LocalVariableReadNode)
          found << child if writes && child.name == name && child.depth == levels
          inner = child.is_a?(Prism::BlockNode) || child.is_a?(Prism::LambdaNode) ? levels + 1 : levels
          local_writes(scope, name, child, inner, found)
        end
        found
      end

      private def parameter_names(scope)
        return [] unless scope.respond_to?(:parameters) && scope.parameters.respond_to?(:compact_child_nodes)

        parameter_names_under(scope.parameters)
      end

      private def parameter_names_under(node, found = [])
        found << node.name if node.class.name.end_with?("ParameterNode", "LocalVariableNode") && node.respond_to?(:name)
        node.compact_child_nodes.each { |child| parameter_names_under(child, found) }
        found
      end

      # Is +name+, or a name set to what it holds, added to or changed under +root+?
      private def changed_in_place?(root, name)
        names_holding(root, name).any? { |each| self.class.writes_into?(root, each) }
      end

      private def names_holding(root, name)
        names = [name]
        names.each { |each| names.concat(names_copied_from(root, each) - names) }
        names
      end

      # Is each line under +root+, a node of +file+, that changes +name+, or a name set to what it
      # holds, one that setup runs? Notes each (Taken).
      private def changed_by_setup_only?(root, name, file)
        changes = changes_of(root, names_holding(root, name))
        return false unless changes.all? { |change| run_by_setup?(change) }

        @changed = true unless changes.empty?
        @taken.concat(changes.map { |change| Taken.new(node: change.node, file: file, change: true) })
        true
      end

      private def changes_of(node, names, above = [], found = [])
        into = self.class.changed_by(node)
        found << Change.new(node: node, above: above) if into && names.include?(self.class.picked_from(into))
        node.compact_child_nodes.each { |child| changes_of(child, names, [*above, node], found) }
        found
      end

      # Is +change+ written where setup runs it: in no block of a verb that runs game code, no
      # lambda, and no method but an `initialize`?
      private def run_by_setup?(change)
        lines = [*change.above, change.node]
        lines.each_cons(2).none? do |outer, inner|
          case outer
          when Prism::LambdaNode then !game_block?(outer)
          when Prism::DefNode then outer.name != :initialize
          when Prism::CallNode then inner.equal?(outer.block) && plays_block?(outer) && !game_block?(inner)
          else false
          end
        end
      end

      # Is +node+ the game block itself, which a game may make with `proc` and hand over?
      private def game_block?(node) = ReadingVerbs.same_node?(node, @game_block)

      private def plays_block?(call)
        return %i[lambda proc].include?(call.name) || BlockTakers::GAME_CODE.include?(call.name) if ReadingVerbs.own_call?(call)

        HANDLE_BLOCKS_PLAYED.include?(call.name)
      end

      # The names a line under +node+ sets to what +name+ holds (`v = w`).
      private def names_copied_from(node, name, found = [])
        copies = node.is_a?(Prism::LocalVariableWriteNode) || node.is_a?(Prism::InstanceVariableWriteNode)
        read = copies && node.value
        read_name = read.is_a?(Prism::InstanceVariableReadNode) ? read.name : read && ReadingVerbs.local_read(read)&.last
        found << node.name if read_name == name
        node.compact_child_nodes.each { |child| names_copied_from(child, name, found) }
        found
      end

      # Is +target+ reached from +root+ through no node whose parts run sometimes?
      private def straight_in?(root, target) = straight_to(root, target, true) == true

      private def straight_to(node, target, straight)
        return straight if node.equal?(target)

        node.compact_child_nodes.each do |child|
          sometimes = SOMETIMES.any? { |kind| child.is_a?(kind) } || (child.is_a?(Prism::BeginNode) && !child.rescue_clause.nil?)
          found = straight_to(child, target, straight && !sometimes)
          return found unless found.nil?
        end
        nil
      end

      private def field_values(name, place)
        return nil if @field_played.call(place.object_class, name)

        roots, writes = place.object_class ? object_field_writes(place.object_class, name) : block_field_writes(name)
        return nil unless writes && writes.size == 1 && writes.first.straight
        return nil unless writes.first.node.is_a?(Prism::InstanceVariableWriteNode)
        return nil unless roots.all? { |file, root| changed_by_setup_only?(root, name, file) }

        values_of(writes.first.node.value, writes.first.place)
      end

      # The class and module nodes of the object of +klass+, each [file, node], and each write of
      # +name+ in them, or nil where the build cannot read all the code that can write it.
      private def object_field_writes(klass, name)
        definitions = definitions_of_ancestors(klass) or return nil
        writer = :"#{name.to_s.delete_prefix('@')}="
        written_from_outside = (klass.method_defined?(writer) || klass.private_method_defined?(writer)) && calls?(files_of(klass), writer)
        return nil if written_from_outside || calls?(files_of(klass), :instance_variable_set)

        writes = definitions.flat_map { |file, site| field_writes_in_class(file, site, name, klass) }
        [definitions.map { |file, site| [file, site.call] }, writes]
      end

      # The writes of +name+ in the game block and in the modules the game's object extends.
      private def block_field_writes(name)
        return nil if calls?([@game_file], :instance_variable_set)

        block = ReadingVerbs.site_of(@game_file, @game_block)
        writes = sites_under(block.call, block, FIELD_WRITES).select { |site| site.call.name == name }.map do |site|
          method = site.scopes.take_while { |scope| !scope.equal?(block.call) }.find { |scope| scope.is_a?(Prism::DefNode) }
          FieldWrite.new(node: site.call, place: place_of(@game_file, site, nil), straight: straight_in?(method || block.call, site.call))
        end

        extended = (@game_self.singleton_class.ancestors - VBlank::Builder.ancestors).reject(&:singleton_class?)
        definitions = extended.flat_map { |mod| definitions_of(mod, [@game_file, *method_files(mod)].uniq) }
        writes += definitions.flat_map { |file, site| field_writes_in_class(file, site, name, nil) }
        [[[@game_file, block.call], *definitions.map { |file, site| [file, site.call] }], writes]
      end

      # The writes of +name+ in the class or module node of +definition+, in its methods.
      private def field_writes_in_class(file, definition, name, klass)
        sites_under(definition.call, definition, FIELD_WRITES).filter_map do |site|
          next unless site.call.name == name

          inside = site.scopes.take_while { |scope| !scope.equal?(definition.call) }
          # A write in a nested class, the class body or a `def self.` is another object's.
          next unless inside.size < site.scopes.size && !inside.empty?
          next if inside.any? { |scope| class_like?(scope) }

          method = inside.reverse.find { |scope| scope.is_a?(Prism::DefNode) }
          next if method&.receiver

          FieldWrite.new(node: site.call, place: place_of(file, site, klass), straight: !method.nil? && straight_in?(method, site.call))
        end
      end

      private def class_like?(scope) = Source::CLOSED_SCOPES.any? { |kind| scope.is_a?(kind) } && !scope.is_a?(Prism::DefNode)

      # Each [file, Site] of the class or module nodes of +klass+ and what it takes its methods
      # from, up to Ruby's Object or a scene's base, or nil where one cannot be read.
      private def definitions_of_ancestors(klass)
        written_ancestors(klass).flat_map do |mod|
          files = method_files(mod)
          next [] if files.empty? && !mod.is_a?(Class)

          found = definitions_of(mod, [@game_file, *files].uniq)
          return nil if found.empty?

          found
        end
      end

      private def definitions_of(mod, files)
        files.flat_map do |file|
          found = []
          ReadingVerbs.collect(ReadingVerbs.program(file), [], [], false, found) do |node|
            node.is_a?(Prism::ClassNode) || node.is_a?(Prism::ModuleNode)
          end
          found.select { |site| [site.nesting.first, site.call.constant_path.slice].compact.join("::") == mod.name }
               .map { |site| [file, site] }
        end
      end

      # What an object of +klass+ takes its methods from, up to Ruby's Object or a scene's base,
      # less the modules VBlank puts over a class to watch it.
      private def written_ancestors(klass)
        klass.ancestors.take_while { |mod| mod != Object && mod != DSL::Scene } - InitializeWatch::WRAPPER_MODULES
      end

      private def own_method(mod, name) = InitializeWatch.unwrapped(mod.instance_method(name))

      # The files the methods of +mod+ itself are written in, VBlank's own aside.
      private def method_files(mod)
        names = mod.instance_methods(false) + mod.private_instance_methods(false)
        files = names.filter_map { |name| own_method(mod, name).source_location&.first }
        files.map { |file| File.expand_path(file) }.uniq.reject { |file| library?(file) }
      end

      private def library?(file) = file.start_with?(VBlank::LIBRARY_FOLDER, Source::RUBY_LIBRARY) || !File.file?(file)

      private def files_of(klass)
        [@game_file, *written_ancestors(klass).flat_map { |mod| method_files(mod) }].uniq
      end

      private def calls?(files, name)
        files.any? do |file|
          found = []
          ReadingVerbs.collect(ReadingVerbs.program(file), [], [], false, found) do |node|
            (node.is_a?(Prism::CallNode) && node.name == name) || (node.respond_to?(:write_name) && node.write_name == name)
          end
          !found.empty?
        end
      end

      # The nodes of +kinds+ under +node+, itself a Site's +around+, each a Site.
      private def sites_under(node, around, kinds)
        found = []
        ReadingVerbs.collect(node, around.scopes.reverse, around.nesting.reverse, false, found) do |each|
          kinds.any? { |kind| each.is_a?(kind) }
        end
        found
      end

      private def place_of(file, site, klass) = Place.new(file: file, scopes: site.scopes, nesting: site.nesting, object_class: klass)

      private def modules_of(nesting) = nesting.filter_map { |path| Source.module_named(path) }

      # The values of the parameter +name+ of +scope+: those of an `initialize`, which the build
      # reads the callers of.
      private def parameter_values(name, scope, place)
        return nil unless place.object_class && scope.is_a?(Prism::DefNode) && scope.name == :initialize

        chain = initialize_chain(place.object_class)
        index = chain&.index { |each| each.file == File.expand_path(place.file) && ReadingVerbs.same_node?(each.node, scope) }
        handed_values(name, chain, index, place.object_class) if index
      end

      # The values handed to the parameter +name+ of the +index+th of +chain+ by every call that
      # makes an object of +klass+, or, further along the chain, by each `super` before it.
      private def handed_values(name, chain, index, klass)
        handings = index.zero? ? making_calls_of(klass, chain) : super_calls_of(chain[index - 1], klass)
        return nil if handings.nil? || handings.empty?

        @taken.concat(handings.map { |handing| Taken.new(node: handing.call, file: handing.place.file, change: false) })
        handings.reduce([]) do |all, handing|
          values = one_handing_values(name, chain, index, handing, klass) or return nil
          all | values
        end
      end

      private def one_handing_values(name, chain, index, handing, klass)
        definition = chain[index]
        if handing.call.is_a?(Prism::ForwardingSuperNode)
          caller = chain[index - 1]
          forwarded = forwarded_name(definition.node, caller.node, name)
          return name_values(forwarded, caller.node, handing.place.with(scopes: caller.scopes)) if forwarded

          return default_values(name, definition, klass)
        end

        argument = argument_for(handing.call, definition.node, name, handing.offset)
        return default_values(name, definition, klass) if argument == :default

        values_of(argument, handing.place) if argument
      end

      private def default_values(name, definition, klass)
        list = definition.node.parameters
        param = [*list.optionals, *list.keywords].find { |each| each.name == name }
        return nil unless param.respond_to?(:value)

        values_of(param.value, Place.new(file: definition.file, scopes: definition.scopes, nesting: definition.nesting, object_class: klass))
      end

      # The parameter of +caller+ that a bare `super` hands to the parameter +name+ of +called+.
      private def forwarded_name(called, caller, name)
        theirs = caller.parameters or return nil
        return theirs.keywords.find { |each| each.name == name }&.name if called.parameters.keywords.any? { |each| each.name == name }

        at = [*called.parameters.requireds, *called.parameters.optionals].index { |each| each.respond_to?(:name) && each.name == name }
        at && [*theirs.requireds, *theirs.optionals][at]&.name
      end

      # The node +call+ hands the parameter +name+ of +initialize+, :default where it hands none,
      # or nil where the build cannot tell.
      private def argument_for(call, initialize, name, offset)
        list = initialize.parameters
        written = call.arguments&.arguments || []
        return nil if written.any? { |node| node.is_a?(Prism::SplatNode) || node.is_a?(Prism::ForwardingArgumentsNode) }

        takes_keywords = !list.keywords.empty? || !list.keyword_rest.nil?
        keywords = takes_keywords && written.last.is_a?(Prism::KeywordHashNode) ? written.last.elements : []
        return nil unless keywords.all? { |pair| pair.is_a?(Prism::AssocNode) && pair.key.is_a?(Prism::SymbolNode) }

        if list.keywords.any? { |param| param.name == name }
          value = keywords.find { |pair| pair.key.unescaped.to_sym == name }&.value
          return value.is_a?(Prism::ImplicitNode) ? value.value : value || :default
        end

        at = [*list.requireds, *list.optionals].index { |param| param.respond_to?(:name) && param.name == name }
        at && ((keywords.empty? ? written : written[0...-1])[offset + at] || :default)
      end

      # The `initialize`s an object of +klass+ runs that are written with `def`, the object's own
      # first and then each it reaches by `super`, or nil where one cannot be read.
      private def initialize_chain(klass)
        chain = []
        written_ancestors(klass).each do |mod|
          next unless mod.instance_methods(false).include?(:initialize) || mod.private_instance_methods(false).include?(:initialize)

          file, line = own_method(mod, :initialize).source_location
          next if file.nil? || library?(File.expand_path(file))

          found = []
          ReadingVerbs.collect(ReadingVerbs.program(file), [], [], false, found) do |node|
            node.is_a?(Prism::DefNode) && node.name == :initialize && node.location.start_line == line
          end
          return nil unless found.one?

          site = found.first
          chain << Definition.new(node: site.call, file: File.expand_path(file), nesting: site.nesting, scopes: [site.call, *site.scopes])
        end
        chain
      end

      # Every call that makes an object of +klass+: a `scene` line for a scene class, else `new`.
      # Nil where one names its class in a way the build cannot read.
      private def making_calls_of(klass, chain)
        scene = klass < DSL::Scene
        [@game_file, *chain.map(&:file)].uniq.flat_map do |file|
          found = []
          ReadingVerbs.collect(ReadingVerbs.program(file), [], [], false, found) do |node|
            node.is_a?(Prism::CallNode) && node.name == (scene ? :scene : :new) && (scene ? ReadingVerbs.own_call?(node) : !node.receiver.nil?)
          end

          found.filter_map do |site|
            named = scene ? site.call.arguments&.arguments&.first : site.call.receiver
            next if scene && named.is_a?(Prism::SymbolNode) # A scene written as a block
            return nil if scene && !(named && ReadingVerbs.constants_alone?(named))
            next unless ReadingVerbs.constants_alone?(named)
            next unless RefusalRewrite.resolve_constant(named.slice, modules_of(site.nesting), Object).equal?(klass)

            Handing.new(call: site.call, place: place_of(file, site, lexical_class(site)), offset: scene ? 1 : 0)
          end
        end
      end

      # The class whose method a Site is written in, nil outside any method.
      private def lexical_class(site)
        method = site.scopes.index { |scope| scope.is_a?(Prism::DefNode) } or return nil
        written = site.scopes.drop(method).find { |scope| scope.is_a?(Prism::ClassNode) }
        written && Source.module_named(site.nesting.first)
      end

      private def super_calls_of(definition, klass)
        around = ReadingVerbs::Site.new(call: definition.node, scopes: definition.scopes.drop(1), nesting: definition.nesting, walked: false)
        sites_under(definition.node, around, [Prism::SuperNode, Prism::ForwardingSuperNode]).map do |site|
          Handing.new(call: site.call, place: place_of(definition.file, site, klass), offset: 0)
        end
      end

      # Is +node+ a constant, something picked from one with written arguments and a block that
      # reads only the build, or a local that each line of its scope sets to one of those? Nothing
      # made with `new`, and nothing the game writes into (`CUT.title = ...`, `CUTS[:z] = ...`).
      private def from_constant?(node, scopes)
        case node
        when Prism::ConstantReadNode, Prism::ConstantPathNode then !self.class.writes_into?(scopes.last, node.name)
        when Prism::CallNode
          node.receiver && node.name != :new && from_constant?(node.receiver, scopes) &&
            (node.arguments.nil? || node.arguments.arguments.all? { |argument| ReadingVerbs.literal?(argument) }) &&
            (node.block.nil? || (node.block.is_a?(Prism::BlockNode) && reads_only_build_facts?(node.block)))
        when Prism::LocalVariableReadNode then local_from_constant?(node, scopes)
        else false
        end
      end

      # Does each line of the scope of the local +node+ reads set it from a constant?
      private def local_from_constant?(node, scopes)
        scope = scopes.fetch(node.depth)
        writes = local_writes(scope, node.name)
        !writes.empty? && !changed_in_place?(scope, node.name) && writes.all? do |write|
          write.is_a?(Prism::LocalVariableWriteNode) && from_constant?(write.value, scopes.drop(node.depth))
        end
      end

      # Does +node+, inside a block, read only the block's own names, constants and what the build
      # is told (`built_for?`)? Then it picks the same row on every pass.
      private def reads_only_build_facts?(node)
        case node
        when Prism::LocalVariableReadNode then node.depth.zero?
        when Prism::InstanceVariableReadNode, Prism::GlobalVariableReadNode, Prism::SelfNode then false
        when Prism::CallNode
          (node.receiver || BUILD_QUESTIONS.include?(node.name)) &&
            node.compact_child_nodes.all? { |child| reads_only_build_facts?(child) }
        else node.compact_child_nodes.all? { |child| reads_only_build_facts?(child) }
        end
      end

      # The values the lines under +node+ set the constant +name+ to, each a node, or nil where a
      # line sets it another way (`||=`, `a, b =`).
      private def values_set(node, name, found = [])
        ReadingVerbs.each_in_scopes(node, []) do |child, _scopes|
          next unless child.respond_to?(:name) && child.name == name && child.class.name.match?(/Constant\w*(Write|Target)Node\z/)
          return nil unless child.is_a?(Prism::ConstantWriteNode)

          found << child.value
        end
        found
      end

      private def strings_written(node)
        return [node.unescaped] if node.is_a?(Prism::StringNode)

        node.compact_child_nodes.flat_map { |child| strings_written(child) }
      end
    end
  end
end
