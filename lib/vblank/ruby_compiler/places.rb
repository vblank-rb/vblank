# frozen_string_literal: true

require "set"

module VBlank
  module RubyCompiler
    # The places per-frame code writes, which live on the console as the game plays. Anything else
    # setup made stays Ruby, and per-frame code reads it as it is.
    #
    # A place is played because per-frame code writes it, never because of how a line is spelled
    # or what it is called. The places are the locals of setup and the fields of the objects setup
    # made (an object's instance variables, a Struct's members), each field keyed by the path setup's
    # locals reach its object by (FieldKey). A local is keyed by the scope
    # that declares it (the `VBlank.game` block, a block or lambda of setup) and its name, so a block
    # parameter that shadows a local of the same name is another place, and its game variable is
    # named as the local is, starting from the value setup left in it.
    #
    # ### Found by building again
    #
    # A block walked before another block's write of a local was seen read that local as known. So
    # each build notes every place per-frame code wrote (#written), and when a build wrote a place
    # it did not know was played from the start, the game is built again from the start knowing it
    # (RubyCompiler.next_build). The set only grows and the places are finite, so it settles.
    #
    # ### What is refused for now
    #
    # One scope run more than once in setup (a lambda called twice, a loop's block) makes one
    # local for each run, and Ruby keeps each apart. Telling them apart from one build to the next
    # needs the path from setup that the design names each place by, so a place reached through a
    # second run of its scope is refused as not built yet rather than merged with the first.
    #
    # Method: online partial evaluation (Jones, Gomard and Sestoft, 4.4.7): fixed until a line
    # changes it, and then the game is built again (docs/research/ruby-compiler-prior-art.md, 1).
    class Places
      include KeptItems

      # A local of setup that per-frame code writes: the file, where the scope that declares it
      # starts in that file, and the local's name. The same from one build of the game to the next.
      Key = Data.define(:file, :scope_start, :name)

      # The verb +verb+ reads or writes (+use+) the number of the name it is given, +name+, so the
      # local of that name is a number the game keeps wherever the verb is handed it (NamedNumbers).
      NamedUseKey = Data.define(:verb, :name, :use)

      def note_named_use(verb, name, use) = @written << NamedUseKey.new(verb: verb, name: name, use: use)

      # :write or :read where the builds before found that +verb+ does so with the number of +name+,
      # or nil.
      def named_use(verb, name)
        %i[write read].find { |use| @known.include?(NamedUseKey.new(verb: verb, name: name, use: use)) }
      end

      # The statements of +routine+, which the setting up calls, and the places its variables keep
      # (KnownWrites::Step and Slot). +self_path+ leads to the object its block was written in,
      # where one of those places is a field: a later build finds the object by it before a local
      # holds it. +frozen_writes+ are its writes to objects that are frozen by the time it is built.
      SetupRoutineKey = Data.define(:routine, :steps, :slots, :self_path, :frozen_writes)

      # A write, at the line +place+, to a frozen object: to its field +name+, or to an item of an
      # Array or a Hash where +name+ is nil. +path+ leads to the object. It is nil for the
      # routine's own object where no path does.
      FrozenWrite = Data.define(:path, :name, :place)

      # A verb given +name+ in the setting up wrote it where its local held no whole number.
      SetupNamedWriteKey = Data.define(:name)

      def note_setup_routine(found) = @written << found

      # What the last build found of +routine+, or nil.
      def setup_routine(routine) = known_of(SetupRoutineKey).reverse_each.find { |noted| noted.routine == routine }

      # The name of each routine the last build noted.
      def setup_routine_names = known_of(SetupRoutineKey).map(&:routine)

      # What a block that a wait of the setting up runs reads (SetupWaitReads): an item of the
      # place of the kind (:local, :ivar) and name, :all for the whole; a field of an object; and
      # an object read as a whole, by its path.
      FrameUseKey = Data.define(:kind, :name, :item)
      FrameFieldKey = Data.define(:field)
      FrameWholeKey = Data.define(:path)

      def note_frame_use(kind, name, item) = @written << FrameUseKey.new(kind: kind, name: name, item: item)

      def note_frame_field(field) = @written << FrameFieldKey.new(field: field)

      def note_frame_whole(path) = @written << FrameWholeKey.new(path: path)

      # What the builds before found a block reads at a wait.
      def frame_uses = known_of(FrameUseKey)

      def frame_fields = known_of(FrameFieldKey).map(&:field)

      def frame_wholes = known_of(FrameWholeKey).map(&:path)

      def note_setup_named_write(name) = @written << SetupNamedWriteKey.new(name: name)

      def setup_named_write?(name) = known_of(SetupNamedWriteKey).any? { |noted| noted.name == name }

      def variable_of(key) = @variables[key]

      # Each place the build keeps in a variable, as [path, variable]: a local of setup by its
      # name, and a field of an object by the path to the object and the field's name (KeptNames).
      def named_variables
        @variables.map { |key, variable| [key.is_a?(FieldKey) ? [*key.path, key.name] : [key.name], variable] }
      end

      # Each local of the game blocks, as [name, what setup left in it] (KeptNames).
      def setup_locals
        @roots.flat_map { |root| @root_names.fetch(root).map { |name| [name, root.local_variable_get(name)] } }
      end

      # Each instance variable of +named+, the ones the game block's own code names, as
      # [name, what setup left in it] (KeptNames). The builder makes some of its own as setup calls
      # its verbs, which are not the game's.
      def game_block_fields(named)
        names = (named & @builder.instance_variables).reject { |name| @builders_own.include?(name) }
        names.map { |name| [name, Places.field_start(@builder, name)] }
      end

      # The key of the place whose variable is named +variable_name+, or nil.
      def key_of_variable(variable_name)
        @variables.find { |_, variable| variable.respond_to?(:handle) && variable.handle&.name == variable_name }&.first
      end

      # Does any verb take the number of +name+, as far as the builds before found? A local of the
      # pass of that name is kept in a variable from the line that sets it.
      def number_taken_by_name?(name)
        (@numbers_taken_by_name ||= known_of(NamedUseKey).to_set(&:name)).include?(name)
      end

      # A field of an object setup made, an instance variable (`:@lit`) or a Struct's member
      # (`:x`), keyed by the path setup's locals reach the object by: the same from one build of
      # the game to the next, though each build makes its objects again.
      FieldKey = Data.define(:path, :name)
      # The place +place+ picks a scene (FixedPicks), and is a variable from the next build on.
      FixedPickKey = Data.define(:place)

      # An Array setup made whose items per-frame code changes, by its path as a field's object is;
      # one whose size it changes too; and the kind of number the game was found to give an Array that
      # setup left empty (ArrayRoom).
      ArrayKey = Data.define(:path)
      ArraySizeKey = Data.define(:path)
      ArrayKindKey = Data.define(:path, :kind)

      # A `min_by` or `max_by` whose block answers a fraction, by where the call is written: its walk keeps the best answer so
      # far in a fraction, so the next build starts it as one (ArrayWalks.written).
      FractionKeyKey = Data.define(:start_offset, :end_offset)

      # An Array of objects of the class named +kind_name+, known by +path+, given a room of +capacity+ items: the class's
      # room holds that many more where the game does not set its size (PerFrameVerbs#object_room_for).
      ObjectsHeldKey = Data.define(:kind_name, :path, :capacity)

      # A field, +field+, of the Struct named +kind_name+ drawn as sprites, that the game was found to give a fraction: its
      # pool keeps it as one (DrawnArray).
      DrawnFractionKey = Data.define(:kind_name, :field)

      # The fields of the Struct named +kind_name+ that the builds before found hold fractions (DrawnFractionKey).
      def drawn_fractions(kind_name) = known_of(DrawnFractionKey).select { |key| key.kind_name == kind_name }.map(&:field)

      # A field, +field+, of the Struct named +kind_name+ drawn as sprites, that the game was found
      # to give a whole number beside a fraction: its pool keeps each as it was given, a byte beside
      # the number saying which it is (DrawnArray).
      DrawnMixedFractionKey = Data.define(:kind_name, :field)

      # The fields of the Struct named +kind_name+ that the builds before found hold a whole number
      # beside a fraction (DrawnMixedFractionKey).
      def drawn_mixed_fractions(kind_name) = known_of(DrawnMixedFractionKey).select { |key| key.kind_name == kind_name }.map(&:field)

      # A field, +field+, of the objects of the class named +kind_name+ that live in a room, that
      # the game was found to give a fraction: its list in the room keeps fractions (ObjectRoom).
      FieldFractionKey = Data.define(:kind_name, :field)

      # The fields of the class named +kind_name+ that the builds before found hold fractions
      # (FieldFractionKey).
      def room_fractions(kind_name) = known_of(FieldFractionKey).select { |key| key.kind_name == kind_name }.map(&:field)

      # ### Where a whole number would be read as a fraction
      #
      # A field or an Array's items that held whole numbers and were given a fraction hold fractions
      # from the start (FieldFractionKey, ItemFractionKey), which is Ruby's answer wherever a line
      # only adds and compares. A line that asks what a value IS (a divide, a remainder, the words
      # it is drawn as, its class) answers 3 as one thing and 3.0 as another. So a value read from a
      # place held as fractions carries where it came from (#mark_promoted), arithmetic keeps that,
      # and a place a marked value is written into is fed by it (FeedKey). A line of the kind that
      # matters, met on a marked value, notes that the places it came from keep each number as the
      # kind it was given (FieldKindMattersKey for a field, a MixedFractionPlace for items).

      # The items of the Array at +site+ that the game was found to give a fraction after whole
      # numbers, or a whole number after fractions: the Array keeps fractions (ArrayRoom).
      ItemFractionKey = Data.define(:site)

      # The field +field+ of the class named +kind_name+, which the builds before found given a
      # fraction after whole numbers, was read where the kind of the number matters: its list keeps
      # each number as the kind it was given, with a byte beside it (ObjectRoom).
      FieldKindMattersKey = Data.define(:kind_name, :field)

      # The place at +site+ is written values read from +source+ (a FieldFractionKey or an
      # ItemFractionKey): a read of it is as good as a read of the source.
      FeedKey = Data.define(:site, :source)

      # Is the field +field+ of the class named +kind_name+ one that keeps each number as the kind
      # it was given?
      def field_kind_matters?(kind_name, field)
        key = FieldKindMattersKey.new(kind_name: kind_name, field: field)
        @known.include?(key) || @written.include?(key)
      end

      # Do the items of the Array at +site+ keep fractions, as far as the build has seen?
      def items_fractions?(site) = (key = ItemFractionKey.new(site: site)) && (@known.include?(key) || @written.include?(key))

      def note_items_fractions(site) = @written << ItemFractionKey.new(site: site)

      # +value+ read from a place that holds fractions where whole numbers were given too, which +sources+ name.
      def mark_promoted(value, sources)
        return value if sources.empty? || !markable?(value)

        @marked_any = true
        @promoted_marks ||= ObjectSpace::WeakMap.new
        @promoted_marks[value] = ((@promoted_marks[value] || []) | sources).freeze
        value
      end

      # The sources +value+ was read from, none for a value that was not.
      def promoted_sources(value)
        return NO_SOURCES unless @marked_any && markable?(value)

        @promoted_marks[value] || NO_SOURCES
      end

      NO_SOURCES = [].freeze

      private def markable?(value) = value.is_a?(DSL::Value) || value.is_a?(Kinds::Mixed)

      # Has any read been marked in this build?
      def marked_any? = @marked_any

      # The sources of the places the Array or field at +site+ is fed by, as far as the builds
      # before found.
      def fed_sources(site)
        return NO_SOURCES if known_of(FeedKey).empty?

        (@feeds_by_site ||= known_of(FeedKey).group_by(&:site))[site]&.map(&:source) || NO_SOURCES
      end

      # +value+, written into the place at +site+: where it is marked, the place is fed by what it came from.
      def note_feeds(site, value)
        promoted_sources(value).each do |source|
          key = FeedKey.new(site: site, source: source)
          @written << key unless @known.include?(key)
        end
      end

      # A line met on a value read from +sources+ asks what kind of number it is: each keeps the
      # kind it was given.
      def note_kind_matters(sources)
        sources.each do |source|
          Messages::BuildStats.current&.note_keeps_both(source)
          case source
          when FieldFractionKey then @written << FieldKindMattersKey.new(kind_name: source.kind_name, field: source.field)
          when ItemFractionKey then note_mixed_fraction(source.site)
          end
        end
      end

      # The objects of class +kind+ that setup made and the game blocks' locals reach: held by a
      # local, by an Array, or by the fields of a part, whatever the game reaches first. The walk is
      # #reach_uncached's. It leaves out the library's own objects, and an Array whose first item is
      # no object, so a long Array of numbers is not read.
      def setup_objects_of(kind)
        held = objects_by_local_name.each_value.flat_map(&:itself)
        roots = held.map { |object| [object, []] }
        reach_uncached(roots, copy: false) { |object| skip_for_setup_count?(object) }
          .keys.select { |object| object.instance_of?(kind) }
      end

      def skip_for_setup_count?(object)
        # A BasicObject answers no `class`, and no room is for one.
        return true unless Kernel === object # rubocop:disable Style/CaseEquality
        return true if object.class.name.to_s.start_with?("VBlank::")

        object.instance_of?(Array) && !object.empty? && unchanging?(object.first)
      end
      private :skip_for_setup_count?

      # What the builds before found of the room of the class named +kind_name+, where the game sets
      # no size (PerFrameVerbs#guessed_room_size): +count+ objects that setup made were more than a
      # room held, or were all that a room the game made none for came to hold.
      RoomTooSmallKey = Data.define(:kind_name, :count)
      RoomFilledKey = Data.define(:kind_name, :count)

      # A room sized by its RoomFilledKey that the game was then found to make objects for.
      RoomMadeKey = Data.define(:kind_name)

      # The most objects the keys of +key_class+ name for the class named +kind_name+, or nil.
      def room_count(key_class, kind_name) = known_of(key_class).select { |key| key.kind_name == kind_name }.map(&:count).max

      # The items the Arrays of objects of the class named +kind_name+ have room for, as far as the builds before found.
      def objects_held(kind_name) = known_of(ObjectsHeldKey).select { |key| key.kind_name == kind_name }.sum(&:capacity)

      # An Array that per-frame code makes at the line known by +site+, and that needs a room (MadeArrays). Its size and
      # its kind are known by the site as a path.
      MadeArrayKey = Data.define(:site)

      # A Hash that per-frame code makes with a literal at the line known by +site+ and then writes:
      # its items are variables of the console, set where the literal runs
      # (KnownHashes#start_made_hash_items).
      MadeHashKey = Data.define(:site)

      # A Hash a literal makes in a loop the game plays, that a line of the loop above the literal
      # reads in the next round: the part's +path+, the literal's +site+ and its +items+ as
      # [key, what it starts as] pairs (Choices#note_read_before_made).
      LoopHash = Data.define(:path, :site, :items)

      # The name of the field that says whether a Hash holds +key+ while the game plays (the item at
      # +key+ has the name +key+ itself). A Hash whose key the game adds or deletes has one of these
      # for the key, a flag that starts as Ruby's `key?` of the Hash setup made (KnownHashes).
      HashPresent = Data.define(:key) do
        def to_s = "#{key}_present"
      end

      # A place that holds one of several Arrays, +counted+ where it lasts past the pass, and an Array it may hold
      # (ArrayPools). An Array made in per-frame code that takes a row of its pool each time it is made, the size an Array of a
      # pool starts with, and the sizes of the pool of +members+, the newest of +generation+s.
      ArrayPlace = Data.define(:site, :counted)
      ArrayMember = Data.define(:site, :member)
      ArrayOutlives = Data.define(:member)
      ArrayReplaced = Data.define(:member)
      ArrayStart = Data.define(:member, :size)
      #
      # +grown+ is how many builds made the room bigger with no line that adds found, and +lines+
      # how many of those lines the build walked. A room that asks for itself by a way the pool
      # does not see would be bigger in every build, with no end, so past MOST_GROWTHS it stays as
      # it is, and the game stops where an Array is full. A build that found a new line is not
      # counted, since a game has only so many lines.
      ArrayPoolSize = Data.define(:members, :capacity, :static_rows, :taken_rows, :generation, :grown, :lines) do
        # These sizes, as a build gets them after one that had +before+.
        def grown_from(before)
          return with(grown: before.grown) if capacity <= before.capacity || lines > before.lines
          return with(capacity: before.capacity, grown: before.grown) if before.grown == MOST_GROWTHS

          with(grown: before.grown + 1)
        end
      end

      # How many builds may make the room of one pool bigger. A room that is worked out from
      # another pool's grows once for each pool before it.
      MOST_GROWTHS = 12

      # A place the game gives nil, beside values of one kind: +site+ is what it is known by from one
      # build of the game to the next (Kinds::Variable), a Key or a FieldKey and the fields of an
      # object kept by value there, or a variable the walk makes (#variable_site).
      OrNilPlace = Data.define(:site)

      # A place the game gives true or false and then a whole number, or the other way round
      # (Kinds::Mixed). Known the same way as OrNilPlace, by its site, so the next build keeps a
      # byte beside the number that says which it holds.
      MixedPlace = Data.define(:site)

      # A place that holds a String beside true or false or a whole number:
      # the next build keeps the number of the String in the number's slot and WORDS in the byte.
      MixedWordsPlace = Data.define(:site)

      # A place that holds a Symbol beside true or false or a whole number: the next build keeps
      # the Symbol's number (as a Symbol place does) in the number's slot and SYMBOL in the byte.
      MixedSymbolPlace = Data.define(:site)

      # A place that holds a fraction beside true or false or a whole number: the next build keeps
      # the fraction's raw fixed-point number (as a fraction place does) in the number's slot and
      # FRACTION in the byte. A whole number is never turned into a fraction.
      MixedFractionPlace = Data.define(:site)

      # A name a line's pick can be (PickedNames::Line), found after the line was walked: the next
      # build walks the line for it too.
      PickedNameAt = Data.define(:site, :name)

      # A place that holds true or false, a whole number and nil (Kinds::Mixed with nilable): the
      # next build keeps nil as a third value of the byte beside the number.
      MixedNilPlace = Data.define(:site)

      # A String a place that holds one of several known Strings is given somewhere in the game
      # (Kinds::WordsVariable), known by the place's +site+ the same way, so the next build holds
      # every String the place is given from its start, and a read before a later write sees it.
      WordsPlace = Data.define(:site, :words)

      # The game has more Strings than fit a signed byte (Kinds::WordsVariable): a String's number
      # is kept in two bytes, in every place that holds one.
      WordsWide = Data.define

      # A place that holds nil first, and the kind of value the game was found to give it: a kind
      # (Kinds.of), or the name of an object's class.
      HeldKind = Data.define(:site, :kind)

      # A read of an Array that gives nil where Ruby does, in place of stopping the game (NilAnswers).
      NilAnswerSite = Data.define(:site)

      # A read of an Array that keeps its stop past the end though Ruby has nil there, since a line
      # refuses a value that may be nil (RubyCompiler.stop_again). A nil +site+ is every read.
      NilStopSite = Data.define(:site)

      # Known of a build that tries reads as nil (RubyCompiler::GameBlock#trying_nil_answers).
      NilsTried = Data.define

      # Known once the reads that share a place with a tried one were tried too
      # (NilAnswers#sharing_places_of).
      SharedNilsTried = Data.define

      # A `repeat` whose number the build took as a place that needs no test (LoopPlaces), until a build found its block
      # writes what the proof rests on. +proof+ is :below (the number is 0 or more, and below the count) or :inside (it is
      # below the size of the Array the loop counts).
      UnprovenLoop = Data.define(:index, :proof)

      # The variable +name+ is below +below+ wherever it is read (BoundedNames). An UnprovenLoop of
      # it with proof :set says that it is not.
      BoundedName = Data.define(:name, :below)

      # A place that holds one of several objects, and one it may hold (Choices).
      ChoicePlace = Data.define(:site)
      ChoiceMember = Data.define(:site, :member)

      # The class named +kind_name+ lives in a room of many slots, since a place holds several parts of it.
      RoomClass = Data.define(:kind_name)

      # The findings of a build that stand whatever it took a place for (Choices#found): those of choices, and which places
      # the game writes.
      STANDING_FACTS = [ChoicePlace, ChoiceMember, RoomClass, Key, FieldKey, NamedUseKey, SetupRoutineKey, SetupNamedWriteKey, FrameUseKey, FrameFieldKey, FrameWholeKey].freeze

      # The fields the objects of the class named +kind_name+ have, in the room an earlier build made
      # for them: each [name, its kind], the class of what it holds where that is an object. For a
      # place that starts nil and holds one, read before a line of this build makes any.
      RoomFields = Data.define(:kind_name, :fields)

      # A field of an object setup made whose `||=` is a test of it and a write as the game plays
      # (#share_make_once).
      SharedMakeOnceKey = Data.define(:path, :name)

      # A `once` made as the game plays whose lines write something, or whose answer is one only the
      # game knows, so it keeps a flag that it ran (Once::Played). Any other is its answer, with no
      # flag.
      OnceFlagKey = Data.define(:site)

      # A field of an object setup made that a make-once sets while building, which a once may read before
      # (#note_once_reach).
      WatchedFieldKey = Data.define(:path, :name)

      # A `func` or `scene` that is walked after the others (#note_used_before_made).
      LateRoutineKey = Data.define(:routine)

      # A `func` or `scene` body that reads a place before the line in it that gives the place a
      # handle the body makes: it is walked twice from the next build on (Rehearsal).
      RehearsedBodyKey = Data.define(:routine)

      # A pool of an Array drawn as sprites, by name, that a place keeping one of its things past
      # the pass and a line taking things out of it are both met in: it copies a thing as it is
      # taken out (PoolRoom). +rows+ is how many places keep one, which is how many removed things
      # it keeps a copy of at once.
      PoolKeepsRemovedKey = Data.define(:pool_name, :rows)

      # The name the game loop is walked late under (LateRoutineKey): not a routine of the game's.
      GAME_LOOP_ROUTINE = :"(game loop)"

      # The scenes the game loop picks, as Builder#scan_scene_gates reads them (scene name to
      # [state variable, values]), from the build that walked the loop first. A loop walked late has not
      # made its dispatch when the gates are read, so the next build is given them here.
      LoopGatesKey = Data.define(:gates)

      # Kinds of value whose parts #parts lists by their own rule, which is not a field of the object each.
      KINDS_WITH_LISTED_PARTS = [Numeric, Symbol, String, NilClass, TrueClass, FalseClass, Module, Proc, Method, Struct, Data, Array, Hash].freeze

      # +known+ is the Keys known to be played from the start of this build.
      def initialize(builder, known)
        @builder = builder
        @known = known
        @variables = {}
        @bindings = {}
        @written = Set.new
        @roots = []
        @root_names = {}.compare_by_identity
        @constant_arrays = {}.compare_by_identity
        @used_arrays = {}.compare_by_identity
        @block_self_objects_cache = nil
        @block_selves = []
        @made = []
        @body_made_counts = Hash.new(0)
        @paths = {}.compare_by_identity
        @walking = 0
        @setup_finished = false
        @owned_stale = true
        @rivals_stale = true
        @unreached = {}.compare_by_identity
        @once_fields = []
        @field_uses = {}
        @setup_make_onces = {}
        @once_items = []
        @made_items = {}
        @hash_uses = {}
        @array_fields = {}.compare_by_identity
        @holder_index = nil
        @routine_reads = []
        @write_stamps = Hash.new(0)
        @known_field_reads = {}
        @unplaceable = []
        @routine_calls = {}.compare_by_identity
        @once_reached = {}.compare_by_identity
        @once_made = {}.compare_by_identity
        @once_parts = {}.compare_by_identity
        @once_parts_asked = []
        @structs_asked = {}.compare_by_identity
        @structs_placed = []
        @unreached_reads = {}
        @played_field_names = known.each_with_object(Set.new) { |key, names| names << key.name if FieldKey === key }
        @owned_fields = {}
        @reached = {}
        @value_starts = {}.compare_by_identity
        @constant_parts = {}.compare_by_identity
        @setup_paths = {}.compare_by_identity
        @array_rooms = {}.compare_by_identity
        @array_keys = known.grep(ArrayKey)
        @chosen_owners = {}
        @chosen_entry_labels = {} # what the game writes for a Hash's entry that has a chosen name
        @chosen_made = Set.new
        @rubys_methods_of_game = {}
        # What the builder holds before the game's setup runs is VBlank's own.
        @builders_own = builder.instance_variables.to_set.freeze
      end

      # +name+, for a variable that is no setup local's, or a name like it where one of a game block's is
      # named that: a place of setup keeps the name the game gave it, whichever the walk meets first.
      def name_beside_setup(name) = @roots.any? { |root| @root_names.fetch(root).include?(name) } ? :"#{name}_here" : name

      # The methods called +name+ that the game gave Ruby's own classes, found by the block the
      # first time this reading asks (OnceAllowList). Kept here and not by Source.remembered, which
      # would hold every reading in memory until the build ends.
      def rubys_methods_of_game(name) = @rubys_methods_of_game[name] ||= yield

      # Each room this build made for an Array (ArrayRoom).
      def array_rooms = @array_rooms.values

      # The room this build made for +array+, or nil, asked of nothing else.
      def room_held(array) = @array_rooms[array]

      # The room of +array+, an Array setup made, where per-frame code changes it as far as this build
      # has seen, or nil.
      def array_room(array, place)
        return @array_rooms[array] if @array_rooms.key?(array)

        # Asked of every Array the walk meets, so from the few paths known to be played rather than by
        # a search for the Array's own.
        key = array_key_of(array)
        # Things drawn as sprites are a pool whether or not a line changes the Array: setup's
        # things are put in the pool, and the lines that walk it change the things.
        return changed_array_room(array, place, sized: false) if key.nil? && drawn_things_array?(array) && path_of(array)

        # No line met so far changes the Array: it is read as a table (Shortcuts :array_tables).
        return nil if @builder.shortcuts.proved?(:array_tables) { key.nil? }

        key && make_array_room(array, @paths[array] ||= key.path, place)
      end

      # A read of an Array out of one of several Hashes would need its room found through the Hash,
      # which is not built.
      def refuse_room_of_chosen_hash!(object, start, place)
        return unless object.instance_of?(Hash) && PooledArray === start

        raise Refused.not_built_yet(place, "An Array in a Hash, where a name holds one of several Hashes,")
      end
      private :refuse_room_of_chosen_hash!

      # Makes the pool of each Array setup holds that has things drawn as sprites and that no line
      # of the game met. Setup's places still hold it, so Ruby holds its things, and they are
      # shown. +made+ is setup's Arrays made with `capacity:`, each to its PerFrameVerbs::SpritePlace;
      # an Array written without one, as `[Drop.new(1, 2)]` or what `map` makes, stands where setup
      # made its things (PerFrameVerbs#array_sprite_place).
      def make_unmet_drawn_rooms(made)
        arrays = made.keys.concat(setup_arrays.reject { |array| made.key?(array) })
        arrays.each do |array|
          next if @array_rooms.key?(array) || !drawn_things_array?(array) || !path_of(array)

          changed_array_room(array, @builder.array_sprite_place(array)&.made_at, sized: false)
        end
      end

      # Every Array the game's own fields and locals lead to, each once. Read at the end of a build
      # from what the game holds, so it asks no search of a path for any of them.
      def setup_arrays
        arrays = []
        roots = [*root_objects.map(&:first), *own_game_values, *block_self_objects.map(&:first)]
        each_object_reached(roots) { |object| arrays << object if Array === object }
        arrays.uniq(&:__id__)
      end

      # What the game wrote for +array+, an Array setup holds, for a message, or nil.
      def written_array_name(array)
        path = path_of(array) and written_place(path)
      end

      # Does +array+, an Array setup made, hold things of a Struct that is `drawn_as` a picture? Its
      # first item says: a row of a table such as `[3, Walker.new(8, 8)]` is no Array of things.
      def drawn_things_array?(array) = DSL::StructSettings.drawn_thing?(array.first)
      private :drawn_things_array?

      # The Structs some Array of the build draws things of.
      def drawn_classes = @array_rooms.values.grep(DrawnArray).flat_map { |drawn| drawn.room.classes }.uniq

      # The game's lines use the Array +array+, which setup made.
      def note_array_used(array) = @used_arrays[array] = true

      # The Arrays the game uses that hold a thing drawn as sprites after a first item that is nil,
      # a number or a plain Struct, and so draw none of their things. A row of a table, an item of
      # another Array, is not one. Each with its name, the first thing, and the line that read it
      # where it is a constant's.
      def misplaced_drawn_arrays
        held = (setup_arrays + @constant_arrays.keys).uniq(&:__id__)
        rows = {}.compare_by_identity
        held.each { |outer| outer.each { |item| rows[item] = true if Array === item } } # rubocop:disable Style/CaseEquality -- any value
        held.filter_map do |array|
          next if rows.key?(array) || !(@used_arrays.key?(array) || @array_rooms.key?(array))

          thing = thing_after_other_first(array) or next
          written, line = @constant_arrays[array]
          path = path_of(array)
          [array, path ? written_place(path) : written, thing, line]
        end
      end

      private def thing_after_other_first(array)
        return if array.empty? || DSL::StructSettings.drawn_thing?(array.first)

        first = array.first
        return unless first.nil? || Numeric === first || Struct === first # rubocop:disable Style/CaseEquality -- any value

        array.find { |item| DSL::StructSettings.drawn_thing?(item) }
      end

      # The constant Arrays of things drawn as sprites that the game's lines read and that no pool
      # holds: each as the Struct, the constant's name and the line that read it.
      def drawn_constant_arrays
        @constant_arrays.filter_map do |array, (written, line)|
          [array.first.class, written, line] if drawn_things_array?(array) && !@array_rooms.key?(array)
        end
      end

      # The first known ArrayKey whose path leads to +array+, or nil. While a walk runs, the objects the known paths
      # lead to are listed once and found by identity, since the walk asks it of every Array it
      # meets; between walks setup runs and each ask follows the paths.
      def array_key_of(array)
        return @array_keys.find { |key| object_at(key.path).equal?(array) } unless walking?

        @array_key_index ||= @array_keys.each_with_object({}.compare_by_identity) do |key, index|
          object = object_at(key.path)
          index[object] ||= key if object
        end
        @array_key_index[array]
      end
      private :array_key_of

      # Forgets what a walk learnt of where objects are, since a root, a part or a local changed.
      # With +holders+ false the HolderIndex stays, where what changed holds nothing it answers
      # for (#note_root_names).
      def forget_unreached(holders: true)
        @unreached.clear
        @rivals_stale = true
        @array_key_index = nil
        @path_search = nil
        forget_holders if holders
      end
      private :forget_unreached

      # Who holds the objects setup made (HolderIndex). In a build #refuse_shared_setup_things! and
      # #fields_holding ask it; it is public for the test of when it goes stale. It is kept while no
      # line of setup runs between one question and the next, which is while a walk runs
      # (#while_walking) and once the game block has ended. Before that, setup runs between walks,
      # and each question makes a new one. A kept one is dropped where a place comes to hold
      # something else (#forget_holders).
      def holder_index
        return HolderIndex.new(self) unless walking? || setup_finished?

        @holder_index ||= HolderIndex.new(self)
      end

      # Drops the kept HolderIndex, since a place holds something else: a root, a part or a local
      # changed (#forget_unreached), or the build wrote an item of a Hash the walk made, kept the
      # answer of a call or of a library's `||=`, or put parts back.
      def forget_holders = @holder_index = nil

      # A verb of the library's own kept +made+ in a field with `||=`. It can be an object the game
      # handed the verb (`camera_follows` keeps what it follows), so it can be one more holder. A
      # number, a name, a flag or a handle of the framework's is none.
      def note_library_memo(made)
        forget_holders unless holds_no_parts?(made)
      end

      # Is +value+ one that holds no object: a number, a Symbol, a String, nil, true, false or a
      # handle of the framework's? An object with no Kernel answers no such question, so it is not.
      private def holds_no_parts?(value)
        return false unless ::Kernel === value # rubocop:disable Style/CaseEquality -- any object, a BasicObject too

        holds_nothing?(value) || true.equal?(value) || false.equal?(value) || never_holds_parts?(value)
      end

      # The room of +array+, which the line at +place+ changes; +sized+ where it changes the size.
      def changed_array_room(array, place, sized:)
        path = path_of(array)
        raise Refused.not_built_yet(place, "#{@builder.made_arrays.unreached_words(array)}, and changed,") unless path

        room = @array_rooms[array] || make_array_room(array, path, place)
        @written << ArrayKey.new(path: path)
        @written << ArraySizeKey.new(path: path) if sized
        room.note_sized! if sized
        room
      end

      # The game was found to give +room+'s Array, which setup left empty, an item of the room's kind.
      def note_array_kind(room) = @written << ArrayKindKey.new(path: room.known_by || path_of(room.array), kind: room.kind)

      # The kind of item the game was found to give the Array known by +path+, or nil.
      def array_kind_learnt(path)
        kinds = @known.grep(ArrayKindKey).select { |key| key.path == path }.map(&:kind)
        kinds.one? ? kinds.first : nil
      end

      # Did the builds before find +key+?
      def known?(key) = @known.include?(key)

      def note_found(key) = @written << key

      # Each variable an earlier build found a bound for, and the highest it found, but for those a
      # later one found none.
      def bounded_names
        @bounded_names ||= @known.grep(BoundedName).reject { |fact| known?(UnprovenLoop.new(index: fact.name, proof: :set)) }
                                 .group_by(&:name).transform_values { |facts| facts.map(&:below).max }
      end

      # The bounds earlier builds found for the variable +name+.
      def bounds_learnt(name) = known_of(BoundedName).select { |fact| fact.name == name }

      def bound_of(name) = bounded_names[name]

      # The place +key+ picks a scene and no line walked so far writes it (FixedPicks).
      def note_fixed_pick(key)
        note_found(key)
        note_found(FixedPickKey.new(place: key))
      end

      # The variables of the places #note_fixed_pick noted that no line of this build wrote, by
      # name. Asked once every line is walked.
      def unwritten_picked_variables
        known_of(FixedPickKey).filter_map { |noted| @variables[noted.place]&.handle&.name unless @written.include?(noted.place) }
      end

      # What the builds before found of the kind +kind+, a class of key.
      def known_of(kind) = (@known_of ||= {})[kind] ||= @known.grep(kind)

      # A field of a part setup made that a make-once `||=` set while building, and what it held,
      # which #put_back_once_fields puts back when the build ends: the build never changes a part
      # setup made, and a part made outside the game block is the same object in the next build.
      def note_once_field(object, name, was) = @once_fields << [object, name, was]

      # Drops no HolderIndex: the build has ended, and nothing asks who holds what after it.
      def put_back_once_fields
        @once_fields.each { |object, name, was| Places.set_field(object, name, was) }
        @once_fields.clear
        put_back_items
      end

      # A make-once of a field that ran while building: the field's object and what it +made+, the line (its
      # +source+ as written and its +place+), the +marks+ of where it was reached (Builder#statement_mark), and
      # what its right side was worked out from (Once::AnswerKey).
      SetupMakeOnce = Data.define(:object, :made, :source, :place, :marks, :answer_key)

      # A read or a write of +object+'s field +name+ by per-frame code at +place+. Beside a make-once of it
      # made as the game plays (Once#played_make_once), or ahead of one that runs while building, the field
      # is shared (#share_make_once). +routine+ is the `func` or `scene` it is in.
      def note_field_use(object, name, place, routine: nil)
        key = [object.__id__, name]
        share_make_once(object, name, place) if @owned_fields.key?(key) && !shared_make_once?(object, name)

        @field_uses[key] ||= FieldUse.new(place: place, routine: routine)
      end

      # The first use of a field the build met.
      FieldUse = Data.define(:place, :routine)

      # +object+'s field +name+ set by a make-once at +place+ made as the game plays. It is noted as
      # written, so the next build knows it played from the start: a once that can reach it is
      # made as the game plays, since Ruby reads nil there before the make-once runs and its
      # answer after, which only the game knows. False where the field is shared instead.
      def note_make_once_field(object, name, place)
        key = [object.__id__, name]
        if @field_uses.key?(key) || ![nil, place.offset].include?(@owned_fields[key])
          share_make_once(object, name, place)
          return false
        end

        @owned_fields[key] = place.offset
        @written << field_key(object, name, place)
        note_write_line(object, name, place)
        true
      end

      # +made+ (SetupMakeOnce), a make-once of field +name+, ran as setup code: on the paths from +mark+, where the
      # build stands, the field holds its answer. Ruby has nil there until then, so a line or a once walked
      # before it that reads the field is wrong.
      def note_setup_make_once(name, made, mark)
        key = [made.object.__id__, name]
        @setup_make_onces[key] = made
        note_used_before_made(made.object, name, @field_uses[key]) if @field_uses.key?(key)
        watch_field(made.object, name, made.place) if @once_reached.key?(made.object)
        note_made_here(made.object, name, mark)
      end

      # A field a make-once sets was used, by +use+, before the walk met that. A routine that did is walked after
      # the others from the next build on, since the order routines are written in is not the one they run in.
      def note_used_before_made(object, name, use)
        late = use.routine && LateRoutineKey.new(routine: use.routine)
        return @written << late if late && !@known.include?(late)

        share_make_once(object, name, use.place, UNMADE_READ)
      end
      private :note_used_before_made

      # Is +routine+ walked after the others in this build?
      def late_routine?(routine) = @known.include?(LateRoutineKey.new(routine: routine))

      # How many removed things the pool named +pool_name+ keeps a copy of, or nil where it is not
      # built to copy a thing as it is taken out.
      def pool_removed_rows(pool_name)
        @known.grep(PoolKeepsRemovedKey).select { |key| key.pool_name == pool_name }.map(&:rows).max
      end

      def note_pool_keeps_removed(pool_name, rows) = @written << PoolKeepsRemovedKey.new(pool_name: pool_name, rows: rows)

      # Is +routine+ walked twice in this build (Rehearsal)?
      def rehearsed_body?(routine) = @known.include?(RehearsedBodyKey.new(routine: routine))

      # Are the nil tests of the handles that +line+ makes played in this build (UnmadeHandles)?
      def tested_handle_line?(line) = @known.include?(UnmadeHandles::Tested.new(line: line))

      def tested_handle_lines = @known.grep(UnmadeHandles::Tested).map(&:line)

      # Does this build answer the nil tests of the handles that +line+ makes itself?
      def untested_handle_line?(line) = @known.include?(UnmadeHandles::Untested.new(line: line))

      # Does this build answer a nil test of a handle itself, where the game does not play it?
      def untested_handle_lines? = @known.any?(UnmadeHandles::Untested)

      # This build played one, so the build after needs to know the line still.
      def note_tested_handle_line(line) = @written << UnmadeHandles::Tested.new(line: line)

      # +routine+ is walked twice from the next build on.
      def note_rehearsed_body(routine) = @written << RehearsedBodyKey.new(routine: routine)

      # +routine+ is walked after the others from the next build on.
      def note_late_routine(routine) = @written << LateRoutineKey.new(routine: routine)

      # +gates+, the scene gates this build read with the game loop's dispatch in the tree, are given to the next build.
      def note_loop_gates(gates) = @written << LoopGatesKey.new(gates: gates)

      # The scene gates an earlier build recorded for the game loop, or none.
      def loop_gates = known_of(LoopGatesKey).first&.gates || {}

      # A make-once of +object+'s field +name+ at +place+ is reached, its right side worked out from
      # +answer_key+, where one ran while building before. Ruby keeps the answer of whichever runs first:
      # the one before where it is on this path, and otherwise either, which must be the same.
      def note_setup_make_once_again(object, name, place, mark, answer_key)
        made = @setup_make_onces[[object.__id__, name]] or return
        share_make_once(object, name, place, TWO_MAKERS) unless made_on_path?(made) || same_answer_here?(made.answer_key, answer_key)

        note_made_here(object, name, mark)
      end

      # Does setup code worked out from +made+ give here what it does from +given+ (Once::AnswerKey)? Not where
      # Ruby may have nil here in a field that it read.
      def same_answer_here?(made, given)
        Once.same_answer?(made, given) && made.reads.none? { |object, name| unmade_here?(object, name) }
      end

      # +object+'s field +name+ is read at +place+ by per-frame code, where a make-once that ran while building
      # may have set it. On a path that none of them is on, Ruby may have nil there, so it is shared. In a
      # `func`, +routine+, the paths are those of the calls of it, which are known once all is recorded
      # (#share_unproven_reads).
      #
      # ### A read that only asks the part something
      #
      # Where the read is the +receiver+ of a call of a method nil has not got (`@field.step`), Ruby stops the
      # game there if it is nil, so in every game that goes on it is the part. A place that may hold nil stops
      # it too, and it is one where it can be and holds no nil. Where it cannot (#placeable?), or a field of
      # the part holds nil, the part is the part made while building, and no game that Ruby plays can
      # tell: a room for it would cost its slots and the search of them, and nothing needs one.
      def note_unmade_read(object, name, place, routine: nil, receiver: false)
        return unless unmade_here?(object, name)
        return if receiver && !placeable?(object, name, with_nil: false)
        return share_make_once(object, name, place, UNMADE_READ) unless routine

        @routine_reads << RoutineRead.new(object: object, name: name, place: place, routine: routine)
      end

      # A read in a `func` of a field that a make-once outside it sets.
      RoutineRead = Data.define(:object, :name, :place, :routine)

      # A `call` per-frame code makes in +routine+ (nil outside one), and the fields, as keys of
      # @setup_make_onces, that a make-once on its path sets.
      RoutineCall = Data.define(:routine, :made)

      # +call+, the statement of a `call` in +routine+, was recorded here.
      def note_call(call, routine)
        made = @setup_make_onces.select { |_, each| made_on_path?(each) }.keys
        @routine_calls[call] = RoutineCall.new(routine: routine, made: made)
      end

      # Each field read in a `func` that +program+ may call on a path no make-once of it is on, shared.
      def share_unproven_reads(program)
        return if @routine_reads.empty?

        calls = program.walk.select { |node| IR::Reach.routines_named([node]).any? }
        functions = program.walk.filter_map { |node| node.name if node.kind == :func }.to_set
        @routine_reads.each do |read|
          key = [read.object.__id__, read.name]
          share_make_once(read.object, read.name, read.place, UNMADE_READ) unless made_at_calls?(read.routine, key, calls, functions)
        end
      end

      # Does a make-once that ran while building set +object+'s field +name+?
      def setup_made?(object, name) = @setup_make_onces.key?([object.__id__, name])

      # Every field, and item of a Hash (ItemName), that a make-once made while building, each as
      # [object id, name]. Ruby holds nil there until the line runs, and the game keeps no note
      # that tells, so a test does not read it (KeptNames).
      def setup_made_places = @setup_make_onces.keys

      # May Ruby still have nil in +object+'s field +name+ here, where a make-once that ran while building set it?
      def unmade_here?(object, name)
        made = @setup_make_onces[[object.__id__, name]]
        !made.nil? && !made_on_path?(made)
      end

      # A once or a make-once that runs while building can reach the objects of +snapshot+ (#reach), and with
      # one a field that a make-once sets, met before or later. Whether it reads the field, the next build
      # watches for (SetupWatch).
      def note_once_reach(snapshot, place)
        snapshot.each_key { |object| @once_reached[object] = true }
        @setup_make_onces.each { |(_, name), made| watch_field(made.object, name, place) if snapshot.key?(made.object) }
      end

      # The fields the onces of this build are watched for, each [object, name].
      def watched_fields
        @watched_fields ||= @known.grep(WatchedFieldKey)
        @watched_fields.filter_map { |key| (object = object_at(key.path)) && [object, key.name] }
      end

      # Is `||=` of +object+'s field +name+ a test of it and a write in this build?
      def shared_make_once?(object, name)
        path = path_of(object) or return false
        key = SharedMakeOnceKey.new(path: path, name: name)
        @known.include?(key) || @written.include?(key)
      end

      # A once walked with no flag turned out not to fit that (Once#unflagged_once): what this build
      # has learnt by now holds, the walk of the once's own lines in it, and nothing learnt later
      # does.
      def note_once_walk_unfit = @written_before_unfit_walk ||= @written.dup

      # What the next build carries on from a build that had such a walk, or nil where it had none:
      # what it had learnt by then, and every once found since to need its flag or its test.
      def carried_past_unfit_walk
        return unless @written_before_unfit_walk

        @written_before_unfit_walk | @written.grep(OnceFlagKey) | @written.grep(SharedMakeOnceKey) | @written.grep(PlayedItemsKey)
      end

      # The `once` at +site+ keeps a flag, from the next build on.
      def note_once_needs_flag(site) = @written << OnceFlagKey.new(site: site)

      # Asked of what the builds before found, so every line of one build takes the once the same
      # way.
      def once_flagged?(site) = @known.include?(OnceFlagKey.new(site: site))

      # The name of the flag that says +object+'s `#{name} ||=` has run.
      def memo_flag_name(object, name) = :"#{memo_label(object, name)}_ran"

      # What the names of the variables that keep +object+'s `#{name} ||=` start with.
      def memo_label(object, name) = chosen_name(object, name) || place_label([*path_of(object), name])

      # +variable+, one that keeps the memo of the field, takes the mark `game_variables` gives it.
      def note_memo_variable(variable, object, name)
        @builder.note_unsaved_variable(variable) if marked_unsaved?(object, name)
      end

      # The variable of +object+'s field +name+, or nil where the walk has made none.
      def field_variable_name(object, name)
        path = path_of(object) or return nil
        @variables[FieldKey.new(path: path, name: name)]&.handle&.name
      end

      # Each `||=` of +object+'s field +name+, met at +place+, is a test of it and a write from the next
      # build on: this one goes on, to find the others. Where the field holds what no place that may hold nil
      # can, that is refused, for +reason+ (UNMADE_READ or TWO_MAKERS).
      def share_make_once(object, name, place, reason = nil)
        return share_item(object, name, place, reason) if name.is_a?(ItemName)

        return @unplaceable << unplaceable_message(object, name, place, reason) if reason && setup_made?(object, name) && !placeable?(object, name)

        key = field_key(object, name, place)
        @written << key << SharedMakeOnceKey.new(path: key.path, name: key.name)
      end

      # +made+, a part that a line makes once while building, may be in a place that holds one of several objects where the
      # line has not been walked yet: on the passes after it ran, the place holds it there. The field its make-once sets
      # holds nil until then, from the next build on, and the part is one the game makes.
      def note_held_before_made(made)
        (object, name), record = @setup_make_onces.filter_map do |(_, field), each|
          [[each.object, field], each] if !each.object.instance_of?(Hash) && Places.same?(each.made, made)
        end.first
        return share_make_once(object, name, record.place) if record && placeable?(object, name)

        if made.instance_of?(Hash)
          @unplaceable << "A Hash that a line makes each pass is held by a place that lasts past the pass, and read before that line. " \
                          "The build does not have the Hash there. To fix this, keep each number in a variable of its own, or read the place " \
                          "only after the line that makes the Hash."
          return
        end

        at = record ? record.place : @builder.unmade_handles.made_at(made)
        line = if record then "The line `#{record.source}`"
               elsif at then "This line"
               else "A `once`"
               end
        @unplaceable << "#{at ? "#{at}: " : ''}#{line} makes #{Kinds::Variable.class_words(made)}, and a place that holds one of several " \
                        "objects can hold it before the line in a pass. The build does not have the object there. To fix this, make the part above the game loop."
      end

      # Why a field a make-once set while building must be one that may hold nil: a line that reads it, or a
      # second one that sets it.
      UNMADE_READ = :unmade_read
      TWO_MAKERS = :two_makers

      # Refuses the first field #share_make_once found that no place can hold. Asked once the build is settled,
      # since a place found later may be what the line reads.
      def refuse_unplaceable!
        raise Refused, @unplaceable.first if @unplaceable.any?
      end

      # May the place at +site+ hold nil, as far as the build has seen?
      def or_nil?(site) = (key = OrNilPlace.new(site: site)) && (@known.include?(key) || @written.include?(key))

      def note_or_nil(site) = @written << OrNilPlace.new(site: site)

      # May the place at +site+ hold true or false at one time and a whole number at another, as far
      # as the build has seen?
      def mixed?(site) = (key = MixedPlace.new(site: site)) && (@known.include?(key) || @written.include?(key))

      def note_mixed(site) = @written << MixedPlace.new(site: site)

      # May the place at +site+ hold nil beside true or false and a whole number, as far as the
      # build has seen?
      def mixed_nil?(site) = (key = MixedNilPlace.new(site: site)) && (@known.include?(key) || @written.include?(key))

      def note_mixed_nil(site) = @written << MixedNilPlace.new(site: site)

      # May the place at +site+ hold a String beside true or false or a whole number, as far as the
      # build has seen?
      def mixed_words?(site) = (key = MixedWordsPlace.new(site: site)) && (@known.include?(key) || @written.include?(key))

      def note_mixed_words(site) = @written << MixedWordsPlace.new(site: site)

      # May the place at +site+ hold a Symbol beside true or false or a whole number, as far as the
      # build has seen?
      def mixed_symbol?(site) = (key = MixedSymbolPlace.new(site: site)) && (@known.include?(key) || @written.include?(key))

      def note_mixed_symbol(site) = @written << MixedSymbolPlace.new(site: site)

      # May the place at +site+ hold a fraction beside true or false or a whole number, as far as
      # the build has seen?
      def mixed_fraction?(site) = (key = MixedFractionPlace.new(site: site)) && (@known.include?(key) || @written.include?(key))

      def note_mixed_fraction(site) = @written << MixedFractionPlace.new(site: site)

      def picked_names_known(site) = [*@known, *@written].grep(PickedNameAt).filter_map { |at| at.name if at.site == site }

      def note_picked_name(site, name) = @written << PickedNameAt.new(site: site, name: name)

      # The Strings the place at +site+ has been given, as far as the build has seen, in the order
      # they were found.
      def words_at(site)
        [*@known, *@written].grep(WordsPlace).select { |key| key.site == site }.map(&:words).uniq
      end

      def note_words(site, words) = @written << WordsPlace.new(site: site, words: words)

      # Has the game more Strings than a signed byte numbers, as far as the build saw? Every place
      # that holds one keeps its number in two bytes from the next build on.
      def words_wide? = @known.include?(WordsWide.new) || @written.include?(WordsWide.new)

      def note_words_wide = @written << WordsWide.new

      # Does the read known by +site+ give nil in this build?
      def nil_answer_site?(site) = @known.include?(NilAnswerSite.new(site: site))

      # The reads of +sites+ that stop the game and are to give nil: none that a build had to give
      # its stop back.
      def nil_answers_to_try(sites)
        return Set.new if @known.include?(NilStopSite.new(site: nil))

        sites.reject { |site| @known.include?(NilStopSite.new(site: site)) }.to_set { |site| NilAnswerSite.new(site: site) } - @known
      end

      # Is this a build that tries reads as nil?
      def trying_nils? = @known.include?(NilsTried.new)

      def shared_nils_tried? = @known.include?(SharedNilsTried.new)

      # The reads known by +sites+ give nil from the next build on. Gives whether any did not in this one.
      def note_nil_answer_sites(sites)
        fresh = sites.map { |site| NilAnswerSite.new(site: site) }.reject { |key| @known.include?(key) }
        @written.merge(fresh)
        fresh.any?
      end

      # The kind the place at +site+, which holds nil first, was found to be given, or nil.
      def held_kind(site, place)
        kinds = [*@known, *@written].grep(HeldKind).select { |key| key.site == site }.map { |key| held_kind_now(key.kind) }
        kinds = kinds.uniq { |kind| kind.is_a?(Kinds::MadeKind) ? kind.kind_name : kind }
        raise Refused.not_built_yet(place, "A place that holds nil, then values of two kinds,") if kinds.size > 1

        kinds.first
      end

      # +kind+, as a place was found to be given it: the class of an object kept by value then, whose objects are in a
      # room in this build.
      def held_kind_now(kind)
        kind.is_a?(Kinds::MadeKind) && @builder.room_class?(kind.kind) ? kind.kind_name : kind
      end
      private :held_kind_now

      def note_held_kind(site, kind) = @written << HeldKind.new(site: site, kind: kind)

      # Does a place that holds nil first, or one of several objects, hold one of a class, as far as the build has seen?
      def nil_or_object?(known)
        found = [*known, *@written]
        return true if found.grep(HeldKind).any? { |key| key.kind.is_a?(String) || key.kind.is_a?(Kinds::MadeKind) } || found.any?(ChoicePlace)

        # An Array setup left empty that the game adds objects to (ObjectArrayRoom) may be read before the line that makes one.
        found.grep(ArrayKindKey).any? { |key| key.kind.is_a?(String) }
      end

      # Does the place at +site+ hold one of several objects, as far as the builds before found?
      def choice?(site) = @known.include?(ChoicePlace.new(site: site))

      # What it may hold (Choices::InRoom, Choices::APart), as far as they found.
      def choice_members(site) = (@choice_members ||= @known.grep(ChoiceMember).group_by(&:site)).fetch(site, []).map(&:member)

      def note_choice(site) = @written << ChoicePlace.new(site: site)
      def note_choice_member(site, member) = @written << ChoiceMember.new(site: site, member: member)
      def note_room_class(kind_name) = @written << RoomClass.new(kind_name: kind_name)

      # What +object+, a part setup made, is known by from one build of the game to the next, and the object known by +key+:
      # the path setup's locals reach it by, or the name of the constant that holds it.
      def part_key(object)
        made_once = @setup_make_onces.each_value.any? { |record| !record.object.instance_of?(Hash) && Places.same?(record.made, object) }
        (made_once && setup_path(object)) || body_made_path(object) || path_of(object) || @constant_parts[object]
      end

      # The line of a scene or `func` body that made +object+, a handle: the same in every build.
      # The place in the list of declared sprites that also reaches it changes with the order
      # bodies are walked in.
      def body_made_path(object)
        @made.find { |made, path| path.first == :body && Places.same?(made, object) }&.last
      end

      # The +line+ of +file+, in the scene or `func` +routine+, made +handle+ for +name+. The first
      # it makes is known by the name alone, and one after it by the name and how many came before.
      def note_made_by_body(handle, routine, name, file, line)
        made_before = @body_made_counts[[routine, name, file, line]]
        @body_made_counts[[routine, name, file, line]] += 1
        note_made(handle, [:body, routine, made_before.zero? ? name : [name, made_before].freeze, file, line])
      end

      # A place that holds one of several parts was asked for the part a scene or `func` body
      # makes at +key+ (#note_made_by_body) where the walk has not made it: in the same body before
      # the line, or in a body that the part's own body reads in turn.
      def note_unmade_body_part(key)
        file, line = key.last(2)
        @unplaceable << "#{file}:#{line}: This line makes a part in a scene or `func` body, and a place that holds one of several " \
                        "parts can hold it before this line in the same body. The build does not have the part " \
                        "there yet. To fix this, make the part above the game loop, or read the place in another scene."
      end

      def part_at(key) = key.first == :constant ? Object.const_get(key.last) : object_at(key)

      # +object+ is read from the constant +name+ of +owner+.
      def note_constant_part(object, owner, name)
        @constant_parts[object] ||= [:constant, owner.equal?(Object) ? name.to_s : "#{owner.name}::#{name}"].freeze
      end

      # Can no room hold +object+, a part setup made?
      def in_no_room?(object) = !unplaceable_words(object).nil?

      # Can no place keep +object+ by value (Kinds::MadeVariable): does it hold what no variable does?
      def in_no_place_by_value?(object, within = [])
        return false if within.any? { |each| Places.same?(each, object) }

        Kinds::MadeVariable.fields_of(object).each_value.any? do |held|
          next false if held.nil?
          next in_no_place_by_value?(held, [*within, object]) if Kinds::MadeVariable.keepable?(held)

          held.is_a?(DSL::Value) || Kinds.of(held).nil?
        end
      end

      # The fields of the room an earlier build made for the class named +kind_name+, or nil.
      def room_fields(kind_name) = @known.grep(RoomFields).reverse.find { |key| key.kind_name == kind_name }&.fields

      # A binding of a game block, whose locals are where the paths to setup's objects start.
      def note_root(binding)
        note_root_names(binding) unless @roots.any? { |root| root.equal?(binding) }
        note_block_self(binding.receiver)
      end

      # The names of +binding+'s locals, which no later line of setup adds to or takes from.
      def note_root_names(binding)
        @roots << binding
        @root_names[binding] = binding.local_variables.to_set
        @objects_by_local_name && add_objects_by_local_name(@objects_by_local_name, binding)
        @owned_stale = true
        forget_unreached(holders: may_change_holders?(binding))
      end

      # Can the locals of +binding+, one more root, change who holds what setup made? Not where
      # each holds a number, a name, a flag, a handle of the framework's or a list of recorded
      # statements, as the locals of a block of the library's own do, and one is met at each walk
      # of a pool.
      private def may_change_holders?(binding)
        @root_names.fetch(binding).any? do |name|
          object = binding.local_variable_get(name)
          !holds_no_parts?(object) && !statement_list?(object)
        end
      end

      # Is +object+ a list of statements the build recorded? No Array of the game's holds one.
      private def statement_list?(object)
        ::Array === object && !object.empty? && object.all?(IR::Node) # rubocop:disable Style/CaseEquality -- any object, a BasicObject too
      end

      # Runs the block, a walk of game code. No line of setup runs while it does, so setup's locals hold what they held
      # when it began (a once that runs as setup code says so, #locals_changed!), and what the walk learns of where
      # setup's objects are can be kept until it ends.
      def while_walking(&)
        @walking += 1
        @walking == 1 ? stale_fields.while_walking(&) : yield
      ensure
        @walking -= 1
        locals_changed! if @walking.zero? && !@setup_finished
      end

      def walking? = @walking.positive?

      # The fields that the console counts in the setting up (StaleFields).
      def stale_fields = @stale_fields ||= StaleFields.new(@builder, self)

      # The object whose field +key+ (a FieldKey) is, as this build found it, or nil. +selves+ are
      # objects known by another road, each [object, path].
      def object_of_key(key, selves)
        found = @written_objects&.[](key) and return found

        object, path = selves.find { |_object, each| each && key.path.first(each.size) == each }
        return object_at(key.path) unless path

        key.path.drop(path.size).reduce(object) { |held, step| (part_at_step(held, step) or return nil).last }
      end

      # The game block has run to its end, so no setup code runs between one walk and the next: a once that runs while
      # building still says so (#locals_changed!), and what a walk learnt of where setup's objects are stays for the next.
      def setup_finished? = @setup_finished

      def setup_finished!
        @setup_finished = true
        locals_changed!
      end

      # Setup's locals may hold other objects than #objects_by_local_name last listed: a once is about to run, or has
      # run, as setup code that sets locals.
      def locals_changed!
        @objects_by_local_name = nil
        @owned_index = nil
        forget_unreached
      end

      # A part that is the `self` of a game block, a method of its own having declared it: a path to its fields
      # starts there where nothing else leads to it.
      def note_block_self(part)
        return unless game_part?(part) && @block_selves.none? { |each| Places.same?(each, part) }

        @block_selves << part
        @owned_stale = true
        forget_unreached
        @block_self_objects_cache = nil
        @block_selves_by_step = nil
      end

      # An object a part of per-frame code made once (Once), where paths to its fields start too:
      # +path+ names the line that made it, the same from one build to the next.
      def note_made(object, path)
        @made << [object, path]
        if @path_search&.adds_start_without_parts?(object)
          return note_made_part_without_parts(object, path)
        end

        forget_unreached
      end

      # A search that has gone over every object setup reaches, given +object+ as one more start,
      # when it is a handle of the framework's that was reached by no path: it never holds
      # anything, so no other object's path can change, since none goes through it, and none that
      # was unreached can be reached through it. So only +object+ is answered anew, and the search
      # is kept for the many such handles a walk makes in turn, not begun again from setup's
      # locals for each. Anything else (a Hash or Array a walk may fill after it is noted, a part
      # of the game's, one the search reached already, a search not at its end) begins a new
      # search, as #forget_unreached does.
      def note_made_part_without_parts(object, path)
        @path_search.add_start_without_parts(object, path)
        @unreached.delete(object)
        @rivals_stale = true
        @array_key_index = nil
      end
      private :note_made_part_without_parts

      # A Hash a literal in per-frame code made, whose items the game changes: reached by +path+,
      # the line's own, the same from one build to the next. Each time the walk meets the line is a
      # new Hash at the same path, so the one before is no longer what the path reaches: the
      # variables of its items are the same ones, set again where the literal runs.
      def note_made_hash(hash, path)
        # The Hash the path reached before goes, and with it the paths through it.
        return note_made(hash, path) unless @made.reject! { |_object, made_path| made_path == path }

        @made << [hash, path]
        forget_unreached
      end

      # Is the local or field +key+ played in this build, as far as the build has seen?
      def played?(key) = @known.include?(key) || @variables.key?(key)

      # Each played field of an object setup made, as [object, name]: what a once may not reach.
      def played_fields
        keys = [*@known, *@variables.keys].grep(FieldKey).uniq
        keys.filter_map do |key|
          object = object_at(key.path)
          [object, key.name] unless object.nil? || object.frozen?
        end
      end

      # BasicObject's `equal?`, which a game's class cannot answer another way, found once.
      IDENTITY_TEST = Ractor.make_shareable(BasicObject.instance_method(:equal?)) # rubocop:disable VBlank/ReachAround -- which object it is, whatever the game's class says

      # Ruby's own question whether +one+ and +other+ are one object, which a game's class may answer its own way.
      def self.same?(one, other) = IDENTITY_TEST.bind_call(one, other) # rubocop:disable VBlank/ReachAround -- which object it is, whatever the game's class says

      # +object+'s field +name+ set to +value+, as Ruby sets it: a make-once's answer, and what a
      # once changed put back.
      def self.set_field(object, name, value)
        return object[name] = value if object.instance_of?(Hash) || (object.is_a?(Struct) && !name.start_with?("@"))

        object.instance_variable_set(name, value) # rubocop:disable VBlank/ReachAround -- the compiler setting and putting back setup's parts
      end

      # Does +object+ have its field +name+ at all? An instance variable never set is none, and a
      # field a once set for the first time is taken out again rather than left as nil (Places.remove_field).
      def self.field_set?(object, name)
        return true if (object.is_a?(Struct) || object.is_a?(Data)) && !name.start_with?("@")

        Kernel.instance_method(:instance_variable_defined?).bind_call(object, name)
      end

      # +object+'s instance variable +name+ taken away again, as it was before a once set it.
      def self.remove_field(object, name)
        object.remove_instance_variable(name) # rubocop:disable VBlank/ReachAround -- the compiler putting back setup's parts
      end

      # The variable a read of +object+'s field +name+ reads, or nil where it is not played.
      # A field of an object no local of setup reaches cannot be played, since no write of it can
      # be kept (#field_key), so it reads as setup left it. Nor can a field of a frozen object, which
      # no write changes (Methods#stop_on_frozen!), so no search looks for one through all setup
      # made.
      def read_field(object, name, place)
        return nil if object.frozen? && !Places.same?(object, @builder)

        return read_library_field(object, name, place) if library_field_unplayed?(object, name)

        unless path_of(object)
          note_unreached_read(object, name, place)
          return nil
        end

        key = field_key(object, name, place)
        return nil unless @known.include?(key) || @variables.key?(key)

        field_variable(key, object, name, place)
      end

      # Is +name+ a field of +object+, which is no part of the game (a handle or another object of
      # the library), that no place of the game has played, nor played before this build? Then the
      # read is as setup left it, whatever path reaches the object, and none is searched for: a
      # search goes over every object of the game, for each read. (Shortcut
      # +library_fields_unsearched+.)
      def library_field_unplayed?(object, name)
        @builder.shortcuts.proved?(:library_fields_unsearched) { !game_part?(object) && !@played_field_names.include?(name) }
      end

      # The answer of #read_field for a field that #library_field_unplayed? says is not played: nil,
      # and the read noted as one no local reached. Where the check is on (VBLANK_CHECK_SHORTCUTS),
      # the search is made too, and a field the search finds played is a fault in the proof.
      def read_library_field(object, name, place)
        if ENV.key?("VBLANK_CHECK_SHORTCUTS") && path_of(object)
          key = FieldKey.new(path: path_of(object), name: name)
          if @known.include?(key) || @variables.key?(key)
            raise "library_fields_unsearched: #{object.class}##{name} is played at #{key.path.inspect}, which the shortcut missed"
          end
        end
        note_unreached_read(object, name, place, roots: @roots.size)
        nil
      end

      # Notes the read of +object+'s field +name+ once, as the first place that made it.
      def note_unreached_read(object, name, place, roots: nil)
        @unreached_reads[[object.__id__, name]] ||= UnreachedRead.new(object: object, name: name, place: place, roots: roots)
      end

      # A read of +object+'s field +name+ at +place+, where no local of setup that the walk had met reached the object.
      # +roots+ is nil where the search found no path then. A read the search was skipped for
      # (#read_library_field) holds how many game blocks the walk had met, and is asked again when
      # its field changes (#reached_when_read?).
      UnreachedRead = Data.define(:object, :name, :place, :roots)

      # Refuses a read of a field as setup left it that a block met after it changes, by a local that only that block has.
      def refuse_changed_unreached!
        return if @unreached_reads.empty?

        changed = played_fields.to_h { |object, name| [[object.__id__, name], true] }
        read = @unreached_reads.each_pair.find { |key, each| changed.key?(key) && !reached_when_read?(each) }&.last or return

        raise Refused.not_built_yet(read.place, "A field of a part that only a block below this line reaches")
      end

      # Did the game blocks the walk had met when +read+ was made reach its object? Asked only of a
      # read whose search was skipped, and of a field that changes: the answer is the one the search
      # then would have given.
      def reached_when_read?(read)
        return false if read.roots.nil?

        starts = @roots.first(read.roots).flat_map do |root|
          @root_names.fetch(root).map { |name| [root.local_variable_get(name), [name]] }
        end
        PathSearch.new(self, [*starts, *builder_parts.map { |name, part| [part, [:self, name]] }, *@made], block_self_objects)
                  .path_to(read.object) ? true : false
      end

      # The field of +object+ that the call `object.reader` reads, where setup made the object: a
      # Struct's member of that name, or the instance variable a reader of that name stands for.
      # Nil where there is none.
      def field_read_by(object, reader)
        return nil if object.is_a?(Module) || scalar_part?(object)
        return nil if object.class.name.to_s.start_with?("VBlank::")
        return reader if object.is_a?(Struct) && object.members.include?(reader)

        field = :"@#{reader}"
        return nil if object.is_a?(Struct)

        # rubocop:disable VBlank/ReachAround -- the field a reader names
        field if object.instance_variable_defined?(field)
        # rubocop:enable VBlank/ReachAround
      end

      # The first line a build met that writes the field: its `place` ("game.rb:12"), and where it
      # is the write of a method that keeps its first answer after an early `return`, the name of
      # that method (`first_answer_method`). Known to the builds after, so a refusal can name the
      # line wherever in the game it is walked.
      WriteLineKey = Data.define(:path, :name, :place, :first_answer_method)

      # A line that gives the place at +site+, which holds one of several objects, an object or nil
      # (GivenLines::Line).
      GivenLineKey = Data.define(:site, :given)

      # Words for a refusal, so a new one is no reason to build again.
      REFUSAL_WORDS = [WriteLineKey, GivenLineKey].freeze

      # Is each of +found+, what a build learned, in +known+ already?
      def self.nothing_new?(found, known) = found.all? { |key| REFUSAL_WORDS.include?(key.class) || known.include?(key) }

      # Has this build learned anything that the builds before it had not?
      def found_new? = !Places.nothing_new?(@written, @known)

      def note_write_line(object, name, place, first_answer_method: nil)
        path = path_of(object) or return
        return if write_line(object, name)

        @write_lines[[path, name]] = key = WriteLineKey.new(path: path, name: name, place: place.to_s, first_answer_method: first_answer_method)
        @written << key
      end

      # The WriteLineKey of +object+'s field +name+, or nil.
      def write_line(object, name)
        path = path_of(object) or return
        @write_lines ||= known_of(WriteLineKey).to_h { |key| [[key.path, key.name], key] }
        @write_lines[[path, name]]
      end

      # The key of +object+'s field +name+, for a place noted as one the game keeps before any line
      # writes it (FixedPicks), or nil where no local of setup reaches the object.
      def field_key_reached(object, name, place) = path_of(object) && field_key(object, name, place)

      # The variable a write of +object+'s field +name+ goes into. +first_answer_method+ is
      # WriteLineKey's.
      def write_field(object, name, place, first_answer_method: nil)
        needs_no_copy!(object, place, @value_starts.fetch(object)) if @value_starts.key?(object)
        key = field_key(object, name, place)
        (@written_objects ||= {})[key] = object
        # A field the game sets may hold a part that no local reached until now. The walk changes none of setup's objects, so
        # the search for what each root owns and the search for paths stay as they are.
        @unreached.clear
        note_field_use(object, name, place)
        @written << key
        note_write_line(object, name, place, first_answer_method: first_answer_method)
        @write_stamps[key] += 1
        field_variable(key, object, name, place)
      end

      # How many times the walk has written the field +name+ of +object+: a number the walk kept of
      # what a write gave is good while this is as it was, whoever wrote.
      def write_stamp(object, name, place) = @write_stamps[field_key(object, name, place)]

      # A field no other build found a timer's handler or a bend to touch. A key of this is added to
      # the known keys where one did (#handler_touched_known_fields), and the next build reads that
      # field from its variable.
      NoKnownFieldKey = Data.define(:path, :name)

      # Is the field +name+ of +object+ one a read may be left out for? Not where a handler touched
      # it, and not where setup gave it a `var` or a handle's number: that variable is shared with
      # the verbs that write it (`roll`, a sprite's `move_to`), which the lines do not show as a
      # write of the field.
      def known_field_allowed?(object, name, place)
        return false if Places.field_start(object, name).is_a?(DSL::Value)

        !@known.include?(NoKnownFieldKey.new(path: path_of(object), name: name))
      end

      # A read of the field +name+ of +object+ was left out for the number the lines before gave it.
      def note_known_field_read(object, name, place, variable)
        @known_field_reads[field_key(object, name, place)] = variable.handle.name
      end

      # The keys (NoKnownFieldKey) of fields whose read was left out and whose variable +outside+
      # (the names the statements outside the main flow mention, or nil where any may) holds: a
      # handler can change the field between any two lines.
      def handler_touched_known_fields(outside)
        @known_field_reads.filter_map do |key, name|
          NoKnownFieldKey.new(path: key.path, name: key.name) if outside.nil? || outside.include?(name)
        end.to_set
      end

      # What +object+'s field +name+ holds as setup left it. A Hash's field is its item at the key +name+ (KnownHashes).
      def self.field_start(object, name)
        return object.key?(name.key) if object.instance_of?(Hash) && name.is_a?(HashPresent)
        # A key the Hash lacks starts as nil: the game adds it as it plays.
        return object.fetch(name, nil) if object.instance_of?(Hash)
        return object[name] if object.is_a?(Struct) && !name.start_with?("@")
        return members_of(object).fetch(name) if object.is_a?(Data) && !name.start_with?("@")

        # The compiler reads the field Ruby holds, as the walk reads every setup object.
        # Ruby's own method, since an object's class may answer `instance_variable_get` its own way.
        Kernel.instance_method(:instance_variable_get).bind_call(object, name)
      end

      # A Data's members and what each holds, by Data's own `to_h`, which the Data's class cannot
      # have changed.
      def self.members_of(data) = Data.instance_method(:to_h).bind_call(data) # rubocop:disable VBlank/ReachAround -- the compiler reading what setup made

      # How a message names the place +path+ leads to: `trail`, `@xs`, `keeper.@items`, `rows[0]`.
      def written_place(path)
        path.reduce("") do |written, step|
          name = step.is_a?(Array) ? step.first : step
          if step == :self then written
          elsif written.empty? then name.to_s
          elsif name.is_a?(Integer) then "#{written}[#{name}]"
          else "#{written}.#{name}"
          end
        end
      end

      # The Keys per-frame code wrote in this build.
      attr_reader :written

      # The Key of the local +name+ that a block in +file+ reaches in +scope+.
      def self.key(file, scope, name) = Key.new(file: file, scope_start: scope.location.start_offset, name: name)

      # The Key of each local that +opening+ (Source::Opening), a block or method of +file+, names.
      def self.local_keys(file, opening) = Source.locals_named(opening.node, opening.scopes).map { |scope, name| key(file, scope, name) }.uniq

      # The game variable a read of the local +key+ reads, through +binding+ (a binding of the block
      # reading it), or nil where the local is not played, and reads as Ruby has it. A local that
      # played code only reads is played too where setup set it again after a statement that
      # reads it (#numbers_set_between_played_lines): that statement saw the number before.
      def read(key, binding, place)
        unless @known.include?(key) || @variables.key?(key)
          return nil unless numbers_set_between_played_lines(key, binding.local_variable_get(key.name), place)
        end

        variable(key, binding, place)
      end

      # The game variable of the place +target+ (KeptPlaces::Target) that a save record keeps: written by a load, so
      # noted as one the game writes, which the next build reads as the game's from its first line.
      # Has a statement walked in this build written a local of setup named +name+?
      def written_local?(name) = @written.any? { |key| key.is_a?(Key) && key.name == name }

      def kept_variable(target)
        return write_field(target.object, target.name, target.place) if target.object

        write(target.key, target.binding, target.place)
      end

      # Did the last build give the local of +key+ a variable? Asked above the line that writes it.
      def written_last_build?(key) = @known.include?(key)

      # Did a line of the last build write the game block's own instance variable +name+?
      def field_written_last_build?(name) = known_of(WriteLineKey).any? { |line| line.path == [:self] && line.name == name }

      # The game variable a write of the local +key+ goes into.
      # Makes the variable of +key+, a place that a call of the setting up picks a scene by
      # (SetupSceneCalls), where game code writes the place and no line walked so far has made it.
      # +start+ is the name the setting up leaves there.
      def variable_for_setup_call(key, start, place)
        return if @variables.key?(key) || !@known.include?(key)

        owners = @builder.setup_part_owners(key, place)
        @variables[key] = @builder.with_part_owners(owners) do
          @builder.noting_lasting_places { Kinds::Variable.started(@builder, key.name, start, place, site: [key].freeze) }
        end
      end

      def write(key, binding, place)
        @written << key
        @builder.var_copies.note_assigned(binding.local_variable_get(key.name), key, key.name.to_s, place,
                                                 @builder.walking_body)
        variable(key, binding, place)
      end

      private

      def make_array_room(array, path, place)
        # Here the walk first wants an Array's settings, and setup has put its rows in by now.
        @rows_passed ||= {}.compare_by_identity
        @builder.keeping_array_settings { ArraySettings.pass_fast_to_rows(@builder.console, @rows_passed) }
        @array_fields[array] = array_field(array, path)
        pool = @builder.array_pools.pool_of(ArrayPools::Setup.new(path: path))
        return @array_rooms[array] = pool.setup_row(array, path, place) if pool

        refuse_two_kinds_added!(path, place)
        drawn = drawn_kind_of(array, path)
        return @array_rooms[array] = drawn_array(array, drawn, path, place) if drawn

        kind = object_kind_of(array, path, place)
        capacity = @builder.compiled_array_settings(array).capacity
        note_found(ObjectsHeldKey.new(kind_name: kind.name, path: path, capacity: capacity)) if kind && capacity
        room = kind ? ObjectArrayRoom : ArrayRoom
        given = kind ? { object_kind: kind } : {}
        learnt = kind ? nil : array_kind_learnt(path)
        refuse_sprite_verbs_unless_drawn!(array, place) if kind || learnt
        @array_rooms[array] = room.new(@builder, array, **given, label: array_field_chosen(array) || place_label(path), written: written_place(path),
                                                                 settings: @builder.compiled_array_settings(array), learnt: learnt,
                                                                 site: [:array_item, path].freeze, sized: @known.include?(ArraySizeKey.new(path: path)),
                                                                 place: place, part_owners: array_part_owners(array, place))
      end

      # `blocked_by` or `put_in_layer` was asked in setup of +array+, which holds things not drawn
      # as sprites (an Array made empty is known to hold them once a build has seen what the game
      # adds): no tile stops them, and they are in no layer.
      def refuse_sprite_verbs_unless_drawn!(array, place)
        settings = @builder.compiled_array_settings(array)
        if settings.blocked_by
          raise Refused.at(place, "`blocked_by` on an Array of things that are not drawn as sprites,",
                           why: "Only a thing shown as a sprite has a place to stop at a wall.",
                           fix: "To fix this, give its Struct `drawn_as`, or test walls in the game's code.")
        end
        return unless settings.layer_choice

        raise Refused.at(place, "`put_in_layer` on an Array of things that are not drawn as sprites,",
                         why: "Only a thing shown as a sprite is in a layer.",
                         fix: "To fix this, give its Struct `drawn_as`, or remove the `put_in_layer` line.")
      end

      # The Struct `drawn_as` a picture whose objects +array+ holds, setup's or those the game was found to add, or nil.
      def drawn_kind_of(array, path)
        learnt = array_kind_learnt(path)
        kind = learnt.is_a?(String) ? @builder.class_named(learnt) : array.find { |item| Kinds::MadeVariable.keepable?(item) }&.class
        kind ||= drawn_classes_added(path).first
        kind && !DSL::StructSettings.drawing_of(kind).empty? ? kind : nil
      end

      # Refuses the Array known by +path+ where the game's lines add things drawn as sprites to it,
      # and things of another kind too: no kind is learnt, and the Array would draw nothing.
      def refuse_two_kinds_added!(path, place)
        kinds = @known.grep(ArrayKindKey).select { |key| key.path == path }.map(&:kind).uniq
        return if kinds.size < 2

        drawn = kinds.grep(String).map { |name| @builder.class_named(name) }
                     .find { |each| !DSL::StructSettings.drawing_of(each).empty? } or return
        other = kinds.find { |kind| !kind.is_a?(String) || !DrawnArray.interchangeable?(drawn, @builder.class_named(kind)) } or return
        DrawnArray.refuse_second_kind!(place, written_place(path), drawn, @builder.class_named(other)) if other.is_a?(String)
        DrawnArray.refuse_other_value!(place, written_place(path), drawn, ArrayRoom::KINDS.fetch(other, "other values"))
      end

      # The Structs that the game's lines add to the Array known by +path+, where every one is drawn
      # as sprites and nothing tells them apart; otherwise none. By name, so each build chooses the
      # same one.
      def drawn_classes_added(path)
        names = @known.grep(ArrayKindKey).select { |key| key.path == path }.map(&:kind).uniq
        return [] unless names.all?(String)

        kinds = names.sort.map { |name| @builder.class_named(name) }
        return [] if kinds.empty? || kinds.any? { |each| DSL::StructSettings.drawing_of(each).empty? }

        kinds.all? { |each| DrawnArray.interchangeable?(kinds.first, each) } ? kinds : []
      end
      private :drawn_classes_added

      # +array+, of +kind+'s things drawn as sprites, as the pool it is kept as (DrawnArray). It starts empty and is
      # given a room.
      def drawn_array(array, kind, path, place)
        given = @builder.compiled_array_settings(array).capacity
        # With none given, what setup put in the Array is all it holds.
        capacity = given || (array.size unless array.empty?)
        written = written_place(path)
        unless capacity
          raise Refused.at(place, "The Array `#{written}` of #{kind.name} things drawn as sprites, with no `capacity:`,",
                           why: "The console keeps a fixed number of sprites for it, set aside before the game starts.",
                           fix: "To fix this, make it with `Array.new(capacity: 16)`, and add each thing with `<<`.")
        end
        DrawnArray.refuse_other_things!(array, kind, written, place || @builder.array_sprite_place(array)&.made_at)
        refuse_shared_setup_things!(array, kind, written, place)
        refuse_things_made_before_game!(array, kind, written, place)
        if array.size > capacity
          raise Refused.at(place, "The Array `#{written}` of #{kind.name} things drawn as sprites, which setup puts #{array.size} things in, past its `capacity: #{capacity}`,",
                           why: "The console keeps a fixed number of sprites for it, set aside before the game starts.",
                           fix: "To fix this, give it a larger `capacity:`, or put fewer things in it.")
        end

        # A pool's name has no two underscores together, which a path from a part of a class inside a module has
        # (`Shop__Counter_1_items`, #block_self_objects), so the name the build frees is of the label without them.
        label = array_field_chosen(array) || place_label(path).to_s.squeeze("_").delete_suffix("_").to_sym
        pool_name = @builder.compiled_array_name(label, array, place)
        note_array_list(array, pool_name, main: true)
        DrawnArray.new(@builder, array, kind, capacity: capacity, sized_by_setup: given.nil?, name: pool_name,
                                              written: written, place: place,
                                              settings: @builder.compiled_array_settings(array))
                  .tap { |drawn| drawn.fill_from_setup }
      end

      # Refuses +array+ where setup made none of its things, as with a constant's own Array: each
      # thing is drawn among the sprites where the game made it, so these have no place there.
      # +place+ is nil where no line of the game names the Array again.
      def refuse_things_made_before_game!(array, kind, written, place)
        return if array.empty? || @builder.array_sprite_place(array)

        message = "The Array `#{written}` of #{kind.name} things drawn as sprites holds things made before the game started, " \
                  "which cannot be drawn on the console.\n" \
                  "A thing is drawn among the sprites where the game makes it, and the game did not make these.\n" \
                  "To fix this, copy them in the game: `#{written} = STARTS.map(&:dup)`, where `STARTS` is the Array that holds them."
        raise Refused.new([place, message].compact.join(": "))
      end

      # Refuses +array+'s setup things where one is put in twice, or held by another place of
      # setup: a thing of a drawn Array is its slot in the pool, so a name for it elsewhere would
      # not be the thing that is drawn.
      def refuse_shared_setup_things!(array, kind, written, place)
        holders = holder_index
        return if array.all? { |thing| holders.times_held(thing) == 1 }

        raise Refused.at(place, "The Array `#{written}` of #{kind.name} things drawn as sprites, which setup fills with a thing put in twice or held by another place too,",
                         why: "A thing of such an Array is its slot in the console's sprites, so another name for it would not be the thing that is drawn.",
                         fix: "To fix this, make each thing new on the line that adds it: `drops << #{kind.name}.new(...)`.")
      end

      # The class of the objects +array+ holds, setup's or those the game was found to add (ObjectArrayRoom), or nil
      # for an Array of numbers. Its objects must be slots of its room, so a class not in one is put in one, and the
      # game built again (Making::NeedsRoom).
      def object_kind_of(array, path, place)
        learnt = array_kind_learnt(path)
        kind = learnt.is_a?(String) ? @builder.class_named(learnt) : array.find { |item| Kinds::MadeVariable.keepable?(item) }&.class
        return nil unless kind
        raise Refused.not_built_yet(place, "An Array of objects of a class with no name, kept on the console,") if kind.name.nil?
        ObjectArrayRoom.refuse_drawn!(kind, place)
        raise Making::NeedsRoom.new(kind, @builder) unless @builder.room_class?(kind)

        kind
      end

      # The parts the field +name+ of +object+ (+key+, a FieldKey) belongs to: those of the line of setup that made the
      # object, where that is told (SetupParts#made_owners); otherwise none, noted at +place+. A field of a scene object
      # (DSL::Scene) itself is its scene's, and the parts' open at its `scene` line, however the scene is reached:
      # `start_over scene` puts it back as the scene's `initialize` left it.
      #
      # An object a local of the game block or a scene holds only through the object it made is that object's (#owning_root):
      # told by which object each is, and never by the name a local or field gives it.
      def field_part_owners(key, object, name, place)
        owners = @builder.scene_object_owners[object] and return owners
        return once_part_owners(object, place) { field_unplaced(object, name) } if once_part_of(object)

        # The local of the game block that holds the object, whatever locals of other blocks (a constructor's parameters)
        # hold it, or share a name with a local of the game block.
        holders = game_block_locals_holding(object)
        maker = holders.find { |each| @builder.made_part_owners_found(each).is_a?(Array) }
        return @builder.setup_made_part_owners(maker || holders.first, place) if maker || holders.size == 1

        root = owning_root(object)
        if root && !root.once
          # The walk for Structs kept outside is asked of one whose making the line of its local
          # does not show: any Struct, and anything in an Array the line did not make.
          if root.local
            unseen = object.is_a?(Struct) || (root.object.is_a?(Array) && !@builder.made_part_owners_found(root.local).is_a?(Array))
            @structs_placed << [object, name, place] if unseen
            return inner_part_owners(root, object, place) unless object.equal?(root.object) && !object.is_a?(Array)
          end

          return root_part_owners(root, place, array: false)
        end

        @builder.note_unplaced_part(place, field_unplaced(object, name))
        []
      end

      # The parts of +object+, which is inside what the local of +root+ (an OwningRoot) holds. An
      # object of the game's goes with the statement that made it, and an Array or a Hash with
      # the object that holds it (SetupParts#container_owners).
      private def inner_part_owners(root, object, place)
        return @builder.setup_item_part_owners(root.local, object, place) unless Array === object || Hash === object

        @builder.setup_container_part_owners(root.local, object, holder: holder_between(root.object, object), place: place)
      end

      # The object of the game's nearest to +target+ on the way to it from +start+, or nil where
      # only Arrays and Hashes are between them.
      private def holder_between(start, target)
        seen = {}.compare_by_identity
        queue = [[start, nil]]
        until queue.empty?
          each, above = queue.shift
          next if seen.key?(each) || unchanging?(each) || each.is_a?(Module)

          seen[each] = true
          holder = Array === each || Hash === each ? above : each
          each_part(each, held_copy(each, copy: false)) do |_step, part|
            return holder if part.equal?(target)

            queue << [part, holder] unless unchanging?(part)
          end
        end
        nil
      end

      # The parts +object+, which a room keeps a slot for, belongs to, as a field's are found
      # (#field_part_owners).
      def object_part_owners(object, place)
        name = object.is_a?(Struct) ? object.members.first : object.instance_variables.first
        field_part_owners(nil, object, name, place)
      end
      public :object_part_owners

      # Why the part of the field +name+ of +object+ cannot be told (SetupParts::Unknown).
      def field_unplaced(object, name)
        kept_in = slot_keeping(object)
        words = kept_in ? "where the game changes a field (`#{name}`), of an object kept in #{kept_in}" : "where setup makes a field the game changes (`#{name}`)"
        fix = if kept_in
                "To fix this, do not keep the object in that place. Make it in a local of the game block, or do not change its fields. " \
                  "`start_over` cannot tell whether making the scene again gives a new object or hands back the one kept there."
              else
                one_local_fix(object, name)
              end
        SetupParts::Unknown.new(words: words, fix: fix)
      end

      # What to write for +object+, which more than one place holds. The parts of a scene are the
      # scene's to make, so there no line is written out. A field of the game block itself
      # (`@score`) is a local's to hold.
      def one_local_fix(object, name)
        if object.equal?(@builder)
          local = name.to_s.delete("@")
          return "To fix this, write `#{local}` in place of `#{name}`, and give `#{local}` its first value on a line of its own in the game block."
        end
        return "To fix this, keep the object in one local of the game block." if @builder.scene_objects.any? || @once_made.key?(object)

        "To fix this, keep the object in one local of the game block, `thing = #{SetupParts.making_written(object)}`, " \
          "and write `thing` in each place that holds it."
      end
      private :one_local_fix

      # An object that a `||=` or a `once` of the game block's own made while building (Once):
      # +owners+ are the parts and the scene its line is in, nil where lines in different ones give
      # it.
      OncePart = Data.define(:object, :owners)

      # A place the game changes in +part+ (a OncePart) or an object it holds, met at +place+, and
      # the +unknown+ to refuse it with, made only when it is wanted.
      OncePartAsked = Data.define(:part, :place, :unknown)

      # Notes what the once that gave +made+ made: every object +made+ is or holds that was not
      # there before. What was there is in +before+ (#reach), or reached from one of +older+: what
      # its methods read (SetupWatch#older). A once only makes new things out of what it reads
      # (OnceAllowList), so nothing else was.
      def note_once_made(made, before, older)
        return if unchanging?(made)

        there = older.empty? ? before : before.merge(reach_uncached(older.map { |object| [object, []] }, copy: false))
        reach_uncached([[made, []]], copy: false) { |object| there.key?(object) }.each_key { |object| @once_made[object] = true }
      end

      # Notes +made+, which a once of the game block's own made on a line of the parts and scene
      # +owners+, as a part that goes back with those. An object that was there before is no part of
      # theirs.
      def note_once_part(made, owners)
        return unless @once_made.key?(made) && (made.is_a?(Array) || game_part?(made))

        @once_parts[made] = OncePart.new(object: made, owners: owners)
        @owned_stale = true
      end

      # Notes that a line of the parts and scene +owners+ gives +made+ too, which an earlier line
      # made. Where that one is in other parts, which of them it goes back with cannot be told.
      def note_once_part_again(made, owners)
        part = @once_parts[made] or return
        @once_parts[made] = part.with(owners: nil) unless part.owners&.sort == owners.sort
      end

      # Notes as a place whose part cannot be told each one in a once's part that a line of another
      # scene, walked later, gives too. Asked once every line is walked.
      def note_once_parts_shared_since
        shared = @once_parts_asked.reject { |asked| @once_parts[asked.part.object].owners }
        shared.each { |asked| @builder.note_unplaced_part(asked.place, asked.unknown.call) }
      end

      # Notes as a place whose part cannot be told each field of a Struct that something outside the
      # game block keeps too: what the block gives, all that the game's classes, its constants, its
      # globals and the thread hold. `@point = Memo.point` hands back the Struct it made the first
      # time, with the numbers the game left in it, and nothing tells that from a new one. Asked
      # once every line is walked, and only of a game that puts a part back.
      def note_structs_kept_outside
        return if @structs_placed.empty?

        kept = reach_uncached(yield.map { |value| [value, []] }, copy: false) { |object| !(Kernel === object) } # rubocop:disable Style/CaseEquality -- any object, a BasicObject too
        @structs_placed.each { |object, name, place| @builder.note_unplaced_part(place, field_unplaced(object, name)) if kept.key?(object) }
      end

      # The OncePart +object+ is, or is held by and by nothing else, or nil.
      def once_part_of(object)
        return nil unless @once_made.key?(object)

        found = @once_parts[object] || owning_root(object)&.once
        found = @once_parts[found.object] if found
        found if found&.owners
      end

      # Is +found+, what an OwnedIndex says of an object, a once's part? Then what holds that object
      # is the part, where a method of its own made it (`@spare ||= Spare.new`).
      def once_part_holds?(found) = found.is_a?(OwningRoot) && !found.once.nil?

      # The parts of +object+, which is in a OncePart, noted to be asked again when every line is
      # walked, with the SetupParts::Unknown the block gives.
      def once_part_owners(object, place, &unknown)
        part = once_part_of(object)
        @once_parts_asked << OncePartAsked.new(part: part, place: place, unknown: unknown)
        part.owners
      end
      public :note_once_made, :note_once_part, :note_once_part_again, :note_once_parts_shared_since, :note_structs_kept_outside

      # The one thing that holds an object and made it: a scene object, a local of the game block,
      # or what a once made (+once+, a OncePart), which holds objects it reaches by their fields.
      # Nil where none does or where more than one reaches the object.
      OwningRoot = Data.define(:object, :scene, :local, :once) do
        def initialize(object:, scene: nil, local: nil, once: nil) = super
      end

      # The OwningRoot of +object+, or nil. An object belongs to the scene or local of the game block that reaches it, when
      # the walk from that one, stopping at any other scene or local, meets it, and nothing else does: no other root, no
      # part of the builder, and, for a scene, nothing the game handed its `initialize`, which the game made.
      def owning_root(object)
        found = owned_index.index[object]
        found.is_a?(OwningRoot) && !rival_reached.key?(object) ? found : nil
      end

      # What the walks from the roots found (#index_owned_roots), as of the roots in +roots+ and +root_objects+ (told by
      # identity). +signature+ names what the roots were made of, to see that the roots are still the same.
      OwnedIndex = Data.define(:signature, :roots, :root_objects, :index)

      # The OwnedIndex of the roots now. It is made again where setup ran (#locals_changed!) and where the roots are not
      # the ones it was made for (a scene added): a part found under a new local, or a field the walk set, leaves it as it
      # is, since no setup object changed.
      def owned_index
        return @owned_index if @owned_index && !@owned_stale

        roots = owning_roots
        signature = [roots.map { |root| [root.object.__id__, root.local] }, @builder.setup_initialized.size,
                     @builder.scene_object_made.values.sum(&:size)]
        @owned_stale = false
        return @owned_index if @owned_index && @owned_index.signature == signature

        @rival_reached = nil
        @rivals_started = nil
        @owned_index = OwnedIndex.new(signature, roots, roots.to_h { |root| [root.object, true] }.compare_by_identity, index_owned_roots(roots))
      end

      # Each object the walks from +roots+ reach, by its OwningRoot, or :shared where it is reached more than once or
      # where it is not made by the root that reaches it.
      def index_owned_roots(roots)
        index = {}.compare_by_identity
        made_sets = {}.compare_by_identity
        # Told by identity, so a walk asks of each object it meets in one lookup and not once for every root.
        root_objects_told = roots.to_h { |root| [root.object, true] }.compare_by_identity
        reached_twice = {}.compare_by_identity
        roots.each do |root|
          own_stop = ->(each) { each.is_a?(Module) || (root_objects_told.key?(each) && !each.equal?(root.object)) }
          index_owned_by(root, index, reached_twice, made_sets) { |each| own_stop.call(each) }
        end
        index
      end

      # The objects that anything that is no root reaches, as a set told by identity: what the game handed a scene, the
      # builder's parts, the self of a game block, and every other local that holds objects (the locals of an `each` block
      # or a routine's block, and a Hash, Set or Proc of the game block). Whichever of those is met first, the object is
      # shared.
      #
      # A part that is the `self` of a game block (a routine it declared) and that one root alone reaches is no rival
      # either: the routine runs on the part the root made, so the part and what it holds go back with that root, as when
      # a boss and the ship it was handed are both parts of the one scene.
      #
      # A local that holds an object one root alone reaches is not another holder of it: a constructor's parameter only
      # carried the object in, and what the part keeps of it is a field the walk from the part finds. A local holding
      # something the roots do not reach, or reaching an object through one that is not owned, is still a rival.
      #
      # Each new rival adds what it reaches to the set, and the walk from one met before is not made again: what the
      # rivals are only grows while the OwnedIndex stays.
      def rival_reached
        return @rival_reached if @rival_reached && !@rivals_stale

        owned = @owned_index
        @rival_reached ||= {}.compare_by_identity
        @rivals_started ||= {}.compare_by_identity
        rivals = [*@builder.scene_object_given.values.flatten,
                  *rival_locals(owned.roots, owned.index),
                  *class_state_objects(owned.roots), *objects_kept_by_scenes,
                  *builder_parts.map { |_name, part| part }, *@made.map(&:first).reject { |each| once_part_holds?(owned.index[each]) },
                  *@block_selves.reject { |each| owned.index[each].is_a?(OwningRoot) }]
        rivals.reject! { |each| @rivals_started.key?(each) }
        rivals.each { |each| @rivals_started[each] = true }
        reach_from_rivals(rivals, owned.root_objects)
        @rivals_stale = false
        @rival_reached
      end

      # Adds to @rival_reached each object the walk from +starts+ reaches, stopping at a root and at a class.
      def reach_from_rivals(starts, root_objects)
        queue = starts
        until queue.empty?
          object = queue.shift
          next if @rival_reached.key?(object) || unchanging?(object) || object.equal?(@builder) || object.is_a?(Module) || root_objects.key?(object)
          raise Refused.not_built_yet("setup", "An object of a class with no Kernel (a BasicObject)") unless Kernel === object # rubocop:disable Style/CaseEquality -- any object, a BasicObject too

          @rival_reached[object] = true
          each_part(object, held_copy(object, copy: false)) { |_step, part| queue << part unless unchanging?(part) }
        end
      end

      # Notes in +index+ each object the walk from +root+ reaches, stopping where the block says: +root+ where it made the
      # object and nothing else reached it, and :shared otherwise.
      #
      # An object met that an earlier walk reached too is shared, and so is every object below it, which that earlier
      # walk reached as well. +reached_twice+ holds the objects whose parts were all noted shared by a walk already, so a
      # later walk stops at one: a part many roots hold is walked twice and not once for each root.
      def index_owned_by(root, index, reached_twice, made_sets)
        seen = {}.compare_by_identity
        queue = [root.object]
        until queue.empty?
          object = queue.shift
          next if seen.key?(object) || unchanging?(object) || object.equal?(@builder) || yield(object)
          raise Refused.not_built_yet("setup", "An object of a class with no Kernel (a BasicObject)") unless Kernel === object # rubocop:disable Style/CaseEquality -- any object, a BasicObject too

          seen[object] = true
          unless object.equal?(root.object)
            if index.key?(object)
              index[object] = :shared
              next if reached_twice.key?(object)

              reached_twice[object] = true
            else
              index[object] = made_by?(root, object, made_sets) ? root : :shared
            end
          end
          each_part(object, held_copy(object, copy: false)) { |_step, part| queue << part unless unchanging?(part) }
        end
      end

      # Did +root+'s `initialize` make +object+? A scene's does when the object's own `initialize`
      # ran meanwhile (a Struct's, written in C, is seen by InitializeWatch). An Array, Hash or
      # String has none to see, so one is the root's whenever only the root reaches it, and only
      # class state (#class_state_objects) can share it.
      #
      # A block has none either: it is the root's where its `self` is an object the root made. A
      # routine that calls a block (`func(name) { action.call }`) holds it as a local, and that
      # local only carried the block in (#rival_locals). A local of the game block's is judged by
      # what ran during the whole block.
      #
      # +made_sets+ keeps, for each scene (and nil for the game block), what it made as a set told by identity, so asking
      # of every object the walks reach is one lookup each and not a scan of everything made.
      def made_by?(root, object, made_sets)
        return @once_made.key?(object) if root.once
        return true if object.is_a?(Array) || object.is_a?(Hash) || object.is_a?(String)

        made = made_sets[root.scene] ||= {}.compare_by_identity.tap do |told|
          (root.scene ? @builder.scene_object_made.fetch(root.scene, []) : @builder.setup_initialized).each { |each| told[each] = true }
        end
        return made.key?(object) || (object.is_a?(Struct) && struct_made?(root, object, made)) unless object.is_a?(Proc)

        # A block has no `initialize`: it was made where its `self` ran, so it is the root's where
        # that is an object the root made. A block made when a file loaded has the top level or a
        # class for its `self`.
        captured = Procs.binding_of(object)
        return false if captured.nil?

        made.key?(captured.receiver) || (root.scene && captured.receiver.equal?(root.scene))
      end

      # Did +root+ make the Struct +object+, which is not in +made+, what it is known to have made?
      # A Struct is told only as its recording ends, and the game loop is walked while setup's is
      # still open, so the first time each Struct is met the recordings open now are brought up to
      # date (InitializeWatch#note_open_structs). That walks the heap, so a Struct found not to be
      # made is not asked about again.
      def struct_made?(root, object, made)
        return false if @structs_asked.key?(object)

        @structs_asked[object] = true
        InitializeWatch.current.note_open_structs
        (root.scene ? @builder.scene_object_made.fetch(root.scene, []) : @builder.setup_initialized).each { |each| made[each] = true }
        made.key?(object)
      end

      # What the scenes' `initialize` made that a slot outside them still holds (MemoSlots). It may
      # be a memo a helper keeps, which making the scene again in Ruby hands back, so `start_over`
      # cannot put it back and it is no part of the scene.
      def objects_kept_by_scenes = @builder.scene_object_kept.values.flatten.map(&:object)

      # The slot that keeps +object+, or what it is reached from, as a person would name it, or nil
      # where none does. Asked where a refusal is written, so the walk is paid only then.
      def slot_keeping(object)
        @builder.scene_object_kept.each_value do |gains|
          gains.each { |gain| return gain.words if reached_from?(gain.object, object) }
        end
        nil
      end

      def reached_from?(start, target)
        seen = {}.compare_by_identity
        queue = [start]
        until queue.empty?
          each = queue.shift
          next if seen.key?(each) || unchanging?(each) || each.is_a?(Module)
          return true if Places.same?(each, target)

          seen[each] = true
          each_part(each, held_copy(each, copy: false)) { |_step, part| queue << part unless unchanging?(part) }
        end
        false
      end

      # What the classes of the roots (and of what they reach) hold in their own fields and class variables, which every
      # object of the class shares. Only the roots' own classes are looked at.
      def class_state_objects(roots)
        roots.map { |root| root.object.class }.uniq.flat_map do |kind|
          fields = kind.instance_variables.map { |name| kind.instance_variable_get(name) } # rubocop:disable VBlank/ReachAround -- the compiler reading what setup made
          shared = kind.class_variables.map { |name| kind.class_variable_get(name) } # rubocop:disable VBlank/ReachAround -- the compiler reading what setup made
          [*fields, *shared]
        end
      end

      # What every local holds that is not an owning root: the locals of every binding but the game block's own, and the
      # game block's own locals that are not roots (a Hash, a Set, a Proc, a Struct).
      #
      # +index+ is what the walks from the roots found (#index_owning_roots): a local of another binding that holds one
      # object a single root owns is left out, as it only carried the object in.
      def rival_locals(roots, index)
        setup = @builder.setup_binding
        bindings = @roots.reject { |each| each.equal?(setup) }
        held = bindings.flat_map { |binding| binding.local_variables.map { |name| binding.local_variable_get(name) } }
        held.reject! { |each| index[each].is_a?(OwningRoot) }
        held.concat(setup.local_variables.select { |name| @builder.game_block_own_local?(name) }.map { |name| setup.local_variable_get(name) }) if setup
        # A Set keeps its members where no walk of fields finds them, so they are named here.
        held = held.flat_map { |each| each.is_a?(Set) ? [each, *each] : [each] }
        held.reject { |each| each.nil? || each.is_a?(Module) || roots.any? { |root| root.object.equal?(each) } }
      end

      # Every scene object and every local of the game block itself that holds an object or an Array, each once: the code
      # around the game block (a test's own locals) is not the game's.
      def owning_roots
        roots = @builder.scene_objects.each_key.map { |scene| OwningRoot.new(object: scene, scene: scene) }
        setup = @builder.setup_binding
        (setup ? setup.local_variables : []).each do |name|
          next unless @builder.game_block_own_local?(name)

          held = setup.local_variable_get(name)
          next unless held.is_a?(Array) || game_part?(held)
          next if unchanging?(held) || roots.any? { |root| root.object.equal?(held) }

          roots << OwningRoot.new(object: held, scene: nil, local: name)
        end
        roots.concat(@once_parts.each_value.map { |part| OwningRoot.new(object: part.object, once: part) })
      end
      private :owning_root, :owned_index, :index_owned_roots, :rival_reached, :reach_from_rivals, :index_owned_by, :owning_roots,
              :rival_locals, :class_state_objects, :objects_kept_by_scenes, :slot_keeping, :reached_from?, :made_by?, :struct_made?

      # The parts +root+ (an OwningRoot) belongs to: its scene's, or those of the line of the game block that makes it.
      def root_part_owners(root, place, array:)
        return @builder.scene_object_owners.fetch(root.scene) if root.scene

        array ? @builder.setup_part_owners(@builder.game_block_key(root.local), place) : @builder.setup_made_part_owners(root.local, place)
      end

      # Is the object the game block's local +name+ holds reached from another local of the game block that holds some other
      # object? Then the line that set +name+ did not make it: it existed before, and belongs to the part it was made in.
      public def older_object_in_game_block?(name) # asked by the builder, which holds the binding
        setup = @builder.setup_binding or return false
        object = setup.local_variable_get(name)
        return false if object.nil? || unchanging?(object)

        starts = setup.local_variables.reject { |each| each == name }.select { |each| @builder.game_block_own_local?(each) }
                      .map { |each| setup.local_variable_get(each) }.reject { |each| Places.same?(each, object) }
        reached = {}.compare_by_identity
        until starts.empty?
          each = starts.shift
          next if reached.key?(each) || unchanging?(each) || each.is_a?(Module)
          return true if Places.same?(each, object)

          reached[each] = true
          each_part(each, held_copy(each, copy: false)) { |_step, part| starts << part unless unchanging?(part) }
        end
        false
      end

      # The names of the game block's own locals that hold +object+: the one made on a line `name = Kind.new(...)`, and
      # any it is copied to.
      def game_block_locals_holding(object)
        setup = @builder.setup_binding or return []
        setup.local_variables.select { |name| Places.same?(setup.local_variable_get(name), object) }
      end

      # The parts the Array +array+ belongs to: those of the local of the game block that holds it, found by identity as
      # a part's fields are (#field_part_owners), the first where several hold it (it is made on the first's line), or of
      # the root that alone reaches it (#owning_root). Where none does, none, noted at +place+.
      def array_part_owners(array, place)
        return once_part_owners(array, place) { array_unplaced } if once_part_of(array)

        holder = game_block_locals_holding(array).first
        return @builder.setup_part_owners(@builder.game_block_key(holder), place) if holder

        root = owning_root(array)
        if root && !root.once
          return inner_part_owners(root, array, place) if root.local && !array.equal?(root.object)

          return root_part_owners(root, place, array: true)
        end

        @builder.note_unplaced_part(place, array_unplaced)
        []
      end

      # Why the part of an Array the game changes cannot be told (SetupParts::Unknown).
      def array_unplaced
        SetupParts::Unknown.new(words: "where an Array the game changes is not held by one local of the game block",
                                fix: "To fix this, keep the Array in one local of the game block.")
      end

      # The name on the console of the place +steps+ (a path, and a field's name) lead to.
      # The game block's own name is not part of it: the instance variable `@score` of the
      # game block is `score`.
      def place_label(steps)
        names = steps.flatten
        names = names.drop(1) if names.first == :self
        names.join("_").delete("@").to_sym
      end

      def field_key(object, name, place)
        path = path_of(object)
        raise Refused.not_built_yet(place, "A field of a part that no local of setup holds") unless path

        FieldKey.new(path: path, name: name)
      end

      # A field holding a `var` line's handle that no other place of setup holds is that variable: the game changes the
      # field and nothing else can tell. Where another place holds the handle too, Ruby's field is a place of its own,
      # which changes without changing the other, and starting it from that variable is not built yet.
      def field_variable(key, object, name, place)
        label = chosen_name(object, name) || chosen_entry_label(object, name) || place_label([*key.path, name])
        start = Places.field_start(object, name)
        return @variables[key] if @variables.key?(key)

        refuse_room_of_chosen_hash!(object, start, place)
        drawn = copied_number?(start)
        start = copy_of_shared_variable(start, object, name) if shared_variable?(start)

        owners = field_part_owners(key, object, name, place)
        join_drawn_number(start.name, owners, label) if drawn
        @played_field_names << name
        @variables[key] = @builder.with_part_owners(owners) do
          kept_start(@builder.noting_lasting_places { Kinds::Variable.started(@builder, label, start, place, site: [key].freeze) }, start, place, [key].freeze)
        end
        @variables[key].tap { |variable| note_field_marks(variable, object, name) }
      end

      # The drawn number in the item +handle+ of the Array +array+, which a line at +place+ writes,
      # put in the parts the Array is in.
      def join_drawn_item(array, handle, place)
        return unless copied_number?(handle)

        as = place_label([*path_of(array), array.index { |item| item.equal?(handle) }.to_s])
        join_drawn_number(handle.name, array_part_owners(array, place), as)
      end
      public :join_drawn_item

      private def join_drawn_number(name, owners, as)
        @builder.with_part_owners(owners) { @builder.add_drawn_number_to_parts(name, as: as) }
      end

      private def shared_variable?(value) = DSL::Value === value && value.handle? && held_twice?(value)

      # Does a second place depend on the variable of the handle +value+? For a draw that is also a
      # place holding a number worked out from it (`x * 2` in a Struct's field), which is worked out
      # where the game reads it.
      private def held_twice?(value, through_copies: false)
        places_holding(value.name, worked_out: SetupWrites.draw?(value), through_copies: through_copies).size > 1
      end

      # A variable of its own for a local that holds a draw another place holds too. In Ruby each
      # keeps the number it was given, so a place the game writes writes a copy and the draw's
      # variable is never written. A copy nothing writes is left out
      # (Builder#drop_unwritten_handed_copies).
      private def copy_of_draw(start)
        @builder.handed_copy_variable(like: start).tap { |copy| @builder.record_at_boot { copy.write_value(start) } }
      end

      # A variable of its own that starts holding the number of +start+, a `var` line's variable
      # that more than one place of setup holds. In Ruby the field holds the number, so a line
      # that gives it another leaves the other places as they were. Where no line gives it one,
      # the build leaves the copy out (Builder#drop_unwritten_handed_copies). The copy is noted
      # at the line of the class's `initialize` that handed the field the number, where the
      # report points the author.
      def copy_of_shared_variable(start, object, name)
        make = lambda do
          @builder.handed_copy_variable(like: start).tap { |copy| @builder.record_at_boot { copy.write_value(start) } }
        end
        handed_at = line_handing_field(object, name)
        handed_at ? @builder.at_source(handed_at, &make) : make.call
      end

      # "file.rb:12", the first line of +object+'s class's `initialize` that sets the field
      # +name+, or nil where the class has none of the game's own or sets no such field there.
      def line_handing_field(object, name)
        method = InitializeWatch.written_initialize(object.class)
        file, = method.source_location
        # A Hash's `initialize` is Ruby's own, in a file that is not on disk.
        return unless file && !file.start_with?(VBlank::LIBRARY_FOLDER, "<internal:") && Source.written_with_def?(method)

        found = Source.method_tree(method)
        write = first_field_write(found.node, name)
        "#{found.file}:#{write.location.start_line}" if write
      end

      def first_field_write(node, name)
        return node if node.is_a?(Prism::InstanceVariableWriteNode) && node.name == name

        node.compact_child_nodes.each do |child|
          found = first_field_write(child, name)
          return found if found
        end
        nil
      end

      # The variable name `game_variables` gives +object+'s field +name+, or nil. The game block's line names the
      # builder's own fields (PerFrameVerbs#game_variables).
      def chosen_name(object, name)
        return nil if object.is_a?(Module)
        return @builder.game_variable_marks.given_name(name) if object.is_a?(Builder)

        DSL::GameVariables.chosen_names_of(object.class)[mark_label(object, name)]
      end

      # The variable name of the entry +name+ of +hash+, a Hash that a part's field holds, or nil.
      # It is made where `game_variables` named that field: `game_variables ratios: :tally_ratios`
      # names the entry at `:kill` `tally_ratios_kill`.
      def chosen_entry_label(hash, name)
        field = hash_field_chosen(hash) or return nil

        place_label([field.name, name])
      end

      HashFieldName = Data.define(:owner, :field, :name)

      # Which part's field holds +hash+, and the name `game_variables` gave that field, or nil.
      def hash_field_chosen(hash)
        held = hash_field_holding(hash) or return nil

        chosen = chosen_name(held.owner, held.field) or return nil
        HashFieldName.new(owner: held.owner, field: held.field, name: chosen)
      end

      FieldHolding = Data.define(:owner, :field)

      # The part and the field that hold +hash+, or nil where no part's field does.
      def hash_field_holding(hash)
        return nil unless hash.instance_of?(Hash)

        path = path_of(hash) or return nil
        return nil if path.size < 2 || !path.last.is_a?(Symbol)

        owner = object_at(path[0...-1])
        return nil if owner.nil? || owner.is_a?(Module) || owner.is_a?(Hash)

        FieldHolding.new(owner: owner, field: path.last)
      end

      # The part and the field whose `game_variables` line is +array+'s: the one at +path+, or,
      # where the Array is held by more fields than one and that one has no name or mark, another
      # that has. Nil where no field holds it. The path is only the first way to the Array that was
      # found, so it must not decide which line counts.
      def array_field(array, path)
        by_path = field_at(path)
        return by_path if by_path && field_named?(by_path)

        fields_holding(array).find { |held| field_named?(held) } || by_path
      end

      def field_named?(held) = !chosen_name(held.owner, held.field).nil? || marked_unsaved?(held.owner, held.field)

      # Every field of a part, or of the game block, that holds +array+.
      def fields_holding(array)
        found = builder_fields_holding { |value| value.equal?(array) }.map { |name| FieldHolding.new(owner: @builder, field: name) }
        found.concat(holder_index.fields_holding(array))
      end

      # Gives the block each field of a part, and of each object a part holds, as the object, the
      # field's name and what it holds; the nearest object first. An Array's and a Hash's items are
      # no fields, and nor is what a Module or a Proc keeps.
      public def each_field_reached
        roots = [*root_objects, *builder_parts.map { |name, part| [part, [:self, name]] }, *@made]
        reach_uncached(roots, copy: false).each_key do |object|
          next if object.is_a?(Array) || object.is_a?(Hash) || object.is_a?(Module) || object.is_a?(Proc)

          each_part(object, held_copy(object, copy: false)) do |step, part|
            yield object, step, part if step.is_a?(Symbol)
          end
        end
      end

      # The part and the field at the end of +path+, or nil where it does not end at a part's field.
      def field_at(path)
        return nil if path.size < 2 || !path.last.is_a?(Symbol)

        owner = object_at(path[0...-1])
        return nil if owner.nil? || owner.is_a?(Module) || owner.is_a?(Hash) || owner.is_a?(Array)

        FieldHolding.new(owner: owner, field: path.last)
      end

      # The name `game_variables` gives the field that holds +array+, or nil.
      def array_field_chosen(array)
        held = @array_fields[array]
        held && chosen_name(held.owner, held.field)
      end

      # The lists of a class's room have the mark where every holder a slot of it was ever given to
      # has it (ObjectRoom#held_only_by?). Every room is taken to have it until one of its holders
      # does not, so a room whose objects hold each other can have it too.
      public def note_unsaved_object_rooms
        rooms = @builder.object_rooms.select(&:held?)
        loop do
          own = rooms.flat_map(&:list_names)
          left = rooms.select do |room|
            room.held_only_by? { |name| own.include?(name) || @builder.unsaved_variable?(name) || @builder.set_each_pass?(name) }
          end
          break if left.size == rooms.size

          rooms = left
        end
        rooms.flat_map(&:list_names).each { |name| @builder.note_unsaved_variable(name) }
      end

      # +name+, a list or pool made for +array+, takes the mark its field has.
      # The +main+ one, the items, is the one that has the field's chosen name,
      # and is refused where another variable of the game has that name.
      public def note_array_list(array, name, main:)
        held = @array_fields[array] or return
        @builder.note_unsaved_variable(name) if marked_unsaved?(held.owner, held.field)
        note_chosen_name(name, held.owner, held.field) if main
      end

      # The label a `game_variables` line files +object+'s field +name+ under: an instance variable's own, and for a
      # Struct's or Data's member (no `@` in its name) the instance variable label it would have.
      def mark_label(object, name)
        object.is_a?(Struct) || object.is_a?(Data) ? :"@#{name.to_s.delete_prefix('@')}" : name
      end

      # What a refusal calls the game block when it gave a field's name.
      GAME_BLOCK_WORDS = "the game block"

      # +variable+ is made for +object+'s field +name+: a save record passes over one that `game_variables` marks
      # `saved: false`, and one given a name that another place of the game has is refused, since a test reading that
      # name would read the other.
      def note_field_marks(variable, object, name)
        handle = variable.handle
        return if object.is_a?(Module)
        return (@fields_awaiting_marks ||= []) << [variable, object, name] if handle.nil?

        @builder.part_variables.note(handle.name, object, name)
        @builder.note_unsaved_variable(handle.name) if marked_unsaved?(object, name) || framework_object?(object)
        note_chosen_entry(handle, object, name)
        note_chosen_name(handle.name, object, name)
      end

      # +made+ is the name a variable, list or pool was given for +object+'s field +name+: refused where
      # `game_variables` chose another name for the field and another place of the game has it.
      def note_chosen_name(made, object, name)
        marks = DSL::GameVariables
        chosen = chosen_name(object, name) or return
        chooser = if object.is_a?(Builder)
                    GAME_BLOCK_WORDS
                  else
                    object.class.ancestors.find { |each| marks.chosen_names_of(each)[mark_label(object, name)] == chosen && each.const_defined?(marks::CHOSEN_NAMES_CONSTANT, false) }
                  end
        owner = (@chosen_owners[chosen] ||= chooser)
        marks.refuse_chosen_name_taken!(name, chosen) if owner != chooser || (made != chosen && @chosen_made.add?(chosen))
        @chosen_made << chosen
      end

      # The marks of the fields whose place held nothing but nil when it was made and has a
      # variable now, which is the one a save would keep.
      public def note_marks_of_fields_given_a_variable
        waiting, @fields_awaiting_marks = (@fields_awaiting_marks || []).partition { |variable, _, _| variable.handle.nil? }
        (@fields_awaiting_marks || []).each { |variable, object, name| note_field_marks(variable, object, name) }
        @fields_awaiting_marks = waiting
      end

      # Is +object+ made by VBlank's own code, such as the picture `redraw_on_change` gives? What
      # its fields hold is the framework's drawing work and never the game's state.
      def framework_object?(object) = !object.is_a?(Builder) && object.class.name.to_s.start_with?("VBlank::")

      # +handle+ is the variable of the entry +name+ of +object+, a Hash: one named after the field's chosen name is
      # refused where another variable of the game has that name, as a field's own chosen name is.
      def note_chosen_entry(handle, object, name)
        entry = chosen_entry_label(object, name) or return

        field = hash_field_chosen(object)
        chooser = "#{field.owner.class.name} #{field.field}"
        owner = (@chosen_owners[entry] ||= chooser)
        label = "#{field.field}[#{name.inspect}]"
        @chosen_entry_labels[entry] ||= label
        taken = owner != chooser || (handle.name != entry && @chosen_made.add?(entry))
        DSL::GameVariables.refuse_chosen_name_taken!(label, entry) if taken
        @chosen_made << entry
      end

      # Does a `game_variables` line mark +object+'s field +name+ `saved: false`?
      def marked_unsaved?(object, name)
        return @builder.game_variable_marks.unsaved?(name) if object.is_a?(Builder)
        held = hash_field_holding(object)
        return marked_unsaved?(held.owner, held.field) if held

        DSL::GameVariables.unsaved_names_of(object.class).include?(mark_label(object, name))
      end

      public

      # Refuses a name `game_variables` gives a field that a local of the game's has too: whichever the walk met first
      # would have it.
      def refuse_names_given_twice!
        locals = @variables.keys.grep(Key).to_set(&:name)
        taken = @chosen_owners.keys.find { |name| locals.include?(name) } or return
        label = @chosen_entry_labels.fetch(taken) { "a field of #{@chosen_owners.fetch(taken)}" }
        DSL::GameVariables.refuse_chosen_name_taken!(label, taken)
      end

      private

      # +variable+, the place setup left holding +start+, noted where it keeps +start+ by value
      # (Kinds::MadeVariable): the place holds a copy of +start+'s fields from power-on, so a change
      # to +start+'s own fields through another name, which Ruby would show through this place
      # too, is refused, whichever the walk meets first. So is one to an object +start+ holds that
      # the place keeps by value inside it.
      def kept_start(variable, start, place, site)
        return variable unless variable.is_a?(Kinds::MadeVariable)

        variable.fields.each { |name, field| kept_start(field, Places.field_start(start, name), place, [*site, name].freeze) }

        path = path_of(start)
        written = path && [*@known, *@variables.keys].grep(FieldKey).any? { |key| key.path == path }
        needs_no_copy!(start, place, site) if written
        @value_starts[start] = site
        variable
      end

      # A change to the fields of +object+, an object setup made, where the place at +site+, which the game changes,
      # keeps a copy of it, which Ruby would show through the place too: the object's class needs a
      # room of many slots (ObjectRoom), where the place holds the object itself. Where the place is found to be one
      # that holds one of several (Choices), it holds the part itself already, so that is decided when the build ends.
      def needs_no_copy!(object, place, site)
        return @builder.choices.note_room_wanted(site, object.class) if object.class.name && !@builder.room_class?(object.class)

        raise Refused.not_built_yet(place, "A change to the fields of #{Kinds::Variable.kind_words(object.class)} that setup made, " \
                                           "where a place the game changes keeps a copy of it,")
      end

      # The game's own parts the builder holds in instance variables the game block set (`@ball`),
      # each as [name, part]: where a path starts too. The builder's own instance variables hold
      # nothing of the game's (VBlank's own objects, and collections the walk never follows here).
      def builder_parts
        @builder.instance_variables.filter_map do |name|
          # The compiler reading the parts the game block set on its builder.
          part = @builder.instance_variable_get(name) # rubocop:disable VBlank/ReachAround -- the compiler reading what setup made
          [name, part] if game_part?(part) || game_array?(name, part)
        end
      end

      # Is +value+, held by the builder's instance variable +name+, an Array of the game's own?
      def game_array?(name, value) = value.is_a?(Array) && !@builders_own.include?(name) && !name.start_with?("@ruby_compiler_")

      # Is +value+ an object of the game's own: none of Ruby's core values or collections, and none
      # of VBlank's?
      def game_part?(value)
        # Asked of every name the builder holds, on each look through what setup holds, so it
        # makes no object. The kinds the builder holds most of are asked first.
        case value
        when Hash, Array, NilClass, Numeric, Set, TrueClass, FalseClass, String, Symbol, Proc, Module, Method, Range
          false
        else !value.class.name.to_s.start_with?("VBlank::")
        end
      end

      # The steps from a local of a game block to +target+, nearest first, or nil.
      def path_to(target)
        return [:self] if Places.same?(target, @builder)

        queue = root_objects
        queue.concat(builder_parts.map { |name, part| [part, [:self, name]] })
        queue.concat(@made.map { |object, path| [object, path] })
        search_path(target, queue) || search_path(target, block_self_objects.dup)
      end

      # Each part that is the `self` of a game block, as [part, path]: its class's name, which no local has, and
      # which one of them it is, in the order of their first blocks.
      def block_self_objects
        @block_self_objects_cache ||= begin
          counts = Hash.new(0)
          @block_selves.map do |part|
            name = (part.class.name || "Part").tr(":", "_").to_sym
            [part, [[name, counts[name] += 1]]]
          end
        end
      end

      # The steps from a local of a game block to +target+, as #path_to has it, by which setup reaches it: through no
      # field that a make-once set while building, which holds what setup left in it until the line runs.
      def setup_path(target)
        return @setup_paths[target] if @setup_paths.key?(target)

        set_here = @setup_make_onces.to_h { |(_, name), record| [[record.object.__id__, name], true] }
        queue = root_objects
        queue.concat(builder_parts.reject { |name, _| set_here.key?([@builder.__id__, name]) }.map { |name, part| [part, [:self, name]] })
        passed_by = ->(object, step) { set_here.key?([object.__id__, step]) }
        @setup_paths[target] = search_path(target, queue, &passed_by) || search_path(target, block_self_objects.dup, &passed_by)
      end

      # The steps to +target+ through the objects of +queue+, each [object, path], nearest first, or nil. The block answers
      # which steps of an object are passed by.
      def search_path(target, queue)
        seen = {}.compare_by_identity
        until queue.empty?
          object, path = queue.shift
          next if seen.key?(object)

          seen[object] = true
          return path if Places.same?(target, object)

          parts(object).each do |step, part|
            next if block_given? && yield(object, step)

            # A number, symbol, string or nil has no parts of its own: the match is looked for here, and no path is made for
            # one that is not it. Arrays of room tiles hold thousands of them. The target is never one of these: a path
            # is asked for a part or an Array, and a match here would answer a longer path than the queue's order would.
            case part
            when Numeric, Symbol, String, NilClass, TrueClass, FalseClass
              return [*path, step] if Places.same?(target, part)
            else
              queue << [part, [*path, step]]
            end
          end
        end
        nil
      end

      # What each local of a game block holds, as [object, path]. A scope run more than once in setup
      # (a loop's block holding two `func`s) makes a local for each run, and where each holds an object
      # of its own, those after the first are reached by the local's name and which one they are.
      def root_objects
        objects_by_local_name.flat_map do |name, held|
          held.each_with_index.map { |object, at| [object, [at.zero? ? name : [name, at + 1]]] }
        end
      end

      # Each object a local named +name+ of a game block holds, once.
      def objects_held_by(name)
        return objects_by_local_name.fetch(name, []) if walking?

        @roots.each_with_object([]) do |root, held|
          next unless @root_names.fetch(root).include?(name)

          object = root.local_variable_get(name)
          held << object unless held.any? { |each_object| Places.same?(each_object, object) }
        end
      end

      # Every local name of the game blocks, in the order the blocks first show it, with each object a local of that name
      # holds, once. One pass over each block's locals: asking each name of every block in turn is a pass per name.
      #
      # Kept from one question to the next while a walk runs (#while_walking): the game's code is walked
      # from there, not run, so its locals hold what they held. A block met later adds its own (#note_root_names), and a
      # once that runs as setup code drops what was kept (#locals_changed!).
      def objects_by_local_name
        return list_objects_by_local_name unless walking?

        @objects_by_local_name ||= list_objects_by_local_name
      end

      def list_objects_by_local_name
        held_by = {}
        @roots.each { |root| add_objects_by_local_name(held_by, root) }
        held_by
      end

      # +binding+'s locals added to +held_by+, each object once under its local's name.
      def add_objects_by_local_name(held_by, binding)
        @root_names.fetch(binding).each do |name|
          object = binding.local_variable_get(name)
          held = (held_by[name] ||= [])
          held << object unless held.any? { |each_object| Places.same?(each_object, object) }
        end
      end

      # The first root with a local named +name+: the roots are many and each is asked for every path followed.
      def root_with_local(name)
        # Roots are only added, so an index made for fewer of them is made again.
        if @root_by_local_size != @roots.size
          @root_by_local = @roots.each_with_object({}) do |root, index|
            @root_names.fetch(root).each { |each_name| index[each_name] ||= root }
          end
          @root_by_local_size = @roots.size
        end
        @root_by_local[name]
      end

      # The object the first step of a path (#root_objects) names, or nil.
      def root_object(step)
        self_held = block_selves_by_step[step]
        return self_held if self_held
        # A game block's self is named by its class (#block_self_objects), which no local can be: one this build has
        # not met yet reaches nothing so far.
        return nil if step.is_a?(Array) && step.first.match?(/\A[A-Z]/)
        return objects_held_by(step.first)[step.last - 1] if step.is_a?(Array)

        root = root_with_local(step)
        root&.local_variable_get(step)
      end

      # [step, part] for the part of +held+ that +step+ names, as #parts lists it, or nil. An Array's item and an object's
      # field are looked at alone: listing every part of one to find a single part is the cost of walking a long path.
      def part_at_step(held, step)
        return array_item(held, step) if held.is_a?(Array) && step.is_a?(Integer)
        return parts(held).find { |each_step, _part| each_step == step } if KINDS_WITH_LISTED_PARTS.any? { |kind| kind === held } # rubocop:disable Style/CaseEquality -- any value
        return nil if held.class.name.to_s.start_with?("VBlank::") || !step.is_a?(Symbol)

        held.instance_variables.include?(step) ? [step, Places.field_start(held, step)] : nil
      end

      # [step, item] for the item of +array+ at +step+, as #parts lists it, or nil where there is none (a negative step is none).
      def array_item(array, step) = step >= 0 && step < array.size ? [step, array[step]] : nil

      # The game blocks' selves by the step their path starts with (#block_self_objects).
      def block_selves_by_step
        @block_selves_by_step ||= block_self_objects.to_h { |part, path| [path.first, part] }
      end

      # The object +path+ (#path_to) reaches in this build, or nil.
      def object_at(path)
        return @builder if path == [:self]

        made = @made.find { |_object, made_path| path[0, made_path.size] == made_path }
        object, steps =
          if made then [made.first, path.drop(made.last.size)]
          elsif path.first == :self
            found = builder_parts.find { |name, _part| name == path[1] } or return nil
            [found.last, path.drop(2)]
          else
            [root_object(path.first), path.drop(1)]
          end
        steps.reduce(object) do |held, step|
          found = part_at_step(held, step)
          return nil unless found

          found.last
        end
      end

      public

      # An object #reach came to: the object it was reached from (nil for a root), the step from it
      # (a root's whole path), and a copy of what it held (#held_copy).
      Reached = Data.define(:parent, :step, :held)

      # Every object +roots+ reach (each [object, path]), with a copy of what each holds, for
      # #changed_part, #put_back and #played_in: what a once that runs while building is held to.
      # A String holds its text, a Module its own instance variables (class-level parts), and a
      # Proc the locals of where it was made. A number, a Symbol, nil, true and false hold nothing
      # and never change, so they are never kept or followed.
      #
      # There is no limit: the roots are what the once's own code names, so what is kept is what the
      # once can reach, and a once that can reach much keeps much, once, while building. A part is
      # kept as one plain copy (an Array's `dup`, a Struct's values), with no path made for it until
      # one is asked for.
      #
      # ### Kept for the next once
      #
      # Onces that name the same roots (a scene's onces all naming its art) are given the same
      # snapshot again where every object in it still holds what it held, which is the same graph:
      # an object given another part fails #holds?. Checking is one pass over the copies, where
      # making them again is several. Kept for the length of this build, whose Places these are.
      def reach(roots)
        key = roots.map { |object, path| [object.__id__, path] }
        kept = @reached[key]
        return kept if kept && changed_part(kept).nil?

        @reached[key] = reach_uncached(roots)
      end

      # #reach made again, kept for none: every object +roots+ reach walked and copied now. Where only which objects are
      # reached matters, +copy+ is false: each object's parts are read from the object itself and nothing is copied.
      def reach_uncached(roots, copy: true, &stop)
        objects = {}.compare_by_identity
        queue = roots.map { |object, path| [object, nil, path] }
        until queue.empty?
          object, parent, step = queue.shift
          # The builder holds every field of the game block, and only code whose `self` it is names
          # them; those fields are roots of their own where a tree names them (Once#played_reach).
          next if objects.key?(object) || unchanging?(object) || object.equal?(@builder) || stop&.call(object)
          # The compiler asks every object it reaches what it is and holds, by Kernel's methods.
          raise Refused.not_built_yet("setup", "An object of a class with no Kernel (a BasicObject)") unless Kernel === object # rubocop:disable Style/CaseEquality -- any object, a BasicObject too

          held = held_copy(object, copy: copy)
          objects[object] = Reached.new(parent, step, copy ? held : nil)
          each_part(object, held) { |part_step, part| queue << [part, object, part_step] unless unchanging?(part) }
        end
        objects
      end
      private :reach_uncached

      # The first played place an object in +snapshot+ (#reach) holds, as words naming it
      # ("`lamp.@lit`"), or nil: a played field of one of them, or a played local of setup that a
      # Proc among them holds.
      def played_in(snapshot, fresh: nil) = first_played(snapshot, fresh: fresh)&.words

      # The first played place in a snapshot: the +words+ that name it, and where it is a field,
      # the +object+ and the field's +name+.
      Played = Data.define(:words, :object, :name)

      def first_played(snapshot, fresh: nil)
        owners = played_fields.to_h { |object, name| [object.__id__, name] }
        local_names = [*@known, *@variables.keys].grep(Key).to_set(&:name)
        arrays = played_arrays
        snapshot.each do |object, reached|
          name = owners[object.__id__]
          return Played.new("`#{[*reached_path(snapshot, object), name].join('.')}`", object, name) if name
          if object.is_a?(Array) && arrays.any? { |array| array.equal?(object) }
            return Played.new("`#{reached_path(snapshot, object).join('.')}`", nil, nil)
          end
          # An object setup made whose class lives in a room: the game keeps its fields in a slot.
          if @builder.room_class?(object.class) && Kinds::MadeVariable.keepable?(object) && !fresh&.key?(object)
            return Played.new("`#{reached_path(snapshot, object).join('.')}`", nil, nil)
          end
          next unless object.is_a?(Proc)

          captured = reached.held.find { |each_name, _value| local_names.include?(each_name) }
          return Played.new("`#{captured.first}`", nil, nil) if captured
        end
        nil
      end

      # Every place setup's locals reach that holds the `var` line's number +variable+, as a message names it: a local
      # of the game block, or a part's field or an item. With +worked_out+, also each place that
      # holds a number worked out from +variable+, and with +through_copies+ one that reads the copy
      # made for it of such a number (#copy_worked_numbers_held).
      def places_holding(variable, worked_out: false, through_copies: false)
        holds = lambda do |value|
          next false unless value.is_a?(DSL::Value)
          next value.name == variable if value.handle?

          worked_out && value.node.walk.any? do |node|
            next false unless node.kind == :var_ref

            node.name == variable || (through_copies && @builder.held_copy_sources(node.name).include?(variable))
          end
        end
        places = objects_by_local_name.select { |_name, held| held.any?(&holds) }.keys.map(&:to_s)
        places.concat(builder_fields_holding(&holds).map(&:to_s))
        reached = reach_everything
        reached.each do |object, found|
          each_part(object, found.held) { |step, part| places << written_place([*reached_path(reached, object), step]) if holds.call(part) }
        end
        places
      end

      # Gives each field, item and value that holds the number of the variable +held+, or one
      # worked out from it, what the block makes of it: a line is about to give the variable a new
      # number, and in Ruby those places keep the one they have. +roots+ are what the locals of the
      # setting up hold. +place+ is that line. +skip+ is the Hash and key it writes, left as it is.
      def replace_held_number(held, roots, place, skip: nil, &)
        replace_held(roots, ->(part) { reads_variable?(part, held.name) }, skip: skip) do |object, step, part|
          replace_part(object, step, place) { yield part }
        end
      end

      # Gives the block each field, item and value of what +roots+ and the parts hold that
      # +matching+ answers true of, with the object and step that reach it. +skip+ is the Hash and
      # key to leave out.
      def replace_held(roots, matching, skip: nil)
        seen = {}.compare_by_identity
        queue = [*roots, *builder_parts.map(&:last)]
        until queue.empty?
          object = queue.shift
          next if seen[object] || unchanging?(object) || DSL::Value === object || object.equal?(@builder) || Module === object
          next unless ::Kernel === object # an object with no Kernel holds nothing that can be read

          seen[object] = true
          each_changing_part(object) do |step, part|
            next if skip && skip.first.equal?(object) && skip.last == step
            next queue << part unless matching.call(part)

            yield object, step, part
          end
        end
      end

      private def reads_variable?(value, name)
        return false unless value.is_a?(DSL::Value)
        return value.name == name if value.handle?

        value.node.walk.any? { |node| node.kind == :var_ref && node.name == name }
      end

      def cannot_replace_part?(object) = object.is_a?(Data) || object.frozen?

      private def replace_part(object, step, place)
        if cannot_replace_part?(object)
          raise Refused.at(place, "A new number for a variable whose number an object that cannot change holds,",
                           why: "A Data and a frozen object keep the number they were made with, and the console cannot give them a copy of it.",
                           fix: "To fix this, keep the new number in a variable of another name: `total = r + 3`.")
        end

        set_part(object, step, yield)
      end

      # Puts +value+ in the field, item or Hash value of +object+ that +step+ reaches.
      def set_part(object, step, value)
        case object
        when Array, Hash, Struct then object[step] = value
        else Places.set_field(object, step, value)
        end
      end

      # Does an item of +array+ hold a number another place holds too, one that `rand` drew or
      # that the console writes, or a number worked out from variables? In Ruby each place keeps
      # its own, so such an Array the game changes keeps its numbers in a list (ArrayRoom). One
      # whose numbers are all its own writes each item's variable.
      def list_of_own_numbers?(array)
        array.any? { |item| (copied_number?(item) && held_twice?(item, through_copies: true)) || @builder.held_copy_number?(item) }
      end

      # Is +item+ a variable's handle that stands for a number Ruby copies: one `rand` drew, or one
      # setup writes? A `var` line's handle stands for its variable.
      def copied_number?(item) = DSL::Value === item && item.handle? && @builder.handed_on_number?(item.name)

      # The builder's own instance variables (`@held`) that hold what +holds+ is true of: a field of
      # the game block is a place of its own to Ruby, though no part of the game is behind it.
      def builder_fields_holding(&holds)
        @builder.instance_variables.select do |name|
          holds.call(@builder.instance_variable_get(name)) # rubocop:disable VBlank/ReachAround -- the compiler reading what setup made
        end
      end

      # A place setup's locals reach, other than the local +key+, that holds the `var` line's number +variable+, as a
      # message names it, or nil.
      #
      # Where a block is given, it gives the objects setup reaches, so a caller asking for many
      # variables makes the walk once (#other_place_finder).
      def other_place_holding(variable, key)
        holds = ->(value) { value.is_a?(DSL::Value) && value.handle? && value.name == variable }
        local = objects_by_local_name.find { |name, held| name != key.name && held.any?(&holds) }&.first
        return local.to_s if local

        field = builder_fields_holding(&holds).first
        return field.to_s if field

        reached = block_given? ? yield : reach_everything
        reached.each do |object, found|
          each_part(object, found.held) do |step, part|
            return written_place([*reached_path(reached, object), step]) if holds.call(part) && !(object.is_a?(Proc) && step == key.name)
          end
        end
        nil
      end

      # Every object setup's locals reach, found afresh.
      def reach_everything
        reach_uncached([*root_objects, *builder_parts.map { |name, part| [part, [:self, name]] }, *@made.map { |object, path| [object, path] }])
      end

      # What #other_place_holding is for many variables in a row: one search of what setup reaches,
      # made when the first needs it and read by the rest. Valid while setup makes nothing more.
      def other_place_finder
        reached = nil
        ->(variable, key) { other_place_holding(variable, key) { reached ||= reach_everything } }
      end

      # The game read +array+ by the name of a constant, which holds it for as long as the game runs.
      def note_constant_array(array, name, line) = @constant_arrays[array] ||= [name.to_s, line]

      # How many places setup's locals reach hold the Array at +path+: a local of the game block, a part's field, an item of
      # another Array, a Struct's member, a constant the game reads. An Array held in one place only has no other name by which anything can keep it.
      # Asked by ArrayPools, which decides where an Array's row is.
      public def times_held_by_setup(path)
        array = object_at(path)
        names = objects_by_local_name.select { |_name, held| held.any? { |object| Places.same?(object, array) } }.keys
        roots = [*root_objects, *builder_parts.map { |name, part| [part, [:self, name]] }, *@made.map { |object, path_made| [object, path_made] }]
        in_parts = 0
        reach_uncached(roots, copy: false).each_key do |object|
          each_part(object, held_copy(object, copy: false)) do |step, part|
            # A closure holds the variable itself, which is counted as the local it is, not a second place.
            in_parts += 1 if Places.same?(part, array) && !(object.is_a?(Proc) && names.include?(step))
          end
        end
        names.size + in_parts + (@constant_arrays.key?(array) ? 1 : 0)
      end

      # Does per-frame code change any Array, as far as this build has seen?
      def arrays_change? = @array_rooms.any? || @array_keys.any?

      # Does per-frame code change +array+, an Array setup made, as far as this build has seen?
      def changed_array?(array) = @array_rooms.key?(array) || !array_key_of(array).nil?

      # Does per-frame code change how many items +array+ has, as the builds before have seen?
      def resized_array?(array)
        path = path_of(array)
        !path.nil? && @known.include?(ArraySizeKey.new(path: path))
      end

      # The Arrays setup made that per-frame code changes, as far as this build has seen.
      def played_arrays = [*@array_rooms.keys, *@array_keys.filter_map { |key| object_at(key.path) }]

      # Is +object+'s field +name+ played, as far as this build has seen? Asked without making its
      # variable.
      def played_field?(object, name)
        path = path_of(object) or return false
        key = FieldKey.new(path: path, name: name)
        @known.include?(key) || @variables.key?(key)
      end

      # A key setup wrote that the game deletes and gives again: Ruby moves it to the end of the
      # Hash, which a walk of the Hash does not know.
      HashReadded = Data.define(:path, :key)

      # A key of a Hash that the game deletes (KnownHashes#hash_delete).
      HashDeleted = Data.define(:path, :key)

      # Does the game delete +key+ of +hash+, as far as this build has seen?
      def deleted?(hash, key)
        path = path_of(hash) or return false
        @known.include?(HashDeleted.new(path: path, key: key))
      end

      # Does the game give +key+ of +hash+ again after deleting it, as far as this build has seen?
      def readded?(hash, key)
        path = path_of(hash) or return false
        @known.include?(HashReadded.new(path: path, key: key))
      end

      # The keys of +hash+ that the game adds or deletes as it plays, as far as this build has seen:
      # each has a HashPresent field.
      def present_keys(hash)
        path = path_of(hash) or return []
        [*@known, *@variables.keys].filter_map do |key|
          key.name.key if key.is_a?(FieldKey) && key.path == path && key.name.is_a?(HashPresent)
        end.uniq
      end

      # The path of an object in +snapshot+ (#reach) that holds something else now, or nil where
      # each holds what it held: one item more, one field given another object.
      def changed_part(snapshot)
        snapshot.each do |object, reached|
          return reached_path(snapshot, object) unless holds?(object, reached.held)
        end
        nil
      end

      # Every object in +snapshot+ (#reach) given back what it held then: a once that ran
      # as setup and turned out to be made as the game plays changed them, and the build that
      # starts again starts from setup's parts as setup left them. A part made outside the game
      # block is the same object in every build.
      def put_back(snapshot)
        snapshot.each do |object, reached|
          next if object.frozen? || holds?(object, reached.held)

          put_parts_back(object, reached.held)
        end
        forget_holders
      end

      # The path setup's locals reach +object+ by (#path_to), or nil where none reaches it.
      def path_of(object)
        return @paths[object] if @paths.key?(object)
        return nil if walking? && @unreached.key?(object)

        found = walking? && !Places.same?(object, @builder) ? path_search.path_to(object) : path_to(object)
        found ? @paths[object] = found : @unreached[object] = true
        found
      end

      # Finds now the path to each object +roots+ reach, so every later walk keys what the game
      # changes there by it. A scene's `initialize` asks, since it reads them before a local of the
      # game block holds the scene: a path through that local would reach nothing from inside it.
      def fix_paths(roots)
        @path_search = nil
        queue = roots.dup
        seen = {}.compare_by_identity
        until queue.empty?
          object = queue.shift
          # A scene holds the builder, no part of the game. A BasicObject answers nothing.
          next if holds_nothing?(object) || !(Object === object) || Places.same?(object, @builder) || seen.key?(object)

          seen[object] = true
          found = path_of(object) || path_search.path_to(object)
          @paths[object] = found if found
          parts(object).each { |_step, part| queue << part }
        end
        @path_search = nil
      end

      # Gives the block what setup's locals, its parts and the objects made since hold, once for
      # each place that holds it: each Array slot, field or local, however many paths lead to it.
      def each_object_held_by_setup(&)
        roots = [*root_objects, *builder_parts.map { |name, part| [part, [:self, name]] }, *@made,
                 *block_self_objects].map(&:first)
        each_object_reached(roots, &)
      end

      # Each object +roots+ hold, once for each place that holds it: the roots, then what every
      # object found holds, each object's own places read once. The numbers, Symbols, nil, true
      # and false an object holds are passed over (#each_changing_part). No caller asks how often
      # one of those is held: #setup_arrays keeps only Arrays, and DrawnArray.refuse_other_things!
      # refuses anything but the things of a drawn Array before they are counted.
      def each_object_reached(roots)
        seen = {}.compare_by_identity
        queue = []
        roots.each do |start|
          yield start
          queue << start unless holds_nothing?(start)
        end
        until queue.empty?
          object = queue.shift
          # A BasicObject answers no question about what it holds.
          next if seen.key?(object) || !(Object === object)

          seen[object] = true
          each_changing_part(object) do |_step, part|
            yield part
            queue << part unless holds_nothing?(part)
          end
        end
      end
      private :each_object_reached

      # Does +object+ hold no other value, or answer no question about what it holds?
      def holds_nothing?(object) = Numeric === object || nil.equal?(object) || Symbol === object || String === object
      private :holds_nothing?

      # Does a place of setup hold +number+: a field of the game block or of a part, an item of an
      # Array, or a local of the game's? Asked of a number a line of setup used as a variable
      # handle, to tell a game's number from any other. Setup has not ended, so the places are
      # those the game block set so far, not the paths found for a walk.
      def setup_holds_number?(number)
        seen = {}.compare_by_identity
        queue = own_game_values
        until queue.empty?
          object = queue.shift
          return true if object.instance_of?(number.class) && object == number
          next if seen.key?(object) || object.is_a?(Numeric) || object.nil? || object.is_a?(Symbol) || object.is_a?(String)

          seen[object] = true
          parts(object).each { |_step, part| queue << part }
        end
        false
      end

      # What the game block holds: its fields (not the builder's own) and the locals of its setup.
      def own_game_values
        fields = @builder.instance_variables.reject { |name| @builders_own.include?(name) || name.start_with?("@ruby_compiler_") }
        # The compiler reading what the game block set on its builder.
        held = fields.map { |name| @builder.instance_variable_get(name) } # rubocop:disable VBlank/ReachAround -- reading what setup made
        binding = @builder.setup_binding
        locals = binding ? binding.local_variables.map { |name| binding.local_variable_get(name) } : []
        [*held, *locals]
      end

      # Gives the block each part that setup's locals and fields lead to, as [object, step, part]:
      # the object is nil for a local, and the step its name.
      def each_part_setup_holds
        binding = @builder.setup_binding
        locals = binding ? binding.local_variables.map { |name| [name, binding.local_variable_get(name)] } : []
        locals.each { |name, part| yield nil, name, part }
        seen = {}.compare_by_identity
        queue = [*own_game_values, *@made.map(&:first)]
        until queue.empty?
          object = queue.shift
          next if holds_nothing?(object) || !(Object === object) || seen.key?(object) || Places.same?(object, @builder)

          seen[object] = true
          each_part(object, held_copy(object, copy: false)) do |step, part|
            yield object, step, part
            queue << part
          end
        end
      end

      # The one search for paths that serves every target asked while a walk runs, where setup does not run and the graph
      # stays as it is (#forget_unreached starts another once it changes). It makes the same answers as #path_to.
      def path_search
        @path_search ||= PathSearch.new(self, [*root_objects, *builder_parts.map { |name, part| [part, [:self, name]] }, *@made],
                                        block_self_objects)
      end

      private

      # Is a make-once of the field +key+ on the path of every one of +calls+ that calls +routine+, or of every
      # call of the `func` one is in? Those +seen+ are being asked already. A scene is called by no name a
      # `func` has, and runs from a dispatch.
      def made_at_calls?(routine, key, calls, functions, seen = [])
        return true if seen.include?(routine)
        return false unless functions.include?(routine) && !functions.include?(:"_scene_#{routine}")

        calls.select { |call| IR::Reach.routines_named([call]).include?(routine) }.all? do |call|
          noted = @routine_calls[call]
          noted && (noted.made.include?(key) || (noted.routine && made_at_calls?(noted.routine, key, calls, functions, [*seen, routine])))
        end
      end

      def made_on_path?(made) = made.marks.any? { |mark| @builder.recorded_after(mark) }

      # Code Ruby runs on some passes, recorded where every pass runs it, has the field set on none of the
      # paths after it.
      def note_made_here(object, name, mark)
        @setup_make_onces.fetch([object.__id__, name]).marks << mark unless @builder.asking_open?
      end

      def watch_field(object, name, place)
        return if name.is_a?(ItemName) && !path_of(object)

        key = field_key(object, name, place)
        @written << WatchedFieldKey.new(path: key.path, name: key.name)
      end

      # Can a place of the game's that may hold nil hold what the make-once of +object+'s field +name+ made?
      # One with a nil in a field is not, unless +with_nil+.
      def placeable?(object, name, with_nil: true)
        made = @setup_make_onces.fetch([object.__id__, name])
        !path_of(object).nil? && ((with_nil && !setup_path(made.made).nil?) || unplaceable_words(made.made, with_nil: with_nil).nil?)
      end

      # Why no room can hold +value+, in words that follow "because", or nil where one can. No room holds an
      # object with a field that a collection or one of VBlank's own is in. Those in +within+ are
      # being asked already. A field that holds nil is one a room has, where +with_nil+.
      def unplaceable_words(value, within = [], with_nil: true)
        return nil if Kinds.of(value) || within.any? { |each| Places.same?(each, value) }
        return nil if within.empty? && value.instance_of?(Array) && value.all? { |item| item.nil? || ArrayRoom.kind_of_item(item) }
        return "it is not a number, a name or a part" unless Kinds::MadeVariable.keepable?(value)
        return "its class has no name" if value.class.name.nil?

        Kinds::MadeVariable.fields_of(value).each do |field, held|
          next if held.nil? && with_nil

          return "its `#{field}` holds #{Kinds::Variable.class_words(held)}" if unplaceable_words(held, [*within, value], with_nil: with_nil)
        end
        nil
      end

      def unplaceable_message(object, name, place, reason)
        made = @setup_make_onces.fetch([object.__id__, name])
        kind = Kinds::Variable.class_words(made.made)
        because = Kinds::MadeVariable.keepable?(made.made) ? unplaceable_words(made.made) : nil
        because = "no local of setup holds its part" if because.nil? && path_of(object).nil?
        cannot = "cannot hold #{kind}#{", because #{because}" if because}."
        return two_makers_message(name, place, made, cannot) if reason == TWO_MAKERS

        "#{place}: `#{name}` is read here, and the line `#{made.source}` at #{made.place} may not have run yet, so `#{name}` can be nil. " \
          "A place that can be nil #{cannot} To fix this, make the #{part_word(made.made)} above the game loop, or write the same " \
          "`#{name} ||= ...` here too."
      end

      def two_makers_message(name, place, made, cannot)
        "#{place}: This line sets `#{name}`, and so does the line `#{made.source}` at #{made.place}. Ruby keeps the one that runs first, so " \
          "`#{name}` can be either. A place that can be either #{cannot} To fix this, make the #{part_word(made.made)} above the game loop, or " \
          "write the same right side in both lines."
      end

      def part_word(value) = value.is_a?(Array) ? "Array" : "part"

      # Can +value+ never change and hold nothing: a number, a Symbol, nil, true or false?
      def unchanging?(value)
        case value
        when Integer, Float, Symbol, nil, true, false then true
        else Numeric === value # rubocop:disable Style/CaseEquality -- any value
        end
      end

      # The steps from a root of +snapshot+ (#reach) to +object+.
      def reached_path(snapshot, object)
        steps = []
        while (reached = snapshot[object])
          break steps.unshift(*reached.step) if reached.parent.nil?

          steps.unshift(reached.step)
          object = reached.parent
        end
        steps
      end

      # A copy of what +object+ holds, to compare with and put back: a String's text, an Array's and
      # a Hash's own copy, a Struct's values, and for anything else its parts as [step, part].
      def held_copy(object, copy: true)
        case object
        when String, Array, Hash then copy ? object.dup : object
        when Struct then object.to_a
        when Module
          # The compiler reading the class-level parts setup made.
          object.instance_variables.filter_map { |name| module_part(object, name) }
        when Proc
          captured = Procs.binding_of(object) or return []
          captured.local_variables.map { |name| [name, captured.local_variable_get(name)] }
        else parts(object)
        end
      end

      # +name+ and its value in the Module +object+, or nil where Ruby will not hand the value to this
      # Ractor: an unshareable instance variable of a class another Ractor made (a test class's own
      # bookkeeping), which a game run here cannot read either.
      def module_part(object, name)
        # rubocop:disable VBlank/ReachAround -- the compiler reading what setup made
        [name, object.instance_variable_get(name)]
        # rubocop:enable VBlank/ReachAround
      rescue Ractor::IsolationError
        nil
      end

      # Each part in +held+ (#held_copy of +object+), with the step that reaches it.
      def each_part(object, held, &)
        case object
        when String then nil
        when Array
          # A table of whole numbers holds nothing to follow, asked in one pass of Ruby's own.
          held.each_with_index { |part, at| yield at, part } unless held.all?(Integer)
        when Hash
          held.each do |key, part|
            yield [:key, key], key
            yield key, part
          end
        when Struct then held.each_with_index { |part, at| yield object.class.members[at], part }
        else held.each(&)
        end
      end

      # Does +object+ hold +held+ (#held_copy), each part the same object?
      def holds?(object, held)
        case object
        when String then object == held
        when Array, Struct then same_items?(object.to_a, held)
        when Hash then object.size == held.size && object.all? { |key, part| held.key?(key) && Places.same?(held[key], part) }
        else
          now = held_copy(object)
          now.size == held.size && now.zip(held).all? { |(step, part), (was_step, was)| step == was_step && Places.same?(part, was) }
        end
      end

      # Are +now+ and +held+ the same objects, item for item? A whole number is the same object as
      # any equal one, so a table of them is compared in one pass of Ruby's own.
      def same_items?(now, held)
        return false unless now.size == held.size
        return now == held if held.all?(Integer)

        now.each_index.all? { |at| Places.same?(now[at], held[at]) }
      end

      # +object+ given its parts +held+ (#held_copy) again, as Ruby would set each.
      def put_parts_back(object, held)
        case object
        when String, Array, Hash then object.replace(held)
        when Struct then object.members.each_with_index { |member, at| object[member] = held[at] }
        when Proc then held.each { |name, part| object.binding.local_variable_set(name, part) }
        when Data then nil
        else
          names = held.map(&:first)
          # The compiler putting back what a once it ran changed, as it found it.
          (object.instance_variables - names).each { |name| Places.remove_field(object, name) }
          held.each { |name, part| Places.set_field(object, name, part) }
        end
      end

      def parts(object)
        case object
        when Numeric, Symbol, String, NilClass, TrueClass, FalseClass, Module, Proc, Method then []
        when Struct then object.each_pair.to_a
        when Data then Places.members_of(object).to_a
        when Array then object.each_with_index.map { |item, at| [at, item] }
        when Hash then object.to_a
        else
          return [] if object.class.name.to_s.start_with?("VBlank::")

          object.instance_variables.map { |name| [name, Places.field_start(object, name)] }
        end
      end

      # Gives the block what #parts lists, less the numbers, Symbols, nil, true and false, which
      # hold nothing and are no number a game works out. An Array is gone through in place, so a
      # long one of plain numbers costs no object. It can be a recording of many thousands, gone
      # through on every look, so the loop is a `while`: YJIT compiles the whole of it, where a
      # block that `each_with_index` calls costs several times as much for each item.
      private def each_changing_part(object)
        return parts(object).each { |step, part| yield step, part unless unchanging?(part) } unless object.instance_of?(::Array)
        return if object.all?(::Integer) # asked in C, item by item, at under half the cost of the loop

        at = 0
        while at < object.length
          part = object[at]
          yield at, part unless ::Integer === part || unchanging?(part)
          at += 1
        end
      end

      # What #parts lists, less the parts a path search never queues: a number, symbol, string, nil
      # or boolean has no parts of its own, and a path is asked for a part or an Array only. An
      # Array of room tiles holds thousands of them, so they are passed over without a [index, item]
      # pair made for each.
      def parts_to_search(object)
        return parts(object).reject { |_step, part| scalar_part?(part) } unless object.is_a?(Array)
        # A table of whole numbers (a level's cells) is the common big Array, and Ruby's own pass
        # over it settles that it holds no part. It is checked afresh for every search, so a table
        # the game changed since is never taken for the one that was looked at.
        return [] if object.all?(Integer)

        found = []
        object.each_with_index { |item, at| found << [at, item] unless scalar_part?(item) }
        found
      end

      # Is +object+ one of the framework's own handles, which #parts lists nothing of whatever
      # the game does? A Hash, an Array or a Struct holds nothing now and may hold something
      # after a write, so none of those is.
      def never_holds_parts?(object)
        KINDS_WITH_LISTED_PARTS.none? { |kind| object.is_a?(kind) } &&
          object.class.name.to_s.start_with?("VBlank::")
      end

      # Asked by test_places_part_at_step.rb, which holds #part_at_step to what #parts lists.
      public :parts, :part_at_step, :parts_to_search, :never_holds_parts?

      private

      def scalar_part?(part)
        case part
        when Numeric, Symbol, String, NilClass, TrueClass, FalseClass then true
        else false
        end
      end

      def variable(key, binding, place)
        refuse_second_run!(key, binding, place)
        # A local setup gave a `var` handle is that variable, and keeps the name and settings its
        # `var` line gave. Any other is a variable named as the local is, or `name_2` where a
        # variable has that name already (Kinds::Variable.started).
        start = binding.local_variable_get(key.name)
        return @variables[key] if @variables.key?(key)

        sets = numbers_set_between_played_lines(key, start, place)
        start = sets.first.value if sets
        start = number_before_block_set(key, start) unless sets
        drawn = SetupWrites.draw?(start)
        start = copy_of_draw(start) if drawn && shared_variable?(start)
        join_drawn_number(start.name, @builder.setup_part_owners(key, place), key.name) if drawn

        # A `var` line's handle is declared already, in the part its line is in.
        owners = start.is_a?(DSL::Value) && start.handle? ? [] : @builder.setup_part_owners(key, place)
        @variables[key] = @builder.with_part_owners(owners) do
          kept_start(@builder.noting_lasting_places { Kinds::Variable.started(@builder, key.name, start, place, site: [key].freeze) }, start, place, [key].freeze)
        end
        if sets
          store_numbers_set_again(@variables[key], sets, place)
          note_started_in_setup(key, sets.last.value, stored: sets_to_store(key).size)
        else
          note_started_in_setup(key, start)
        end
        @variables[key]
      end

      # The number the game block's own local +key+ held after its first line, where a block that
      # setup runs gave it another (+start+, what it holds now): a statement setup played before the
      # block ran saw the first.
      private def number_before_block_set(key, start)
        return start unless start.is_a?(Integer) && @builder.numbers_set_in_setup_own?(key)

        sets = @builder.numbers_set_in_setup(key.name)
        sets && sets.last.value != start ? sets.first.value : start
      end

      # The variable of the game block's own local +key+ was made while setup still ran, holding
      # the number +start+, with the first +stored+ of the local's numbers
      # (Builder#numbers_set_in_setup) written to it already. A line or a block that setup runs
      # after that gives the local another number, which #store_numbers_setup_left stores where it
      # was given.
      private def note_started_in_setup(key, start, stored: 0)
        # A local that a block reads at a wait may be given a value of any plain kind after it.
        return unless start.is_a?(Integer) || (@builder.frame_read?(key.name) && SetupWrites.plain?(start))
        return unless @builder.setup_end_mark.nil? && @builder.numbers_set_in_setup_own?(key)

        (@started_in_setup ||= {})[key] = [start, stored]
      end

      # Setup is over, and +binding+ is the game block's: each variable made while it ran from a
      # local of the block takes the numbers the local was given afterwards, each stored where the
      # line that gave it ended, as ruby played the statements between with the number before it.
      def store_numbers_setup_left(binding)
        (@started_in_setup || {}).each do |key, (started, stored)|
          variable = @variables[key] or next
          final = binding.local_variable_get(key.name)
          steps = (sets_to_store(key) || []).drop(stored).map { |set| [set.mark, set.value] }
          # A local that holds its variable by now has no last number of its own.
          if final.is_a?(Integer) || (@builder.changed_after_wait?(key.name) && SetupWrites.plain?(final))
            steps << [before_game_loop(@builder.setup_end_mark), final]
          end
          store_each_number_given(variable, started, steps, Messages::AuthorSource.file_and_line(key.file))
        end
      end
      public :store_numbers_setup_left

      # Where setup ends, as +ended+ names it, but before the game loop and the routines it closes
      # with, which a number setup left must be stored ahead of.
      private def before_game_loop(ended)
        children = ended.container.children
        at = children.rindex { |statement| !%i[loop func].include?(statement.kind) }
        VBlank::Builder::StatementMark.new(container: ended.container, last: at && children[at])
      end

      # +steps+, each a mark and the number the local held from there on, stored in order after +before+, skipping a
      # number that is the one already held and keeping only the last of those at one mark.
      private def store_each_number_given(variable, before, steps, place)
        steps.chunk_while { |one, other| !marks_differ?(one.first, other.first) }.map(&:last).each do |mark, value|
          next if value.eql?(before)

          @builder.record_at(mark) { store_set_value(variable, value, place) }
          before = value
        end
      end

      # A number goes into the variable as it is. A value of another kind is written as a line of
      # game code writes it, which keeps what kind it is.
      private def store_set_value(variable, value, place)
        number = Integer === value && variable.instance_of?(Kinds::Variable) && !variable.or_nil? && !variable.mixed?
        number ? variable.handle.write_value(value) : variable.write(value, place)
      end

      # The values setup gave the game block's own local +key+: its numbers, or where a wait ran a
      # block that read another value than the last, its values of every plain kind.
      private def sets_to_store(key)
        @builder.numbers_set_in_setup(key.name) ||
          (@builder.values_set_in_setup(key.name) if @builder.changed_after_wait?(key.name))
      end

      # The numbers the game block's local +key+ was given on its lines, where setup recorded a
      # statement between two of them (a `repeat` that calls a routine reading it): Ruby played that
      # statement with the earlier number, so the variable starts at the first and takes each later
      # one where its line is. Nil where nothing was recorded between them.
      def numbers_set_between_played_lines(key, start, place)
        return nil unless @builder.numbers_set_in_setup_own?(key)

        # Two numbers set with nothing recorded between them are one: the later is what a statement
        # recorded after saw.
        sets = (sets_to_store(key) if SetupWrites.plain?(start))&.chunk_while { |before, after| !marks_differ?(before.mark, after.mark) }&.map(&:last)
        played = sets&.each_cons(2)&.any? { |before, after| marks_differ?(before.mark, after.mark) }
        return nil unless played

        return sets if sets.last.value.eql?(start)

        # A block setup ran set it again after its last line. With nothing played since then the
        # number the block left is that line's number: no played statement saw it between. Where a
        # statement was played, it saw the line's number, and the block's number is stored where
        # setup ends.
        return [*sets[0...-1], sets.last.with(value: start)] unless played_after?(sets.last.mark)

        # Where setup has not ended yet, the line that stores the number has no place to stand. No
        # game has reached this, so it is told to the author rather than guessed.
        ended = @builder.setup_end_mark
        refuse_set_before_setup_ended!(key, place) if ended.nil?
        [*sets, sets.last.with(number: start, mark: before_game_loop(ended))]
      end

      # Was a statement played between +mark+ and the end of setup? The game loop that closes setup
      # and the routines it declares are not. Where setup was not watched, one was.
      def played_after?(mark)
        ended = @builder.setup_end_mark
        return true if ended.nil? || !mark.container.equal?(ended.container)

        children = mark.container.children
        last = @builder.statement_now(mark.last)
        at = last ? children.rindex { |statement| statement.equal?(last) } : -1
        return true if at.nil?

        children.drop(at + 1).any? { |statement| !%i[loop func].include?(statement.kind) }
      end

      # Refuses a local that a block set again while setup still ran, after a statement it played.
      def refuse_set_before_setup_ended!(key, place)
        raise Refused.not_built_with_fix(place, "`#{key.name}`, set again inside a block that setup runs after a played statement,",
                                         why: "The build cannot tell where setup ends yet, so it cannot store the number there.",
                                         fix: "To fix this, set `#{key.name}` on its own lines in the game block.")
      end

      private def marks_differ?(one, other)
        !one.container.equal?(other.container) || !one.last.equal?(other.last)
      end

      # Stores each number of +sets+ after the first in +variable+ where its line was, unless
      # nothing was recorded since the line before.
      def store_numbers_set_again(variable, sets, place)
        sets.each_cons(2) do |before, after|
          next unless marks_differ?(before.mark, after.mark)

          @builder.record_at(after.mark) { store_set_value(variable, after.value, place) }
        end
      end

      def refuse_second_run!(key, binding, place)
        first = (@bindings[key] ||= binding)
        return if first.equal?(binding) || same_local?(first, binding, key.name)

        raise Refused.not_built_yet(place, "A local of a block or lambda that setup runs more than once, which the game changes,")
      end

      # Do +one+ and +other+ reach one local +name+, or a local each of its own? Ruby answers this
      # only by a write: a mark put in through one and looked for through the other. The local holds
      # its own value again before this returns, so setup's objects are as setup left them.
      def same_local?(one, other, name)
        held = one.local_variable_get(name)
        mark = Object.new
        one.local_variable_set(name, mark)
        other.local_variable_get(name).equal?(mark)
      ensure
        one.local_variable_set(name, held)
      end
    end
  end
end
