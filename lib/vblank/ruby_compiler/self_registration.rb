# frozen_string_literal: true

module VBlank
  module RubyCompiler
    # Where the class of an object stores `self` in its own `initialize`, and so which places that
    # outlive the object can only hold it because it put itself there.
    #
    # An object a scene's `initialize` made that something outside the scene still holds is either
    # the scene's own or one `initialize` was handed back. When every place that holds it is one
    # its class puts `self` into, unconditionally, in its own `initialize` (`Enemy.all << self`,
    # `by_name[name] = self`, `@@current = self`), the object can only have got there by being
    # made, so Ruby makes a new one each time the scene is made and `start_over` puts back what
    # `initialize` made.
    #
    # Any other way a place came to hold the object is unsure: `start_over` cannot tell whether
    # making the scene again gives a new object or hands back the one kept there. How a line is
    # written cannot settle that, so only a store of `self` that always runs is taken as proof,
    # and only for the place it stores into.
    #
    # ### What counts as a store of `self`
    #
    # - `self` given to `[]=`, `<<`, `push` or `store` (the last argument of `[]=` and `store`),
    #   which stores into what the call's receiver names;
    # - `self` as the value of a class variable or global variable write.
    #
    # A field of the object itself (`@me = self`) is not one: it is not outside the object. A store
    # that sits under an `if`, `unless`, `&&`, `||`, a ternary, `case`, a loop, a block, a `rescue`
    # or after a `return` may never run, so it proves nothing.
    #
    # ### What a store names
    #
    # The receiver's last name and, where it is written, the constant it is read from:
    # `KeptNamed.by_name` is `by_name` of `KeptNamed`, `Thread.current[:key]` is the thread's
    # `:key`, `@@all` and `$all` are themselves. A store whose place cannot be told (a key worked
    # out, a receiver that is a local variable) names none.
    #
    # ### Cost
    #
    # The file that holds an `initialize` is read once, by Prism, and only when something asks
    # about an object that a slot reaches. A game with no state kept outside its objects never
    # asks. The reading is kept for the life of the Ractor, by file and the file's change time and
    # size.
    module SelfRegistration
      # A place a store goes into: +kind+ is :global, :class_variable, :thread or :member; +holder+
      # is the constant the member is read from (text, nil where not written); +name+ is the
      # variable, the thread key or the member's name.
      Target = Data.define(:kind, :holder, :name) do
        # Is +slot+ (a MemoSlots::Slot) the place this store goes into?
        def into?(slot)
          case kind
          when :global then slot.holder == :global && slot.name.to_s == name
          when :class_variable then slot.name.to_s == name
          when :thread then slot.holder == :thread && slot.name.to_s == name
          else member_slot?(slot)
          end
        end

        private

        def member_slot?(slot)
          return false if slot.holder.is_a?(Symbol) || slot.name.to_s.delete_prefix("@") != name

          holder.nil? || holder_named?(Module.instance_method(:name).bind_call(slot.holder).to_s)
        end

        def holder_named?(full_name) = full_name == holder || full_name.end_with?("::#{holder}")
      end

      STORING_CALLS = %i[[]= << push store].freeze
      private_constant :STORING_CALLS

      # Whether every slot of +slots+ is a place the `initialize` that runs when +object+ is made
      # stores `self` into, always. False where it is not written in Ruby or not found.
      def self.registered_in_all?(object, slots)
        targets = stores_of(object)
        slots.all? { |slot| targets.any? { |target| target.into?(slot) } }
      end

      # The Targets the `initialize` of +object+'s class always stores `self` into.
      def self.stores_of(object)
        kind = Kernel.instance_method(:class).bind_call(object)
        file, line = kind.instance_method(:initialize).source_location
        return [] unless file

        of_file(file).fetch(line, [])
      rescue TypeError, NameError, SystemCallError
        []
      end

      # The Targets of each `def initialize` of +path+, by the line it starts on.
      def self.of_file(path)
        files = (Ractor.current[:self_registration_files] ||= {})
        stamp = File.stat(path).then { |stat| [stat.mtime, stat.size] }
        cached = files[path]
        return cached.last if cached && cached.first == stamp

        found = read(path)
        files[path] = [stamp, found]
        found
      end

      # Reads +path+ with Prism. Counted by the cost tests, which count the files read.
      def self.read(path)
        stores = {}
        Prism.parse_file(path).value.accept(Initializes.new(stores))
        stores
      end

      # Collects the Targets of every `def initialize`, by its line.
      class Initializes < Prism::Visitor
        def initialize(stores)
          super()
          @stores = stores
        end

        def visit_def_node(node)
          @stores[node.location.start_line] = Stores.of_body(node.body) if node.name == :initialize && node.body
          super
        end
      end
      private_constant :Initializes

      # Finds the stores of `self` in one method body that always run, and stops at a `def` inside.
      class Stores < Prism::Visitor
        # The Targets of the body's statements, up to the first one that may leave the method.
        def self.of_body(body)
          stores = new
          statements = body.is_a?(Prism::StatementsNode) ? body.body : [body]
          statements.each do |statement|
            statement.accept(stores)
            break if stores.leaves?(statement)
          end
          stores.targets
        end

        attr_reader :targets

        def initialize
          super
          @targets = []
          @maybe = 0
        end

        # Does +statement+ hold a `return`, which may end the method before the next statement?
        def leaves?(statement)
          finder = Leaves.new
          statement.accept(finder)
          finder.found
        end

        def visit_def_node(_node); end

        def visit_if_node(node) = maybe { super }
        def visit_unless_node(node) = maybe { super }
        def visit_and_node(node) = maybe { super }
        def visit_or_node(node) = maybe { super }
        def visit_case_node(node) = maybe { super }
        def visit_case_match_node(node) = maybe { super }
        def visit_while_node(node) = maybe { super }
        def visit_until_node(node) = maybe { super }
        def visit_for_node(node) = maybe { super }
        def visit_rescue_node(node) = maybe { super }
        def visit_rescue_modifier_node(node) = maybe { super }
        def visit_block_node(node) = maybe { super }
        def visit_lambda_node(node) = maybe { super }

        def visit_begin_node(node)
          node.rescue_clause || node.ensure_clause ? maybe { super } : super
        end

        def visit_call_node(node)
          note(call_target(node)) if STORING_CALLS.include?(node.name) && stores_self?(node)
          super
        end

        def visit_class_variable_write_node(node)
          note(Target.new(kind: :class_variable, holder: nil, name: node.name.to_s)) if node.value.is_a?(Prism::SelfNode)
          super
        end

        def visit_global_variable_write_node(node)
          note(Target.new(kind: :global, holder: nil, name: node.name.to_s)) if node.value.is_a?(Prism::SelfNode)
          super
        end

        private

        def maybe
          @maybe += 1
          yield
        ensure
          @maybe -= 1
        end

        def note(target) = (@targets << target if target && @maybe.zero?)

        def stores_self?(node)
          given = node.arguments&.arguments || []
          %i[[]= store].include?(node.name) ? given.last.is_a?(Prism::SelfNode) : given.any?(Prism::SelfNode)
        end

        # What the receiver of a storing call names, nil where it cannot be told.
        def call_target(node)
          receiver = node.receiver
          return thread_key(receiver, node.arguments&.arguments&.first) if node.name == :[]= && thread?(receiver)

          place_named_by(receiver)
        end

        def place_named_by(receiver)
          case receiver
          when Prism::GlobalVariableReadNode then Target.new(kind: :global, holder: nil, name: receiver.name.to_s)
          when Prism::ClassVariableReadNode then Target.new(kind: :class_variable, holder: nil, name: receiver.name.to_s)
          when Prism::ConstantReadNode, Prism::ConstantPathNode
            Target.new(kind: :member, holder: nil, name: constant_tail(receiver))
          when Prism::CallNode then call_place(receiver)
          end
        end

        def call_place(call)
          if call.name == :[] && thread?(call.receiver)
            thread_key(call.receiver, call.arguments&.arguments&.first)
          elsif call.receiver && call.arguments.nil?
            Target.new(kind: :member, holder: constant_text(call.receiver), name: call.name.to_s)
          end
        end

        def thread?(node)
          node.is_a?(Prism::CallNode) && node.name == :current && constant_text(node.receiver) == "Thread"
        end

        def thread_key(_receiver, key)
          Target.new(kind: :thread, holder: nil, name: key.unescaped) if key.is_a?(Prism::SymbolNode) || key.is_a?(Prism::StringNode)
        end

        def constant_text(node)
          return unless node.is_a?(Prism::ConstantReadNode) || node.is_a?(Prism::ConstantPathNode)

          node.full_name
        rescue Prism::ConstantPathNode::DynamicPartsInConstantPathError, Prism::ConstantPathNode::MissingNodesInConstantPathError
          nil
        end

        def constant_tail(node) = constant_text(node)&.split("::")&.last || node.name.to_s
      end
      private_constant :Stores

      # Looks for a `return` in a statement, not inside a `def` of its own.
      class Leaves < Prism::Visitor
        attr_reader :found

        def initialize
          super
          @found = false
        end

        def visit_def_node(_node); end

        def visit_return_node(_node)
          @found = true
        end
      end
      private_constant :Leaves
    end
  end
end
