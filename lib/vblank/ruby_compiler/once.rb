# frozen_string_literal: true

module VBlank
  module RubyCompiler
    # Parts made once in per-frame code, mixed into Walk: `once { ... }`, and `@x ||= ...` on an
    # instance variable that no other line sets. A scene's body runs every pass, and Ruby makes a
    # new part each time a line making one runs; these keep the first.
    #
    # The block, or the right side of `||=`, is setup code: it runs as real Ruby the first time the
    # build reaches the line, inside whatever the walk is recording (a scene), so a screen, sprite
    # or routine it declares belongs there. Every pass after gets the same object back. A `once` is
    # keyed by where its block is written and by `self`, so in a method two parts run each part has
    # its own, and its answer is kept even where it is nil, as Ruby's `@once[site] ||= yield` would
    # have it (PerFrameVerbs#made_once). In a method of a part, the block is written `game.once`,
    # `game` being the game's builder the part was handed, and `self` in the block is the part.
    #
    # ### What a once can reach
    #
    # Setup runs the block while building and Ruby runs it on the pass it is first reached, and the
    # two agree unless the block can reach a value the game works out. So before it runs, the block
    # is held to what it can reach (#played_reach): every local, instance variable of `self`,
    # constant, global and class variable its tree names, what each of them holds, and every object
    # those reach, at any depth (Places#reach). If any of that is played, the once is made as the
    # game plays. Where `self` is a part named as `self`, the part is reached too; the builder is
    # never followed, since only code whose `self` it is names its instance variables, and the tree
    # shows those by name. A call that finds a place, a constant or an object by a name or a value
    # given (`send`, `const_get`, `ObjectSpace`) makes it played at once. While the block runs, the
    # game's methods and blocks it enters, and the verbs it asks, are held to the same rule
    # (SetupWatch).
    #
    # Then the block's code, and every method of the game's it can call, is read (OnceAllowList): a
    # once that does anything but make new things out of what it reads (changes a part it did not
    # make, draws, calls what the list does not name) is made as the game plays.
    #
    # The rule asks what the block could read, never what it does read: a block that reaches a
    # played place it never looks at is made as the game plays too, which costs a flag and a test
    # on every pass and never a wrong answer. A place found played only after a once ran builds the
    # game again from the start (RubyCompiler.next_build), and that build's once reaches it.
    #
    # ### Nil until it runs
    #
    # Setup runs the line while building, and Ruby on the pass it is first reached, with nil in @x until
    # then. So what a build holds there is Ruby's answer only on the paths the line is on, which the walk
    # knows from where each was recorded (Places#note_setup_make_once). A read of @x on another path, by
    # a line or by a once that runs while building, and a second line that sets @x on one (Ruby keeps the
    # first that runs) to what may be something else, make every `||=` of it a test of @x and a write
    # (Places#share_make_once), from the next build on: a build goes on past one, so it finds them all.
    # Two lines whose right sides are written alike and worked out from the same values give the same, so
    # `f = (@field ||= Field.new)` in each scene that uses it is one part made while building. A once
    # reached again with other values is made as the game plays.
    #
    # The `||=` of an item of a Hash setup made is held to the same rule, with the Hash in place of
    # the object and the key in place of the name (KeptItems): a line that reads the Hash on another
    # path is a read of the item, its `size` and its walks as much as the key.
    #
    # ### Made as the game plays
    #
    # A once whose block reads a played value, or does what OnceAllowList does not name, is one Ruby
    # runs on the pass it is first reached and not before. The build stops (MadeAsPlayed) and the game is built again from
    # the start with that once's Site marked (RubyCompiler.build_onces_known): starting again takes
    # back what the half-run block declared or changed. In that build the block is walked as
    # per-frame code behind a flag of its own (#played_once): the first pass that reaches the line
    # runs it, the flag remembers it ran, and every pass gives the answer it gave then.
    #
    # A once whose lines record nothing and give a known answer needs no flag. Each is walked
    # without one first (#unflagged_once), and one found to need a flag has it from the next build
    # on.
    #
    # Method: our own. The block runs as setup code while the game is built, where OnceAllowList
    # lets it.
    module Once
      # Where a once is written: the file, and where its block or its `||=` starts in it. The same
      # from one build of the game to the next.
      Site = Data.define(:file, :offset)

      # A once's block reaches a played place, or asks a verb what the game works out, for +reason+
      # (words that follow "It"). An Exception outside StandardError, so no `rescue` in the game's
      # setup code catches it.
      class ReachesPlayed < Exception # rubocop:disable Lint/InheritException -- a signal of the compiler's own
        attr_reader :reason

        def initialize(reason)
          @reason = reason
          super("a once reaches a played place: #{reason}")
        end
      end

      # Why a once is made as the game plays, for the build's warning: where it is (+place+, as
      # "game.rb:12"), and +reason+, words that follow "It" ("reads `level`, which the game
      # changes as it plays").
      Note = Data.define(:place, :reason)

      # The once at +site+ is made as the game plays, for the reason +note+ (Note), found while
      # +builder+ built the game: the build ends here and starts again
      # (RubyCompiler.build_onces_known). An Exception outside StandardError, so no `rescue` in the
      # game's setup code catches it.
      class MadeAsPlayed < Exception # rubocop:disable Lint/InheritException -- a signal of the compiler's own
        attr_reader :site, :note, :builder

        def initialize(site, note, builder)
          @site = site
          @note = note
          @builder = builder
          super("a once made as the game plays")
        end
      end

      # A once made as the game plays, in one build: +ran+, the flag set the pass it runs, where it
      # keeps one, and its answer, kept in +variable+ where it is played and in +known+ where it is
      # known. +falsy+ says the answer can be nil or false.
      class Played
        attr_accessor :ran, :variable, :known, :answered, :falsy

        def initialize
          @ran = nil
          @variable = nil
          @known = nil
          @answered = false
          @falsy = false
        end

        # What the once gives where it is written.
        def answer = @variable ? @variable.read : @known
      end

      # A once that ran while building: what it +made+, the +marks+ of where it was reached, and what its
      # block was worked out from (#answer_key).
      SetupOnce = Data.define(:made, :marks, :answer_key)

      # What setup code that names no played place gives is worked out from: its +source+, a tree (.tree_of), the
      # modules it is written in, what each local it names holds, and the fields that make-onces set which it
      # read as it ran, each [object, name].
      AnswerKey = Data.define(:source, :nesting, :locals, :reads) do
        def initialize(source:, nesting:, locals:, reads: [].freeze)
          super
        end
      end

      # +node+ as what it says alone, wherever and however spaced it is written: its kind, its values and what is
      # in it. A line number it asks for is the line's own.
      def self.tree_of(node)
        fields = node.deconstruct_keys(nil).reject { |name, _| %i[node_id location depth].include?(name) || name.end_with?("_loc") }
        held = fields.map { |name, value| [name, tree_value(value)] }
        [node.class, node.is_a?(Prism::SourceLineNode) ? node.location.start_line : nil, held]
      end

      def self.tree_value(value)
        case value
        when Prism::Node then tree_of(value)
        when Array then value.map { |each| tree_value(each) }
        when Prism::Location then value.slice
        else value
        end
      end

      # Does setup code worked out from +one+ give what it does from +other+ (AnswerKey)? A number or a name is
      # the same wherever it is equal, and any other value where it is the one object.
      def self.same_answer?(one, other)
        one.source == other.source && one.nesting == other.nesting && one.locals.keys == other.locals.keys &&
          one.locals.all? { |name, held| same_value?(held, other.locals.fetch(name)) }
      end

      def self.same_value?(one, other)
        return one.eql?(other) if [Numeric, Symbol, String, Range].any? { |kind| one.is_a?(kind) }

        one.equal?(other)
      end

      # The jumps a once made as the game plays refuses inside its block, outside a loop of its own.
      LEAVING = [Prism::ReturnNode, Prism::BreakNode, Prism::NextNode].freeze

      # The nodes inside which a jump is the inner code's own.
      OWN_JUMPS = [Prism::WhileNode, Prism::UntilNode, Prism::ForNode, Prism::BlockNode, Prism::LambdaNode, Prism::DefNode].freeze

      private

      # Is +node+, a call with a block and no receiver, the compiler's `once`?
      def once_call?(node)
        node.name == :once && node.receiver.nil? && core_method?(@self, :once, PerFrameVerbs)
      end

      # Is +node+, a call with a block on +receiver+, the builder's `once` (`game.once { ... }` in a
      # method of a part)?
      def once_on_builder?(node, receiver)
        node.name == :once && receiver.equal?(@builder) && core_method?(@builder, :once, PerFrameVerbs)
      end

      # `once { ... }` at +node+: its block's answer, run as setup code the first time, or walked
      # as per-frame code behind a flag where it is made as the game plays.
      def once(node)
        refuse_not_built!(node, "`once` given arguments") if node.arguments
        refuse_not_built!(node, "`once` in a method of #{Kinds::Variable.kind_words(@self.kind)} made as the game plays") if made?(@self)

        block = node.block
        site = Site.new(file: @found.file, offset: block.location.start_offset)
        key = [:once, site, @self.__id__]
        return played_once(node, block, key) if @builder.once_played?(site)

        answer_key = answer_key(block)
        record = @builder.made_once(key) do
          reads = []
          # A line of its own for `proc`, so the block keeps the line and column it was written at.
          made = run_as_setup(node, block.location.start_line - 1, site, reads) { |text| "proc \\\n#{' ' * block.location.start_column}#{text}.call" }
          @places.note_made(made, made_path(block))
          @places.note_once_part(made, @builder.part_owners_in_force) if @self.equal?(@builder)
          SetupOnce.new(made: made, marks: [], answer_key: answer_key.with(reads: reads))
        end
        # Ruby keeps the answer of whichever is reached first.
        unless @places.same_answer_here?(record.answer_key, answer_key) || record.marks.any? { |mark| @builder.recorded_after(mark) }
          raise MadeAsPlayed.new(site, Note.new(place: place(node), reason: "gives another answer where it is reached again"), @builder)
        end

        record.marks << @builder.statement_mark unless @builder.asking_open?
        @places.note_once_part_again(record.made, @builder.part_owners_in_force)
        record.made
      end

      # What the setup code at +node+, a once's block or a make-once's right side, is worked out from.
      def answer_key(node)
        locals = SetupWatch.reads_of(node).locals.to_h { |name| [name, @binding ? local_held(name, @binding) : pass_local_held(name)] }
        AnswerKey.new(source: Once.tree_of(node), nesting: @found.nesting, locals: locals)
      end

      # What #local_held gives for the local +name+ in a method of a part, which has no binding of setup's.
      def pass_local_held(name)
        scope = @scopes.reverse_each.find { |each_scope| each_scope.key?(name) } or return NOT_A_LOCAL
        played_local?(scope[name].value) ? PLAYED_LOCAL : scope[name].value
      end

      # The path an object a once at +node+ made is reached by (Places#note_made): the once's line,
      # after the path of the part whose method it is in.
      def made_path(node)
        site = [:once, "#{File.basename(@found.file)}:#{node.location.start_line}:#{node.location.start_column}"]
        return site if @self.equal?(@builder)

        [*(@places.path_of(@self) || [:part]), *site]
      end

      # `@x ||= ...` at +node+ where @x is not played: the right side runs once, as setup code, and
      # the instance variable keeps its answer. On a played @x, or where the answer is nil or false,
      # which Ruby works out again on every pass, it is a test of @x and a write as the game plays
      # (NilOperators#logical_write_instance_variable).
      def make_once(node)
        name = node.name
        return library_memo(node) if library_walk? && (@self.equal?(@builder) || !@self.is_a?(Kinds::Made))
        return logical_write_of_made(node) if made?(@self) || room_object?(@self)
        # Setup code has no loop or pass to jump out of.
        @places.share_make_once(@self, name, place(node)) if leaving_jump(node.value)
        site = Site.new(file: @found.file, offset: node.location.start_offset)
        return shared_make_once_write(node, site) if @places.shared_make_once?(@self, name)
        return played_make_once(node) if @builder.once_played?(site)
        return logical_write_instance_variable(node) if @places.read_field(@self, name, place(node))

        written = node.value
        now = Places.field_start(@self, name)
        if now
          @places.note_setup_make_once_again(@self, name, place(node), @builder.statement_mark, answer_key(written))
          @places.note_once_part_again(now, @builder.part_owners_in_force)
          return now
        end

        reads = []
        made = run_as_setup(node, written.location.start_line, site, reads) { |text| "#{' ' * written.location.start_column}#{text}" }
        # Ruby works the right side out again on the next pass.
        unless made
          @places.share_make_once(@self, name, place(node))
          return logical_write_instance_variable(node)
        end
        refuse_not_built!(node, "`#{name} ||=` in a method of a frozen #{@self.class}") if @self.frozen?

        @places.note_once_field(@self, name, now) unless @self.equal?(@builder)
        Places.set_field(@self, name, made)
        @places.note_made(made, made_path(node))
        @places.note_once_part(made, @builder.part_owners_in_force) if @self.equal?(@builder)
        record = Places::SetupMakeOnce.new(object: @self, made: made, source: node.slice, place: place(node), marks: [],
                                           answer_key: answer_key(written).with(reads: reads))
        @places.note_setup_make_once(name, record, @builder.statement_mark)
        made
      end

      # `hash[key] ||= ...` at +node+ where the hash is one setup made and the key is a name or
      # number setup knows: the right side runs once for that key, as setup code, and the hash keeps
      # its answer, as a make-once keeps one in an instance variable (#make_once). It is Ruby's
      # answer only where no line sees the Hash before this one runs, which KeptItems follows.
      # Anything else is a test of the item and a write as the game plays
      # (ArrayCalls#logical_write_item).
      def make_once_item(node)
        site = Site.new(file: @found.file, offset: node.location.start_offset)
        # A line made as the game plays (it read a played value) is a test and a write, as in
        # Ruby.
        return logical_write_item(node) if @builder.once_played?(site)

        hash = once_item_hash(node)
        # A Hash the walk made is Ruby's own, new each pass, so the line is a test and a write,
        # which keeps a write behind a test the game works out to that side.
        return logical_write_item(node) unless hash && !hash_made_in_walk?(hash)

        found = @places.items_made_in_play(hash)
        return played_item_write(node, found) if found
        # A Hash the game changes holds what the game put there, and setup code has no loop or pass
        # to jump out of.
        return logical_write_item(node) if game_changes_hash?(hash) || leaving_jump(node.value)

        key = once_item_key(node)
        return logical_write_item(node) unless key

        name = Places::ItemName.new(key: key)
        written = node.value
        kept = hash[key]
        if kept
          if @places.setup_made?(hash, name)
            @places.note_setup_make_once_again(hash, name, place(node), @builder.statement_mark, item_answer_key(written))
          end
          return kept
        end

        reads = []
        made = @places.making_item(hash, name) { run_as_setup(node, written.location.start_line, site, reads) { |text| "#{' ' * written.location.start_column}#{text}" } }
        # Ruby works the right side out again on the next pass.
        return logical_write_item(node) unless made

        @places.note_made(made, [*(@places.path_of(hash) || made_path(node)), :item, key])
        record = Places::SetupMakeOnce.new(object: hash, made: made, source: node.slice, place: place(node), marks: [],
                                           answer_key: item_answer_key(written).with(reads: reads))
        @places.note_made_item(hash, name, record, @builder.statement_mark)
        made
      end

      # Does a line of the game write or delete an item of +hash+?
      def game_changes_hash?(hash) = !@places.played_in(@places.reach([[hash, [:hash]]])).nil?

      # What the right side +node+ of an item's `||=` is worked out from. Two objects may keep an
      # item in one Hash, so what it reads of its object goes in too: each instance variable it
      # names, and the object where it names it or calls a method of it.
      def item_answer_key(node)
        given = answer_key(node)
        asked = SetupWatch.reads_of(node).fields.to_h { |name| [name, Places.field_start(@self, name)] }
        asked[:self] = @self if asks_self?(node)
        given.with(locals: given.locals.merge(asked))
      end

      # Does +node+ name `self`, or call a method with no receiver?
      def asks_self?(node)
        return true if node.is_a?(Prism::SelfNode) || (node.is_a?(Prism::CallNode) && node.receiver.nil?)

        node.compact_child_nodes.any? { |child| asks_self?(child) }
      end

      # An item's `||=` at +node+ that runs as the game plays for +found+
      # (KeptItems::PlayedItemsKey): a test of the item and a write. A refusal of it says why it is
      # not made while building.
      def played_item_write(node, found)
        @builder.walking_whole { logical_write_item(node) }
      rescue Refused => e
        raise e.exception("#{e.message}\n#{place(node)}: The build cannot make the value of this `||=` early. " \
                          "#{found.why} To fix this, make the item above the game loop.")
      end

      # The Hash of `hash[key] ||= ...` at +node+ when the line can be a make-once of an item: one
      # setup made, not frozen. Else nil.
      def once_item_hash(node)
        return nil if library_walk? || node.block || node.safe_navigation?
        return nil unless node.arguments&.arguments&.one? && node.receiver

        hash = taken(value(node.receiver))
        hash if hash.instance_of?(Hash) && !hash.frozen?
      end

      # The key of `hash[key] ||= ...` at +node+ where setup knows it, a name or a number. Else nil.
      def once_item_key(node)
        key = taken(value(node.arguments.arguments.first))
        key if [Symbol, Integer, String].any? { |kind| key.is_a?(kind) }
      end

      # Runs the code of the once at +node+ as setup code: in the binding of the game block, or of
      # the part whose method the walk is in, with the pass's known locals in it. The block given is
      # handed the text of that code, and gives the Ruby to run from +line+ of the walk's file on.
      #
      # Where the once at +site+ is one Ruby runs as the game plays (it reaches a played place,
      # or changes one setup made), the build stops to start again with it marked (MadeAsPlayed),
      # with setup's parts put back. The fields make-onces set that it reads go in +read+ (AnswerKey#reads).
      def run_as_setup(node, line, site, read)
        binding = setup_binding
        reads = SetupWatch.reads_of(once_code(node))
        roots = []
        reason = played_reach(node, reads, binding, roots, read)
        reached = @places.reach(roots)
        reason ||= @places.played_in(reached)&.then { |found| "reaches #{found}, which the game changes as it plays" }
        list = allow_list(node, binding)
        reason ||= list.reason(once_code(node))
        before = @self.equal?(@builder) ? reached : reached.merge(@places.reach([[@self, [:self]]]))
        reason = known_once_reason(reason)
        made_as_played!(node, site, before, reason) if reason

        @places.note_once_reach(before, place(node))
        restore = put_locals(binding)
        @places.locals_changed!
        mark = @builder.statement_mark
        changed = []
        raised = nil
        watch = SetupWatch.new(@places, place(node), read)
        made =
          begin
            # The game's own code, read from its file, run as setup runs it: what `once` means.
            @builder.noting_verb_error do
              code = once_code(node)
              below = heredocs_below(code)
              @builder.keeping_declared_names do
                @builder.keeping_array_settings do
                  watch.run(code, binding, @found.file, line, methods: list.methods_that_can_run) { |text| "#{yield text}#{below}" }
                end
              end
            end
          rescue ReachesPlayed => e
            reason = e.reason
          rescue NoMethodError, TypeError, ZeroDivisionError => e
            # Ruby's own error, of a line of the game's. One that VBlank's code raises is a fault here.
            raise if e.backtrace_locations&.first&.path.to_s.start_with?(VBlank::LIBRARY_FOLDER)

            raised = e
          ensure
            changed = restore.filter_map(&:call)
            @places.locals_changed!
          end
        reason = known_once_reason(reason)
        made_as_played!(node, site, before, reason) if reason
        refuse_unseen_change!(node, changed, before, mark)
        # ...which stops the game on the pass the line runs, as Ruby would.
        @builder.stop_here!("#{place(node)}: #{raised.message} (#{raised.class})") if raised
        @places.note_once_made(made, before, watch.older)
        made
      end

      # +reason+, why a once is made as the game plays, or nil where the proofs above found none: with the shortcut
      # off a once is made as the game plays whatever they found (Shortcuts).
      def known_once_reason(reason)
        return nil if @builder.shortcuts.proved?(:known_once_part) { reason.nil? }

        reason || "the compiler's shortcut for a part made once is off"
      end

      # Raises where the once at +node+, which OnceAllowList let run while building, changed a local (+changed+ names
      # them), a part setup made that it could reach (+before+), or recorded game code since +mark+: the list lets none of these
      # through, so one is a fault of the compiler's, never an answer.
      def refuse_unseen_change!(node, changed, before, mark)
        part = @places.changed_part(before)
        what = if changed.any? then "`#{changed.first}`"
               elsif part then "`#{part.join('.')}`, a part setup made"
               # A verb that declares records a declaration where it runs, as it would on a line of the scene.
               elsif (@builder.recorded_after(mark) || [nil]).any? { |statement| statement&.class&.role != :declaration }
                 "what the game does where the `once` is"
               end
        raise IR::InvariantError, "#{place(node)}: the `once` here ran while the game was built and changed #{what}" if what
      end

      # The code of the once or the make-once at +node+ that runs as setup.
      def once_code(node) = node.is_a?(Prism::CallNode) ? node.block : node.value

      # The lines below +code+ that hold the text of the heredocs it opens (`<<~WORDS`), each with
      # its last line, as Ruby would read them after +code+ alone. Empty where +code+ holds them.
      def heredocs_below(code)
        code_end = code.location.end_offset
        below = heredocs_in(code).select { |each| each.opening_loc.start_offset < code_end && each.closing_loc.start_offset >= code_end }
        below.sort_by { |each| each.closing_loc.start_offset }.map { |each| "\n#{heredoc_lines(each)}" }.join
      end

      # The text of the heredoc +node+ and its last line, as its file has them.
      def heredoc_lines(node)
        text = node.is_a?(Prism::StringNode) ? node.content_loc : node.parts.first&.location
        last = node.closing_loc.start_line
        first = [text&.start_line, last].compact.min
        node.location.source_lines[(first - 1)...last].join.chomp
      end

      def heredocs_in(node)
        inside = node.compact_child_nodes.flat_map { |child| heredocs_in(child) }
        node.respond_to?(:heredoc?) && node.heredoc? ? [node, *inside] : inside
      end

      # What reads the code of the once at +node+, whose setup code would run in +binding+, for why
      # it does what only the game playing can do (OnceAllowList#reason).
      #
      # An item's `||=` has none of the calls that hand a block on: no test yet holds an item made
      # through a block to Ruby's answer.
      def allow_list(node, binding)
        OnceAllowList.new(builder: @builder, self_object: @self, nesting: @found.nesting, blocks: !node.is_a?(Prism::IndexOrWriteNode),
                          outer: ->(name) { local_held(name, binding) }, missing: [PLAYED_LOCAL, NOT_A_LOCAL])
      end

      # Why the once at +node+ whose tree reads +reads+ (SetupWatch::Reads), to run in +binding+, is made as
      # the game plays before it runs, or nil: a played local or field it names, or a call that
      # reaches places by a name given as a value. What it names that is known goes in +roots+, each
      # as [object, path], for Places#reach. The fields make-onces set that it names go in +read+.
      def played_reach(node, reads, binding, roots, read)
        return "reaches places by a name given as a value" if reads.by_name
        return "asks what only the line it is on can answer" if SetupWatch.asks_its_frame?(once_code(node))

        reads.locals.each do |name|
          held = local_held(name, binding)
          return "reads `#{name}`, which the game changes as it plays" if held.equal?(PLAYED_LOCAL)

          roots << [held, [name]] unless held.equal?(NOT_A_LOCAL)
        end
        played_field = reads.fields.find { |name| @places.played_field?(@self, name) }
        return "reads `#{played_field}`, which the game changes as it plays" if played_field

        unmade = reads.fields.find { |name| @places.unmade_here?(@self, name) }
        if unmade
          @places.share_make_once(@self, unmade, place(node), Places::UNMADE_READ)
          return "reads `#{unmade}`, which the game sets as it plays"
        end
        reads.read_fields.each do |name|
          @places.setup_made?(@self, name) ? read << [@self, name] : @places.note_field_use(@self, name, place(node))
        end

        reads.fields.each { |name| roots << [Places.field_start(@self, name), [name]] }
        reads.looked_up.each do |written|
          found = SetupWatch.looked_up_root(binding, written)
          roots << found if found
        end
        roots << [@self, [:self]] if reads.self_named && !@self.equal?(@builder)
        nil
      end

      # What the local +name+ of a once's block holds where the block is: PLAYED_LOCAL where it is played,
      # NOT_A_LOCAL where it is none of the pass's or setup's (one the block makes).
      def local_held(name, binding)
        scope = @scopes.reverse_each.find { |each_scope| each_scope.key?(name) }
        if scope
          held = scope[name].value
          return played_local?(held) ? PLAYED_LOCAL : held
        end
        return NOT_A_LOCAL unless binding.local_variable_defined?(name)

        setup_locals(binding).include?(name) ? PLAYED_LOCAL : binding.local_variable_get(name)
      end

      # What #local_held gives for a played local, and for a name that is no local yet.
      PLAYED_LOCAL = Object.new.freeze
      NOT_A_LOCAL = Object.new.freeze

      # Does a local of the pass holding +held+ hold a value the game works out: a variable, a local
      # set on some paths, a played value, or an Array or Range of played values, which only the walk
      # can read?
      def played_local?(held)
        [Kinds::Variable, Branches::Unset, Walk::PlayedArray, Walk::PlayedRange].any? { |kind| held.is_a?(kind) } ||
          played?(held) || holds_made?(held) || holds_array_room?(held)
      end

      # The once at +node+ and +site+ is made as the game plays, for +reason+: setup's parts as
      # they were before it ran, and the build stopped to start again.
      def made_as_played!(node, site, before, reason)
        @places.put_back(before)
        raise MadeAsPlayed.new(site, Note.new(place: place(node), reason: reason), @builder)
      end

      # Where a once's setup code runs: a copy of the game block's binding, or where the walk is of a
      # method of a part, a binding whose `self` is the part.
      def setup_binding
        return @binding.dup if @binding

        Once.binding_of(@self, @found.nesting)
      end

      # A binding whose `self` is +part+, holding no locals, where a constant is found as it is in a
      # method written inside +nesting+ (innermost first, as Module.nesting answers). Made by a method
      # of a module of its own, bound to the part, so the part is given no singleton class, as
      # `instance_eval` would give it: the walk never changes a setup object.
      def self.binding_of(part, nesting)
        opening = nesting.reverse.map { |kind| "#{kind.is_a?(Class) ? 'class' : 'module'} ::#{kind.name}\n" }.join
        source = "#{opening}::Module.new { def binding_here = binding }.instance_method(:binding_here)\n#{"end\n" * nesting.size}"
        # Compiled at the top, where no constant of VBlank's is in reach, and opened by the classes
        # the method is written in, so the once's block finds the constants its method would.
        # `bind_call` reaches around the part on purpose: the method is the compiler's, not one
        # the part has, and binding it is the one way to get a binding whose `self` is the part
        # without changing the part.
        RubyVM::InstructionSequence.compile(source).eval.bind_call(part)
      end

      # --- made as the game plays ---

      # The once at +node+, whose +block+ is made as the game plays, keyed by +key+: the block walked
      # as per-frame code on the first pass that reaches it, and its answer kept.
      def played_once(node, block, key)
        record = played_once_record(key)
        refuse_leaving_once!(block.body) if block.body
        site = key[1]
        unless @places.once_flagged?(site)
          return unflagged_once(site, record, -> { walk_once_block(site, block) }) { @places.note_once_needs_flag(site) }
        end

        flag = once_flag(node, record, :once_ran)
        played_branch(node, !flag.read, [block], wanted: false) do |first|
          next unless first

          reached = false
          given = nil
          mark = @builder.undo_mark
          in_played_loop_or_branch do
            in_scope(block_locals(block, [])) do
              given = block.body && with_once_advice(key[1]) { value(block.body) }
              reached = true
            end
          end
          next unless reached

          refuse_text_kept_by_once!(node, mark)

          keep_once_answer(node, record, given)
          flag.write(true, place(node))
        end
        note_once_answer(record, once_words(node, record))
        record.answer
      end

      # A once's block walked where the line is, its answer given back.
      def walk_once_block(site, block)
        given = nil
        in_scope(block_locals(block, [])) { given = block.body && with_once_advice(site) { value(block.body) } }
        given
      end

      # A once walked straight, with no flag: right where its lines record nothing, set no local of
      # the pass, and give an answer that is known while the game is built, which is what every pass
      # that reaches it then gets. Where they do not, the once is noted to keep its flag, the block
      # given notes what else the next build does, and this build is not the last. It runs on, so
      # that the onces walked after this one are found in the same build, but the answer it goes on
      # with is one no build gives, so what it learns from here is not carried on
      # (Places#carried_past_unfit_walk).
      def unflagged_once(site, record, walk, share: ->(_given) { false })
        mark = @builder.statement_mark
        before = pass_slots
        begin
          given = walk.call
        rescue Stopped
          # Ruby stops on the first pass that reaches the line, so the next build stops the game
          # behind the flag and not on every pass that walks past.
          @places.note_once_walk_unfit
          @places.note_once_needs_flag(site)
          raise
        end
        if !share.call(given) && known_once_answer?(record, given) && walk_left_nothing?(mark, before)
          record.known = given
          record.answered = true
        else
          @places.note_once_walk_unfit
          yield given
        end
        given
      end

      # The locals of the pass as they are now, scope by scope.
      def pass_slots = @scopes.map(&:dup)

      # Has nothing been recorded since +mark+, and no local of the pass been set since +before+
      # (#pass_slots)? A known local that is set changes in the walk alone, with no statement. A
      # name the walk adds for itself, which starts with two underscores, is no local of the game's.
      def walk_left_nothing?(mark, before)
        @builder.recorded_after(mark)&.empty? &&
          before.zip(@scopes).all? do |was, now|
            was.all? { |name, slot| now[name].equal?(slot) } && (now.keys - was.keys).all? { |name| name.start_with?("__") }
          end
      end

      # Is +given+ an answer the build knows, and the one every other place that reaches this once
      # was given?
      def known_once_answer?(record, given)
        case given
        when Integer, Float, Symbol, true, false, nil then !record.answered || record.known.eql?(given)
        else
          !Kinds.of(given) && !or_nil?(given) && !made?(given) && !made_here_array?(given) &&
            !given.is_a?(Walk::PlayedArray) && !given.is_a?(Walk::PlayedRange) && !choice_of(given)&.rooms? &&
            (!record.answered || record.known.equal?(given))
        end
      end

      # The flag of +record+, made the first time it is asked for.
      def once_flag(node, record, name)
        record.ran ||= @builder.noting_lasting_places { Kinds::Variable.started(@builder, name, false, place(node)) }
      end

      # Notes the variables that keep a once's answer and that it ran, where its answer is one the
      # game works out or an object it makes, and gives their names.
      def note_once_answer(record, words)
        names = answer_variable_names(record)
        return names if names.empty?

        names = [*names, record.ran.handle.name]
        names.each { |name| @builder.note_once_variable(name, words) }
      end

      # The variables that keep +record+'s answer: its own, or the fields of the object it is.
      def answer_variable_names(record)
        return Kinds.variable_names(record.variable) if record.variable

        answer = record.known
        return [] unless made?(answer) && answer.placed?

        answer.fields.each_value.flat_map { |variable| Kinds.variable_names(variable) }
      end

      # What a message says of the variables a plain `once` keeps. `||=` works out nil and false
      # again, so it is advice only for an answer that is never one of them.
      def once_words(node, record)
        kept = "kept by the `once` at #{place(node)}: no save_data can name it"
        return "#{kept}, so write `@name ||= ...` there" unless record.falsy

        "#{kept}. It can be nil or false, which `||=` works out again, so set a field of your own " \
          "there, and a second field that says you set it"
      end

      # Refuses +node+, a once made as the game plays, where what it walked since +mark+ declared
      # words or a number on a tiled screen. Those are sprites the console draws again each pass,
      # and each shows only while the test it was written under holds, here the test that the once
      # has not run. They show on the first pass alone, and only on the console that draws them in
      # the pass that placed them (the Advance); the others place them before the wait and never
      # show them.
      def refuse_text_kept_by_once!(node, mark)
        recorded = @builder.recorded_after(mark.statements) or return
        return if recorded.flat_map { |statement| statement.walk.to_a }.none? { |found| hud_glyph?(found) }

        raise Refused.new(
          "#{place(node)}: A `once` or `||=` draws text or a number on a tiled screen, which the game makes while " \
          "it plays.\n" \
          "The text will show on the first pass only, and only on the Game Boy Advance. The other consoles will " \
          "never show it.\n" \
          "To fix this, draw the text in the scene's own body, above `game_loop`, or in a scene class's `initialize`."
        )
      end

      # Is +node+ a glyph of words or a number on a tiled screen (Builder::Text#hud_glyph_object)?
      def hud_glyph?(node) = node.kind == :object && @builder.hud_object?(node.name)

      # `@x ||= ...` at +node+ in a method of an object made as the game plays, or of a room. One still
      # being made may not have set the field, which is nil to Ruby.
      def logical_write_of_made(node)
        object = room_object?(@self) ? slot_of_setup_object(@self, node) : @self
        unless object.fields.key?(node.name) || object.building?
          refuse_not_built!(node, "`#{node.name} ||=` in a method of #{Kinds::Variable.kind_words(object.kind)} made as the game plays, which its `initialize` does not set,")
        end

        now = -> { made_field(node, object, node.name) }
        logical_write(node, now.call, and_write: false, place_read: now) { write_made_field(node, object, node.name, value(node.value)) }
      end

      # `@x ||= ...` on the builder, or on a handle of the library, in VBlank's own code: what a
      # verb or a handle keeps for the build, as Ruby does. The right side is walked the first time
      # the line is reached, on whatever side of a game's test that is, and the object keeps its
      # answer.
      def library_memo(node)
        name = node.name
        now = Places.field_start(@self, name)
        return now unless now.nil?

        made = @builder.keeping_declared_names { value(node.value) }
        # A verb adds to the list or Hash it keeps for the build, but a walked literal is frozen.
        made = made.dup if (made.is_a?(Array) || made.is_a?(Hash)) && made.frozen?
        Places.set_field(@self, name, made)
        @places.note_library_memo(made)
        made
      end

      # `@x ||= ...` at +node+ made as the game plays: its right side walked as per-frame code on the
      # first pass that reaches the line, and its answer kept as @x's. An object it makes is one object
      # (#placed_once_answer), with no room. That is Ruby's answer while this line alone sets @x and
      # nothing else reads it, and the right side gives neither nil nor false, nor an object of a room or
      # one another name holds too. Any other is a test of @x and a write (Places#share_make_once).
      def played_make_once(node)
        name = node.name
        site = Site.new(file: @found.file, offset: node.location.start_offset)
        return with_once_advice(site) { logical_write_instance_variable(node) } unless @places.note_make_once_field(@self, name, place(node))

        record = played_once_record([:field, @self.__id__, name])
        unless @places.once_flagged?(site)
          walk = -> { with_once_advice(site) { value(node.value) } }
          return unflagged_once(site, record, walk, share: ->(given) { shares_make_once?(record, given) }) do |given|
            # A number the game works out is kept in the field itself, which the game can save and
            # name.
            if shares_make_once?(record, given) || Kinds.of(given)
              @places.share_make_once(@self, name, place(node))
            else
              @places.note_once_needs_flag(site)
            end
          end
        end

        flag = once_flag(node, record, @places.memo_flag_name(@self, name))
        @places.note_memo_variable(flag.handle.name, @self, name)
        played_branch(node, !flag.read, [node.value], wanted: false) do |first|
          next unless first

          mark = @builder.undo_mark
          given = with_once_advice(site) { value(node.value) }
          refuse_text_kept_by_once!(node, mark)
          if shares_make_once?(record, given)
            @places.share_make_once(@self, name, place(node))
          else
            keep_once_answer(node, record, given, label: @places.memo_label(@self, name))
          end
          flag.write(true, place(node))
        end
        kept = note_once_answer(record, memo_words(node))
        kept.each { |variable| @places.note_memo_variable(variable, @self, name) }
        record.answer
      end

      # Is a `||=` that gave +given+ a test of its field and a write, with no once of its own?
      def shares_make_once?(record, given)
        falsy_answer?(given) || made_here_array?(given) || given.is_a?(Walk::PlayedArray) ||
          (made_array?(given) && record.answered && !record.known.equal?(given)) || choice_of(given)&.rooms? ||
          (made?(given) && (given.in_room? || !given.fresh?))
      end

      # A shared `||=` at +node+: the test and the write, and the line noted as what keeps the
      # field's variable, for a message that names it.
      def shared_make_once_write(node, site)
        given = with_once_advice(site) { logical_write_instance_variable(node) }
        kept = @places.field_variable_name(@self, node.name)
        @builder.note_once_variable(kept, memo_words(node)) if kept
        given
      end

      def memo_words(node)
        "kept by `#{node.name} ||=` at #{place(node)}; `game_variables :#{node.name.to_s.delete_prefix('@')}, saved: false` leaves it out"
      end

      # Can +given+ be nil or false, which `||=` works out again on the next pass?
      def falsy_answer?(given) = given.nil? || or_nil?(given) || false.equal?(given) || Kinds.of(given) == :flag

      # The once keyed by +key+ made as the game plays in this build (Played): a once in a method
      # walked twice, or in a loop gone round while building, is one once.
      def played_once_record(key)
        @builder.made_once([:played, *key]) { Played.new }
      end

      # +given+, a once's answer on the pass it ran, kept in +record+. A number, a flag or a state is
      # kept in a variable, known or played, since a once reached at two places may be given two;
      # anything else, a part or nil, must be the same object wherever the once is reached.
      def keep_once_answer(node, record, given, label: :once)
        if given.is_a?(Walk::PlayedArray) || given.is_a?(Walk::PlayedRange)
          refuse_not_built!(node, "A `once` made as the game plays whose answer is an #{Kinds::Variable.class_written(given)}")
        end
        if given.is_a?(MadeArrayRoom) || given.is_a?(PooledArray) || (or_nil?(given) && given.array)
          refuse_not_built!(node, "A `once` made as the game plays whose answer is an Array that the game changes")
        end
        # A slot of a room is made again on every pass that meets its site, so the once keeps a
        # copy of its own: the one object it gives.
        given = placed_once_answer(node, given, record.known, label) if made?(given) && (given.value? || given.roomed?)
        record.falsy ||= falsy_answer?(given)
        # The once would be one more holder of the slot, kept for ever, which no count has yet.
        if (chosen = choice_of(given))&.rooms?
          refuse_not_built!(node, "A `once` made as the game plays that gives #{chosen.words}, which the game keeps in a room,")
        end
        if (made?(given) && given.in_room?) || (or_nil?(given) && given.room)
          refuse_not_built!(node, "A `once` made as the game plays that gives #{given.room.kind_words} the game keeps in a room,")
        end

        if Kinds.of(given) || (or_nil?(given) && given.room.nil?)
          refuse_answers_differ!(node) if record.answered
          return record.variable.write(given, place(node)) if record.variable

          record.variable = lasting_answer_variable(node, given)
        else
          refuse_answers_differ!(node) if record.variable || (record.answered && !record.known.equal?(given))
          record.known = given
          record.answered = true
        end
      end

      # The variable that keeps `given`, a once's answer, from pass to pass. Kinds::Variable.made
      # gives a number the game works out a copy of the pass's, which a later line may take back and
      # use again, and which no save can name.
      def lasting_answer_variable(node, given)
        unless given.is_a?(DSL::Value)
          return @builder.noting_lasting_places { Kinds::Variable.made(@builder, :once_answer, given, place(node), lasting: true) }
        end

        start = if given.boolean?
                  false
                else
                  given.fraction? ? 0.0 : 0
                end
        kept = @builder.noting_lasting_places { Kinds::Variable.started(@builder, :once_answer, start, place(node)) }
        kept.tap { kept.write(given, place(node)) }
      end

      # A once walked twice in one build, given a part or nil at one place and another answer at
      # the other: which one Ruby keeps is whichever ran first, and a place holding either is not
      # built yet.
      def refuse_answers_differ!(node)
        refuse_not_built!(node, "A `once` made as the game plays that gives a different answer where it is reached again")
      end

      # A `return`, `break` or `next` in +node+, a block made as the game plays, that leaves the
      # block: Ruby keeps no answer then, and runs the block again on the next pass.
      def refuse_leaving_once!(node)
        found = leaving_jump(node) or return
        refuse_not_built!(found, "`#{found.slice.split.first}` out of a `once` made as the game plays")
      end

      # What a refusal met in a once that runs as the game plays adds: where else the part can be made.
      PLAYED_ONCE_ADVICE = "To make the part while the game builds, make it in a scene class's `initialize`, or above `game_loop`."

      # Runs the walk of the once at +site+, which runs as the game plays, adding why it does and PLAYED_ONCE_ADVICE
      # to a refusal it meets.
      def with_once_advice(site, &)
        @builder.walking_whole(&)
      rescue Refused => e
        note = @builder.played_once_note(site)
        raise e unless note

        shape = changing_once_shape(e)
        raise e.exception(changing_once_message(e, note, shape)) if shape

        raise e.exception("#{e.message}\nThis line is in a `once` that runs while the game plays, because it #{note.reason}. #{PLAYED_ONCE_ADVICE}")
      end

      # What a refusal in a once that changes an object it did not make was about: an Array the once
      # makes and the game then changes (:fills_array), or a block it hands on (:hands_block). Nil
      # for any other refusal.
      def changing_once_shape(refusal)
        case refusal.message
        when /holds an Array made in per-frame code that the game changes/ then :fills_array
        when /a method's block, kept or handed on as a value/ then :hands_block
        end
      end

      # The refusal of a `once` or `||=` that changes an object it did not make while it fills an
      # Array or hands a block to another object. Ruby runs it on the first pass that reaches it,
      # and the game would run it earlier, so a line that reads that object first would see other
      # values than in Ruby.
      def changing_once_message(refusal, note, shape)
        place = refusal.message[Refused::PLACE]&.delete_suffix(": ")
        does = shape == :fills_array ? "fills an Array" : "hands a block to another object"
        "#{place}: A `once` or `||=` that changes an object it did not make, and #{does}, is not built.\n" \
          "The `once` runs while the game plays, because it #{note.reason}. " \
          "Ruby runs it on the first pass that reaches it, and a line before it can read that object first. " \
          "The game cannot keep that order of changes.\n" \
          "To fix this, make the part in a scene class's `initialize`, or above `game_loop`, " \
          "and #{shape == :fills_array ? 'fill the Array' : 'hand the block'} there."
      end

      def leaving_jump(node)
        return node if LEAVING.any? { |kind| node.is_a?(kind) }

        node.compact_child_nodes.each do |child|
          next if OWN_JUMPS.any? { |kind| child.is_a?(kind) }

          found = leaving_jump(child)
          return found if found
        end
        nil
      end

      # --- locals ---

      # Puts the pass's known locals in +binding+, and gives a lambda for each, which puts back what it
      # held and answers its name where the once wrote it.
      def put_locals(binding)
        given_here = @scopes.each_with_object({}) do |scope, given_by_name|
          scope.each do |name, slot|
            held = slot.value
            given_by_name[name] = held unless played_local?(held) || SetupWatch::IMPLICIT.include?(name)
          end
        end
        (binding.local_variables - given_here.keys).each { |name| given_here[name] = binding.local_variable_get(name) }
        given_here.map do |name, given|
          held = binding.local_variable_defined?(name) ? binding.local_variable_get(name) : nil
          binding.local_variable_set(name, given)
          lambda do
            now = binding.local_variable_get(name)
            binding.local_variable_set(name, held)
            name unless now.equal?(given)
          end
        end
      end

      # The locals of setup that +binding+ reaches and that are played: each found in the innermost
      # scope around the block that declares it.
      def setup_locals(binding)
        binding.local_variables.select do |name|
          scope = @found.scopes.find { |each_scope| each_scope.respond_to?(:locals) && each_scope.locals.include?(name) }
          scope && @places.played?(Places.key(@found.file, scope, name))
        end
      end
    end
  end
end
