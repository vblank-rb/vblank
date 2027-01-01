# frozen_string_literal: true

require "monitor"

require_relative "ruby_compiler/shortcuts"        # The shortcuts the compiler takes, each with an off switch
require_relative "ruby_compiler/refused"          # The one compiler error
require_relative "ruby_compiler/refusal_unwalked" # Code a refusal left unwalked
require_relative "ruby_compiler/refusal_rewrite"  # The fix a refusal prints
require_relative "ruby_compiler/node_table"       # What each kind of Prism node is in per-frame code and in setup
require_relative "ruby_compiler/source"           # A block's tree, found from where Ruby says it was written
require_relative "ruby_compiler/setup_notice"      # Where a setup that runs for long is, said every ten seconds
require_relative "ruby_compiler/build_place"       # Where a build is in the game's code, told to its progress
require_relative "ruby_compiler/caller_code"      # The method a line on the stack is part of
require_relative "ruby_compiler/kept_traces"      # The traces a build sets on the game's code, each set once
require_relative "ruby_compiler/below_loop"       # The lines of setup below `game_loop`, which Ruby never runs
require_relative "ruby_compiler/constants"        # The rule for a constant named in per-frame code
require_relative "ruby_compiler/core_effects"     # Which core methods are pure
require_relative "ruby_compiler/kinds"            # The kinds of value a played place holds
require_relative "ruby_compiler/nil_places"       # What a place that may hold nil is on the console
require_relative "ruby_compiler/mixed_kinds"      # A place that holds true or false, then a number
require_relative "ruby_compiler/words_kinds"      # A place that holds one of several known Strings
require_relative "ruby_compiler/thing_reference"   # A local that holds a thing of a pool
require_relative "ruby_compiler/given_lines"      # The lines that give a place what it holds, for a refusal
require_relative "ruby_compiler/choices"          # The places that hold one of several objects
require_relative "ruby_compiler/loop_rounds"      # What the walk notes of the loops it is inside
require_relative "ruby_compiler/nil_answers"      # The reads of an Array whose nil the game can tell
require_relative "ruby_compiler/nil_sources"      # Whether a number's nil is only ever a read past the end
require_relative "ruby_compiler/state_names"      # The Symbols each variable of a Symbol may hold
require_relative "ruby_compiler/state_flow"       # The same followed through the finished program, Arrays too
require_relative "ruby_compiler/array_settings"   # What `Array.new` takes in setup for an Array the game keeps
require_relative "ruby_compiler/array_room"       # What an Array per-frame code changes is on the console
require_relative "ruby_compiler/object_array_room" # An Array of the game's objects the game keeps: slots of their room
# Must load after array_room and kinds: an Array made in per-frame code is an ArrayRoom, and its local a Kinds::Variable.
require_relative "ruby_compiler/made_arrays"      # The Arrays that per-frame code makes
# Must load after array_room and nil_places: an Array of a pool is an ArrayRoom, and its place a Kinds::Variable.
require_relative "ruby_compiler/array_pools"      # The places that hold one of several Arrays
require_relative "ruby_compiler/row_liveness"     # Which rows of a pool hold Arrays the game can still reach
require_relative "ruby_compiler/array_facts"      # What a whole Array holds, asked of its items once
require_relative "ruby_compiler/array_table"      # What an Array per-frame code never changes is on the console
require_relative "ruby_compiler/path_search"      # One search for where setup's objects are, asked of many
require_relative "ruby_compiler/holder_index"     # Who holds setup's objects, one walk for every Array
require_relative "ruby_compiler/kept_items"       # The items of Hashes that `||=` keeps
require_relative "ruby_compiler/places"           # The places per-frame code writes
require_relative "ruby_compiler/arithmetic"       # Ruby's division, and what a played number answers
# Must load before calls: its verbs are among the builder's.
require_relative "ruby_compiler/block_takers"     # What each verb does with the block it takes
require_relative "ruby_compiler/unpacking_handles" # What an unpacking routine may ask of the copy and the pack
require_relative "ruby_compiler/setup_word_tests" # Whether a test the game changes picks setup's words
require_relative "ruby_compiler/reading_verbs"    # The verbs that go on reading a number setup hands them
require_relative "ruby_compiler/kept_places"      # The places of the plain numbers a save record keeps
require_relative "ruby_compiler/kept_names"        # The variable of each name a game's author gave
require_relative "ruby_compiler/initialize_watch"  # The traces that tell which objects setup made
require_relative "ruby_compiler/memo_slots"        # What a scene's initialize put in a slot a helper keeps
require_relative "ruby_compiler/outside_changes"  # What a scene's making changes outside the scene
require_relative "ruby_compiler/game_files"       # The files of a game and what their trees say
require_relative "ruby_compiler/class_variables"  # Refuses a class variable in a game's code
require_relative "ruby_compiler/setup_state_reads"  # The class variables and globals a scene's initialize reads
require_relative "ruby_compiler/loop_places"      # What a `repeat`'s number is known to be, where its block reads an Array
require_relative "ruby_compiler/counted_whiles"   # The same for the counter a `while` counts up
require_relative "ruby_compiler/bounded_names"    # A variable's bound, from every line that sets it
require_relative "ruby_compiler/fixed_picks"      # A fixed name or number that picks a scene
require_relative "ruby_compiler/game_tests_on_way" # Whether a test on the way to a line keeps a name out
require_relative "ruby_compiler/picked_names"     # Names picked while the game runs
require_relative "ruby_compiler/named_numbers"    # A verb handed a number of the game by its name
require_relative "ruby_compiler/stale_reads"      # A use of a place the console has written
require_relative "ruby_compiler/known_writes"     # What a statement the console runs leaves in a place
require_relative "ruby_compiler/stale_fields"     # A field the console counts, kept from a later line of setup
require_relative "ruby_compiler/stale_field_stand_in" # What such a field holds until the setting up ends
require_relative "ruby_compiler/stale_field_lines" # The line that used such a field
require_relative "ruby_compiler/stale_field_fix"  # What its refusal says to write
require_relative "ruby_compiler/setup_writes"     # A number of the setting up written on the console
require_relative "ruby_compiler/setup_wait_reads" # What a block reads at a wait of the setting up
require_relative "ruby_compiler/setup_scene_calls" # `call mode` above the game loop
require_relative "ruby_compiler/per_frame_verbs"  # The builder of a game built on the compiler
require_relative "ruby_compiler/calls"            # A call per-frame code makes, run for real
require_relative "ruby_compiler/setup_handles"    # A handle of the library walked where a game calls it above its loop
require_relative "ruby_compiler/branches"         # The tests of per-frame code
require_relative "ruby_compiler/known_fields"     # The numbers fields of parts hold after a line set them
require_relative "ruby_compiler/loops"            # The loops of per-frame code
require_relative "ruby_compiler/guard_next"       # A walk's `next if` as a test
require_relative "ruby_compiler/held_by"          # Whether an object keeps another, for SetupParts
require_relative "ruby_compiler/seed_watch"       # The `Kernel.srand` of a setup, refused
require_relative "ruby_compiler/setup_parts"      # Which part a local of setup belongs to
require_relative "ruby_compiler/machine_reads"    # A read of the machine stops a call worked out in Ruby
require_relative "ruby_compiler/methods"          # The methods of the game's own objects
require_relative "ruby_compiler/kept_calls"       # The answers a build kept for calls worked out
require_relative "ruby_compiler/var_copies"       # The places that take a `var` line's number
require_relative "ruby_compiler/past_numbers"     # A known number past what the number beside it can hold
require_relative "ruby_compiler/fractions"        # A whole number and a fraction worked out together
require_relative "ruby_compiler/procs"            # A Proc setup made, called by per-frame code
require_relative "ruby_compiler/own_blocks"       # A block given to a method of the game's own
require_relative "ruby_compiler/handed_blocks"    # The block a Symbol or a block handed on stands for
require_relative "ruby_compiler/array_walks"      # The walks of an Array that answer one value, written out as `each`
require_relative "ruby_compiler/clamps"           # `clamp` of a thing that orders itself, written out as lines
require_relative "ruby_compiler/setup_watch"      # What a once run while building is watched for
require_relative "ruby_compiler/outside_reach"    # What a game's setup can reach outside its build, read from its code
require_relative "ruby_compiler/unseen_hook"      # The calls of one object, told to a watch without tracing every call
require_relative "ruby_compiler/outside_state"    # What the game keeps outside its build, put back before each rebuild
require_relative "ruby_compiler/changing_numbers" # Numbers setup hands on that the game changes later
require_relative "ruby_compiler/known_seed"        # The last reading of a build, kept for the unchanged game
require_relative "ruby_compiler/once_allow_list"  # Whether a once may run while the game builds
require_relative "ruby_compiler/once"             # Parts made once in per-frame code
require_relative "ruby_compiler/rehearsal"        # A body walked twice, to make its handles first
require_relative "ruby_compiler/unmade_handles"   # Nil tests of a sprite its line has not made yet
# Must load after places and unmade_handles: it words the facts they keep.
require_relative "ruby_compiler/reading_reason"   # Why a game is read again, for the build's log
require_relative "ruby_compiler/order"            # Ruby's order of evaluation, kept for values read later
require_relative "ruby_compiler/exits"            # Leaving a method or block part way
require_relative "ruby_compiler/early_rooms"      # The rooms found from what setup made, before a reading does
require_relative "ruby_compiler/making"           # Objects made in per-frame code
require_relative "ruby_compiler/object_room"      # The room of many slots a class's objects live in
require_relative "ruby_compiler/array_memory"      # Which memory a room is in, from its Arrays' `fast:`
require_relative "ruby_compiler/room_bound"       # The most places of a room that the game can take at once
require_relative "ruby_compiler/full_room"        # What a room does when every slot is held
require_relative "ruby_compiler/array_calls"      # What per-frame code asks of an Array
require_relative "ruby_compiler/array_records"    # A frozen Array of records read as a table for each field
require_relative "ruby_compiler/object_array_calls" # What per-frame code asks of an Array of the game's objects
require_relative "ruby_compiler/array_reorders"   # delete_at, delete_if, sort! and sort_by! on an Array the game keeps
require_relative "ruby_compiler/drawn_arrays"     # An Array of Structs drawn as sprites, kept as a pool
require_relative "ruby_compiler/default_blocks"   # Default blocks of a Hash the console can stand in for
require_relative "ruby_compiler/known_hashes"     # What per-frame code asks of a Hash setup made
require_relative "ruby_compiler/picked_lists"      # A list picked from several by a number the game works out
require_relative "ruby_compiler/patterns"         # `case value in pattern`
require_relative "ruby_compiler/array_making"     # The lines of per-frame code that make an Array
require_relative "ruby_compiler/played_text"       # A String the game works out, kept as character codes
require_relative "ruby_compiler/played_texts"      # The lines of per-frame code that make played text and ask it
require_relative "ruby_compiler/nil_calls"        # What per-frame code asks of a value that may be nil
require_relative "ruby_compiler/nil_operators"    # The operators that choose by nil and false: || && ||= &&= &.
require_relative "ruby_compiler/choice_calls"     # What per-frame code asks of one of several objects
require_relative "ruby_compiler/array_choice_refusals" # The refusals of an Array with such an item
require_relative "ruby_compiler/second_names"     # A second name for a Hash that a loop makes again
require_relative "ruby_compiler/bare_verb_refusal" # A verb of the game called by its bare name in a class of the game's own
require_relative "ruby_compiler/snake_case"        # A class's name in snake case
require_relative "ruby_compiler/mixed_calls"       # What per-frame code asks of a place that holds true or false, then a number
require_relative "ruby_compiler/handle_numbers"    # What a handle's method or verb that reads a number can be given
require_relative "ruby_compiler/words_calls"        # What per-frame code asks of one of several known Strings
require_relative "ruby_compiler/made_name_calls"   # `call :"level#{n}"`, a pick among the routines it can name
require_relative "ruby_compiler/stand_ins"        # Random, Time and Date in per-frame code
require_relative "ruby_compiler/self_calls"       # A method that calls itself, walked into a routine of its own
# Must load after branches, loops, methods, self_calls, procs, once, order, exits, making,
# array_calls, array_records, object_array_calls, array_reorders, drawn_arrays, patterns,
# array_making, nil_calls, nil_operators, choice_calls, array_choice_refusals, second_names and
# stand_ins: the walk includes them.
require_relative "ruby_compiler/walk"             # Per-frame code compiled from its tree

module VBlank
  # The compiler from plain Ruby to the IR, the one way a game's code is read. Setup code runs as
  # real Ruby, once, while the game is built; per-frame code (the blocks of the game verbs, and what
  # they reach) is compiled from its Prism tree, with the real objects setup made in hand. A place
  # per-frame code writes lives on the console, and anything else stays Ruby. No answer comes from
  # how a line is spelled or how its file was loaded. ruby_compiler/README.md says why it exists
  # and what it is; docs/plain-ruby-compiler/ has the design it is built to.
  #
  # VBlank.build asks it for the game's block and gets back a block that records the game on a
  # builder, so the checks and every lowering see the same kind of block.
  module RubyCompiler
    # How a game's whole numbers can divide (Settings).
    DIVISIONS = %i[floor toward_zero].freeze

    # What a game tells the compiler. +allow+ names constants per-frame code may use, on the game's
    # word that they are safe there.
    # +division+ is how `/` and `%` round a whole number: `:floor`, Ruby's, or `:toward_zero`, as C
    # rounds. +rooms+ is how many objects of each class the game may keep at
    # once where the build cannot count them (ObjectRoom), by class: `rooms: { Ball => 16 }`. It is
    # kept by the class's name, the same from one build to the next. +shortcuts+ says which shortcuts the compiler may take
    # (Shortcuts); all of them unless `VBLANK_PLAIN` says otherwise.
    Settings = Data.define(:allow, :division, :rooms, :shortcuts) do
      def initialize(allow: [], division: :floor, rooms: {}, shortcuts: Shortcuts.default)
        unless DIVISIONS.include?(division)
          raise ArgumentError, "division: is #{division.inspect}. It must be :floor, Ruby's division and the default, " \
                               "or :toward_zero."
        end

        super(allow: allow.map(&:to_s).freeze, division: division, rooms: Settings.room_sizes(rooms), shortcuts: shortcuts)
      end

      # +rooms+ as each class's name to its size, refused where it is not a class and a number of
      # objects.
      def self.room_sizes(rooms)
        unless rooms.is_a?(Hash) && rooms.all? { |kind, size| kind.is_a?(Class) && RubyCompiler.class_name(kind) && size.is_a?(Integer) && size.positive? }
          raise ArgumentError, "rooms: is #{rooms.inspect}. It must name each class and how many of its objects " \
                               "the game can keep at once, like `rooms: { Ball => 16 }`."
        end

        rooms.to_h { |kind, size| [RubyCompiler.class_name(kind).freeze, size] }.freeze
      end
    end

    # The block a game built on the compiler runs on its builder: the game's own block (+setup+), run
    # as Ruby, with its per-frame code compiled knowing the places in +known+ (Places::Key) are
    # played from the start, the onces in +played_onces+ made as the game plays (Once::Note by
    # Once::Site), and the making sites in +changing_sites+ (Making::Site) whose objects change
    # after they are made. The lines that set +watched_locals+ are watched as setup runs
    # (SetupParts#unwatched_locals_asked). A Proc of its own kind, so nothing reads it as plain Ruby
    # again.
    class GameBlock < Proc
      # What a build writes while it runs: the builder the game is built on, and what the game keeps outside its
      # build, as its first build found it (OutsideState).
      Kept = Struct.new(:outside, :builder, :finding_handle_tests) do
        # Notes what the game whose block is +setup+ keeps outside its build as its first build starts, and puts it back as
        # each later one does (OutsideState): Ruby runs setup once.
        def note_outside(setup)
          return outside.put_back!(setup) if outside

          self.outside = OutsideState.new(setup, File.dirname(File.expand_path(setup.source_location.first)))
        end
      end

      # Takes away the constants the game's block set, once the game is built
      # (OutsideState#take_back_constants!).
      def take_back_constants! = GameBlock.kept(@token).outside&.take_back_constants!

      # Lets go of the builder the game was last built on, once the build is over. The entry in KEPT
      # holds the builder, the builder holds this block, and the block holds the token the entry is
      # found by: a WeakKeyMap does not let go of an entry whose value reaches its key, so without
      # this each game built in a process stays in memory with its parse trees and its program.
      #
      # What the build kept on the game's objects (KeptCalls) is taken off them here, so no build
      # sees another's.
      def release_builder
        kept = GameBlock.kept(@token)
        kept.builder&.kept_calls&.remove_fields
        kept.builder = nil
      end

      # Where each Ractor keeps what the builds in it write, by the token of the block that is built (+token+, made with
      # the block). A game kept in a constant is made shareable (Cartridge::Game#initialize), so its block is frozen and
      # cannot hold what a build writes, and a block that refers to itself cannot be made shareable. The token is a frozen
      # object that the block's code and the block both hold, and this finds what the build of that block wrote in this
      # Ractor, as one Ractor's own: each Ractor builds a shared game apart. A block that is let go lets its entry go.
      KEPT = :vblank_game_blocks_kept

      def self.kept(token) = (Ractor.current[KEPT] ||= ObjectSpace::WeakKeyMap.new)[token] ||= Kept.new

      def self.made(setup, settings, known, played_onces: {}.freeze, changing_sites: Set.new.freeze, room_classes: Set.new.freeze,
                    watched_locals: Set.new.freeze, outside: nil, early_rooms: EarlyRooms::NONE)
        token = Object.new.freeze
        block = block_running(setup, settings, known, played_onces: played_onces, changing_sites: changing_sites,
                                                      room_classes: room_classes, watched_locals: watched_locals, token: token)
        block.keep(setup, settings, known, played_onces: played_onces, changing_sites: changing_sites, room_classes: room_classes,
                                           outside: outside, token: token, watched_locals: watched_locals, early_rooms: early_rooms)
      end

      # The block itself, which its caller gives what it keeps. Must have no keyword with a default:
      # Ruby counts one worked out as the method runs as a variable assigned again, and a block that
      # reads one cannot be made shareable, as the block of a game kept in a constant is
      # (Cartridge::Game#initialize).
      private_class_method def self.block_running(setup, settings, known, played_onces:, changing_sites:, room_classes:,
                                                  watched_locals:, token:)
        new do
          extend(PerFrameVerbs)
          GameBlock.kept(token).builder = self
          start_compiling(settings, known, played_onces, changing_sites, room_classes, watched_locals)
          unmade_handles.find_tests! if GameBlock.kept(token).finding_handle_tests
          note_game_folder(File.dirname(File.expand_path(setup.source_location.first)))
          note_game_file(File.expand_path(setup.source_location.first))
          note_game_block(setup)
          kept = GameBlock.kept(token)
          kept.note_outside(setup)
          kept.outside.watching_unseen { keeping_array_settings { running_setup(setup) { instance_exec(&setup) } } }
        end
      end

      attr_reader :setup, :settings, :known, :played_onces, :changing_sites, :room_classes, :watched_locals

      # The rooms given early, found from what setup made (EarlyRooms).
      attr_reader :early_rooms

      # The folder of the file the game's block is in.
      def game_folder = File.dirname(File.expand_path(setup.source_location.first))

      # What the game keeps outside its build, as its first build found it (OutsideState).
      def outside = GameBlock.kept(@token).outside

      # Notes what the game keeps outside its build as its first build starts, and puts it back as each later one
      # does (OutsideState): Ruby runs setup once.
      def note_outside = GameBlock.kept(@token).note_outside(@setup)

      # The builder the game was last built on, or nil.
      def builder = GameBlock.kept(@token).builder

      def note_builder(builder) = GameBlock.kept(@token).builder = builder

      def keep(setup, settings, known, played_onces:, changing_sites:, room_classes:, outside: nil, token: Object.new.freeze,
               watched_locals: Set.new.freeze, early_rooms: EarlyRooms::OFF)
        @token = token
        GameBlock.kept(token).outside = outside if outside
        @setup = setup
        @settings = settings
        @known = known
        @played_onces = played_onces
        @changing_sites = changing_sites
        @room_classes = room_classes
        @watched_locals = watched_locals
        @early_rooms = early_rooms
        self
      end

      # This game built again from the start, knowing more: +known+ places, +played_onces+,
      # +changing_sites+ and +room_classes+ (names of classes), each this block's where not given.
      # The locals the round just built must have watched (PerFrameVerbs#part_locals_to_watch) are
      # watched from here on, whatever it is built again for.
      def rebuilt_with(known: @known, played_onces: @played_onces, changing_sites: @changing_sites, room_classes: @room_classes,
                       watched_locals: @watched_locals)
        rooms = known.grep(Places::RoomClass).to_set(&:kind_name)
        watched = (watched_locals | (builder&.part_locals_to_watch || [])).freeze
        all = (room_classes | rooms).freeze
        early = early_rooms_with(all - @room_classes, plain: EarlyRooms::Plain.new(known: known.freeze, played_onces: played_onces,
                                                                                   changing_sites: changing_sites, room_classes: all,
                                                                                   watched_locals: watched))
        GameBlock.made(@setup, @settings, known.freeze, played_onces: played_onces, changing_sites: changing_sites,
                                                        room_classes: (all | early.classes).freeze, watched_locals: watched,
                                                        outside: outside, early_rooms: early)
      end

      # The early rooms of the next reading, which gives +rooms+ to classes for the first time, and
      # would start with +plain+ were none found early. Where this block has not been read there is
      # nothing setup made to follow.
      private def early_rooms_with(rooms, plain:)
        return early_rooms unless builder&.compiled_places

        early_rooms.widened(builder.compiled_places, rooms, plain: plain)
      end

      # This game read as it is read with no room found early for the classes named in +gone+, from
      # where it stood before the first early room, knowing still what became of each nil test of a
      # handle, which may have been found since. With no room left, none is looked for again.
      def without_early_rooms(gone = early_rooms.classes)
        plain = early_rooms.plain
        rest = early_rooms.without(gone)
        rest = EarlyRooms::OFF unless rest.any?
        GameBlock.made(@setup, @settings, (plain.known | handle_test_facts).freeze,
                       played_onces: plain.played_onces, changing_sites: plain.changing_sites,
                                                       room_classes: (plain.room_classes | rest.classes).freeze,
                                                       watched_locals: plain.watched_locals, outside: outside, early_rooms: rest)
      end

      # What this game knows of its nil tests of handles: which are played, and which the build
      # answers.
      private def handle_test_facts
        tested = known.grep(UnmadeHandles::Tested).flat_map { |fact| UnmadeHandles.known_to_test(fact.line) }
        known.grep(UnmadeHandles::Untested) + tested
      end

      # Is this the game of +block+ with a room found early dropped?
      def drops_early_rooms_of?(block) = !block.early_rooms.classes.subset?(early_rooms.classes)

      # The lines of game code whose handles the reading on +builder+ asked for nil, and that this
      # block does not know to be played or not (UnmadeHandles).
      def undecided_handle_tests(builder)
        builder.unmade_handles.lines_asked.reject do |line|
          known.include?(UnmadeHandles::Tested.new(line: line)) || known.include?(UnmadeHandles::Untested.new(line: line))
        end
      end

      # This game, whose reading plays every nil test of a handle that it finds
      # (UnmadeHandles#find_tests!). A game built again from it does not.
      def finding_handle_tests
        GameBlock.kept(@token).finding_handle_tests = true
        self
      end

      # Does this game play a nil test of a handle?
      def plays_handle_tests? = known.any?(UnmadeHandles::Tested)

      # Does the build answer a nil test of a handle in this game, and not the game?
      def answers_handle_tests? = known.any?(UnmadeHandles::Untested)

      # This game, with the nil tests of the handles that +lines+ make answered by the build.
      def answering_handle_tests(lines)
        rebuilt_with(known: known | lines.map { |line| UnmadeHandles::Untested.new(line: line) })
      end

      # This game as its first reading was, knowing only that the nil tests it plays are to be
      # answered by the build.
      def from_nothing_without_handle_tests
        lines = known.grep(UnmadeHandles::Tested).map(&:line) + known.grep(UnmadeHandles::Untested).map(&:line)
        GameBlock.made(@setup, @settings, Set.new.freeze, outside: outside,
                       early_rooms: early_rooms.looking? ? EarlyRooms::NONE : EarlyRooms::OFF).answering_handle_tests(lines)
      end

      # Takes on what the reading of +block+, and every reading of the build before it, started
      # with, as this one is asked for after them.
      def after_reading_of(block)
        @inputs_read = [*block.inputs_read, block.reading_inputs]
        self
      end

      # Would a reading of this block start with all that an earlier one started with?
      def read_already? = inputs_read.include?(reading_inputs)

      # Would a reading of this block start with just what one of +block+ starts with?
      def starts_as?(block) = reading_inputs == block.reading_inputs

      protected def inputs_read = @inputs_read || []

      protected def reading_inputs = [settings, known, played_onces, changing_sites, room_classes, watched_locals]

      # This game, knowing all it knows, with the shortcut +name+ off (Shortcuts).
      def without_shortcut(name)
        settings = @settings.with(shortcuts: Shortcuts.without(*@settings.shortcuts.off, name))
        GameBlock.made(@setup, settings, @known, played_onces: @played_onces, changing_sites: @changing_sites,
                                                 room_classes: @room_classes, watched_locals: @watched_locals,
                                                 outside: outside, early_rooms: EarlyRooms::OFF)
      end
    end

    # The block that starts the builder of a game's data pack unpacking on the compiler (UnpackingBlock.made): the
    # unpacking is a program of its own (Builder::DataPacks#unpacking_program), and its routines are per-frame code with
    # no setup of their own. It is built again from the start where a build finds what a GameBlock's does, and is built
    # with the game's +settings+, its constants found from the game's folder (+game_folder+).
    class UnpackingBlock < GameBlock
      def self.made(settings, game_folder, known = Set.new.freeze, played_onces = {}.freeze, changing_sites = Set.new.freeze,
                    room_classes = Set.new.freeze)
        block = new do
          extend(PerFrameVerbs)
          block.note_builder(self)
          start_compiling(settings, known, played_onces, changing_sites, room_classes)
          note_game_folder(game_folder)
        end
        block.keep(nil, settings, known, played_onces: played_onces, changing_sites: changing_sites, room_classes: room_classes)
             .in_folder(game_folder)
      end

      def in_folder(game_folder)
        @game_folder = game_folder
        self
      end

      # The unpacking's block has no setup of its own: the folder is the one it was made with.
      def game_folder = @game_folder

      def rebuilt_with(known: @known, played_onces: @played_onces, changing_sites: @changing_sites, room_classes: @room_classes)
        rooms = known.grep(Places::RoomClass).to_set(&:kind_name)
        UnpackingBlock.made(@settings, @game_folder, known.freeze, played_onces, changing_sites, (room_classes | rooms).freeze)
      end
    end

    module_function

    # What the block gives, the build of a data pack's unpacking in the game +builder+ builds, done again from the start
    # until it is settled, as a game's build is (Cartridge::EvaluatedGame): the block is handed the UnpackingBlock to
    # start its builder with, and builds the whole program on it.
    def unpacking_built(builder, formats)
      block = if compiling?(builder)
                UnpackingBlock.made(builder.compiler_settings, builder.game_folder)
              else
                UnpackingBlock.made(Settings.new, compiled_formats_folder(formats))
              end
      loop do
        built = nil
        round = block
        # A build of its own, which may come after the game's: its files are asked of once (Source.checking_files_once).
        again = build_onces_known(block) { Source.checking_files_once { built = yield(block) } }
        block = next_reading(block, block.builder, again)
        # The builder is let go once its round is over (GameBlock#release_builder), or this Ractor's
        # table of builds keeps every unpacking built in the process, with its programs.
        round.release_builder
        return built unless block
      end
    ensure
      block&.release_builder
    end

    # Is the unpacking of +builder+'s game, whose routines are +routines+ (DSL::PackSlots::Routine),
    # built on the compiler? It is wherever the game is.
    #
    # A builder that is not on the compiler (a game's test makes one with `Builder.new`) builds the
    # unpacking on the compiler where a format given to it (+formats+) has its routine in a file of
    # a game (#compiled_game_format?). Run unwalked, such a routine tests a value with Ruby's `if`,
    # which a value answers as true each time.
    def unpacking_compiled?(builder, routines, formats)
      return true if compiling?(builder)

      !routines.empty? && formats.any? { |format| compiled_game_format?(format) }
    end

    # Is +path+ a file of the game's own that the compiler reads: not VBlank's, not Ruby's or a
    # gem's?
    def game_code_path?(path)
      !path.start_with?(VBlank::LIBRARY_FOLDER, Source::RUBY_LIBRARY, *VBlank::EMULATOR_LIBRARIES) && !path.include?("/gems/")
    end

    # Runs the block, the build of +block+, a game's block, while no other thread of this Ractor builds a game on the
    # compiler. Each build of such a game after its first puts back what the game keeps outside it (OutsideState), so a
    # build in another thread would change it under this one, or have it put back under its own. Ractors build apart.
    def serializing_build(block, &)
      return yield unless block.is_a?(GameBlock)

      building_alone { Source.checking_files_once { SetupNotice.watching(block.game_folder, &) } }
    end

    # Runs the block while no other thread of this Ractor builds a game on the compiler: a test that plays a game as
    # Ruby, or sets what a game keeps outside it, asks for this too. A thread started while a build ran (it inherits the
    # mark the build sets in Fiber storage) that would wait for that build is refused: the build may be waiting for it.
    def building_alone
      lock = Ractor.store_if_absent(:vblank_compiled_builds) { Monitor.new }
      refuse_build_inside_build! if Fiber[:vblank_building] && lock.mon_locked? && !lock.mon_owned?
      lock.synchronize do
        outer = Fiber[:vblank_building]
        Fiber[:vblank_building] = true
        yield
      ensure
        Fiber[:vblank_building] = outer
      end
    end

    # Refuses a build started on a thread that a build in this process started, while that build runs.
    def refuse_build_inside_build!
      raise BuildError, "A game was built on a thread that the build of another game started. A build waits for any other " \
                        "build to end, and the first build may be waiting for this thread. To fix this, build the game " \
                        "after setup ends, or on the same thread."
    end

    # What a game runs for +block+, its `VBlank.game` block, given its +settings+ (Settings): a block
    # that runs +block+'s setup as Ruby on the builder it is run on, compiling its per-frame code.
    def game_block(block, settings)
      return block if block.is_a?(GameBlock)

      refuse_block_with_no_file!(block)
      # A block made from a Symbol is one verb call: no code of its own to read, so it runs as is.
      return block if block.source_location.nil?

      ClassVariables.refuse_in_block_file!(block)
      GameBlock.made(block, settings, Set.new.freeze)
    end

    # The block to build the game with again from the start, once +block+ has been built on
    # +builder+ and finalized, or nil where the build is settled: its per-frame code wrote no place
    # it did not know was played from the start (Places). Nil for a builder that is not on
    # the compiler.
    def next_build(block, builder)
      return nil unless block.is_a?(GameBlock) && compiling?(builder)

      dropping_early_rooms_that_fail(block) do
        next_block_shaping_kept_program(block, builder) || without_unconfirmed_rooms(block, builder)
      end
    end

    # The block to read +block+ again with, without the early rooms that its settled reading on
    # +builder+ does not bear out, or nil where it bears out each one.
    def without_unconfirmed_rooms(block, builder)
      gone = block.early_rooms.unconfirmed(builder)
      block.without_early_rooms(gone) unless gone.empty?
    end

    # Runs the block, which reads +block+ or asks what that reading is. Where the reading has rooms
    # given early and stops, they may be why, so the game is read again without them
    # (GameBlock#without_early_rooms): an error that is the game's own is met there again.
    def dropping_early_rooms_that_fail(block)
      yield
    rescue StandardError
      raise unless block.is_a?(GameBlock) && block.early_rooms.any?

      block.without_early_rooms
    end

    # The block to read the game again with after the reading of +block+, for which
    # #build_onces_known gave +again+, or nil where that reading is kept. A reading that starts with
    # all an earlier one started with can only give what that one gave, and lead back here for ever,
    # so the build stops there.
    def next_reading(block, builder, again)
      following = again || next_build(block, builder) or return
      return following unless following.after_reading_of(block).read_already?

      raise IR::InvariantError, "the game would be read again as it was read before"
    end

    # #settle, for a build whose program may still be unshaped (Builder#shaping_put_off?). Where
    # the build is to be kept after all, or a check of #settle's refuses it, the program is shaped
    # and asked again: the checks read it, and only a shaped program is ever kept.
    def next_block_shaping_kept_program(block, builder)
      again = begin
        settle(block, builder)
      rescue Refused
        raise unless builder.shaping_put_off?
      end
      return again if again || !builder.shaping_put_off?

      builder.shape_program
      settle(block, builder)
    end

    def settle(block, builder)
      carried = builder.compiled_places.carried_past_unfit_walk
      return block.rebuilt_with(known: block.known | carried) if carried

      # Every routine is recorded by now, so every call that can come back is known.
      builder.refuse_drawn_moves_in_walks!
      builder.refuse_unplaceable_parts!
      builder.refuse_rooms_between_lines!
      builder.refuse_funcs_called_as_scenes!
      builder.compiled_places.share_unproven_reads(builder.program)
      touched = builder.compiled_places.handler_touched_known_fields(
        IR::UnneededCopies.names_outside_main_flow(builder.program)
      )
      return block.rebuilt_with(known: block.known | touched) unless touched.subset?(block.known)

      builder.note_setup_call_writes
      builder.refuse_names_written_before_calls!
      builder.nil_answers_found?
      written = found_by(builder, block.known) | builder.room_fields_learnt(block.known) | builder.room_sizes_learnt
      if Places.nothing_new?(written, block.known)
        # A game that puts a part back asked about a line that was not watched. Only the round that
        # watches it can place what the line gave.
        return block.rebuilt_with unless builder.part_locals_to_watch.empty?

        builder.compiled_places.refuse_changed_unreached!
        builder.refuse_changes_after_wait!
        builder.refuse_constant_arguments_now_played!
        builder.refuse_fixed_turn_numbers!
        builder.refuse_unplaced_parts!
        builder.refuse_scene_changes_outside!
        builder.compiled_places.refuse_unplaceable!
        builder.compiled_places.refuse_names_given_twice!
        builder.choices.refuse_writes_left_out!
        builder.array_pools.refuse_undecided!
        builder.refuse_starts_not_declared!
        builder.refuse_except_of_non_state!
        builder.var_copies.refuse_lost_changes!(builder.program)
        builder.var_copies.refuse_two_names!(builder.compiled_places)
        builder.refuse_changed_tables!
        builder.unmade_handles.refuse_tests_of_several!
        return nil
      end

      block.rebuilt_with(known: block.known | written)
    end

    # Does the build work out a call that is the same on every pass once, in Ruby, instead of
    # refusing it (Methods#kept_answer)? A test of the words a refusal prints sets
    # `Ractor.current[:ruby_compiler_keeping_calls]` to false, to see the refusal.
    def keeping_calls? = Ractor.current[:ruby_compiler_keeping_calls] != false

    # The name +kind+ was given when it was made, which a `def self.name` of the game's own does not
    # change. It is what a class is known by from one reading of a game to the next.
    def class_name(kind) = Module.instance_method(:name).bind_call(kind)

    # Builds +block+ by yielding, and gives the block to build the game with again from the start
    # where a once was found to be made as the game plays (Once::MadeAsPlayed), a making site's
    # objects to change after they are made (Making::ChangedAfterMade) or a class's to need a room
    # (Making::NeedsRoom), or where the build was refused before it knew every played place, or nil
    # where the build ran to its end. Starting again takes back whatever the build did before it was
    # stopped: what it declared went with the build it was declared in. The places that build found
    # played are carried on, since they are played in every build.
    def build_onces_known(block)
      dropping_early_rooms_that_fail(block) do
        again = block_to_read_again(block) { yield }
        refuse_mistakes_of_round!(block.builder) if again && block.is_a?(GameBlock)
        again
      end
    end

    # Stops a build that would read the game again, where the reading on +builder+ met a mistake
    # that no later reading can lift (Messages::WrittenMistake).
    def refuse_mistakes_of_round!(builder)
      return unless compiling?(builder)

      mistake = builder.written_mistake_error
      raise mistake if mistake
    end

    # Runs the block, one reading of +block+, and gives the block of the next (#build_onces_known).
    def block_to_read_again(block)
      yield
      kept = block.is_a?(GameBlock) && block.builder.kept_error
      raise kept if kept

      nil
    rescue StandardError => e
      # A build that does not know each played place yet reads one as setup left it, and may refuse, or hand
      # a verb, what no build that knows does. The last one is the one whose error stands. Any other error is
      # setup's own, or a fault here, and stands at once, but one that finishing the game raised for the lines
      # this build left out.
      builder = block.is_a?(GameBlock) ? block.builder : nil
      # Nor does a build that walked a once on in the wrong way (Places#carried_past_unfit_walk).
      carried = known_past_unfit_walk(block, builder) and return block.rebuilt_with(known: carried)
      raise unless builder && (e.is_a?(Refused) || builder.verb_error?(e) || builder.error_for_lines_left_out?(e))

      error = builder.kept_error || e

      builder.nil_answers_found?
      written = found_with_rooms(builder, block.known)
      raise error if Places.nothing_new?(written, block.known) && builder.part_locals_to_watch.empty?

      block.rebuilt_with(known: block.known | written)
    rescue Loops::ReadAgain => e
      carried = known_past_unfit_walk(block, e.builder) and return block.rebuilt_with(known: carried)

      e.builder.nil_answers_found?
      block.rebuilt_with(known: block.known | found_with_rooms(e.builder, block.known))
    rescue SelfCallingMethods::Found => e
      raise IR::InvariantError, "#{e.method_found.name} is known to call itself already" if block.known.include?(e.method_found)
      carried = known_past_unfit_walk(block, e.builder) and return block.rebuilt_with(known: carried)

      block.rebuilt_with(known: block.known | found_with_rooms(e.builder, block.known) | [e.method_found])
    rescue Once::MadeAsPlayed => e
      raise IR::InvariantError, "#{e.site.inspect} was made as the game plays already" if block.played_onces.include?(e.site)
      played_onces = block.played_onces.merge(e.site => e.note).freeze
      carried = known_past_unfit_walk(block, e.builder) and return block.rebuilt_with(known: carried, played_onces: played_onces)
      again = without_finding(block, e.builder) and return again

      block.rebuilt_with(known: block.known | found_with_rooms(e.builder, block.known), played_onces: played_onces)
    rescue Making::ChangedAfterMade => e
      raise IR::InvariantError, "#{e.sites.inspect} change after they are made already" if e.sites.all? { |site| block.changing_sites.include?(site) }
      carried = known_past_unfit_walk(block, e.builder) and return block.rebuilt_with(known: carried)
      again = without_finding(block, e.builder) and return again

      block.rebuilt_with(known: block.known | found_with_rooms(e.builder, block.known),
                        changing_sites: (block.changing_sites | e.sites).freeze)
    rescue Making::NeedsRoom => e
      name = RubyCompiler.class_name(e.kind)
      raise Refused, "An object of a class with no name, made as the game plays and kept past the pass, is not built yet." unless name
      raise IR::InvariantError, "#{name} has a room of many slots already" if block.room_classes.include?(name)
      carried = known_past_unfit_walk(block, e.builder) and return block.rebuilt_with(known: carried)
      again = without_finding(block, e.builder) and return again

      known = block.known | found_with_rooms(e.builder, block.known)
      # A part of the class was kept by value in a place the build found to be a choice, where it is the part itself.
      return block.rebuilt_with(known: known) if e.builder.choices.new_choice_of_part?(e.kind, block.known)

      block.rebuilt_with(known: known, room_classes: block.room_classes | [name])
    end

    # What the next build of +block+ knows where the one on +builder+ went on past a once walked in
    # the wrong way (Places#carried_past_unfit_walk), and nil where it did not. Nothing else that
    # build met stands: no refusal, and no finding of an object made or changed.
    def known_past_unfit_walk(block, builder)
      carried = compiling?(builder) && builder.compiled_places.carried_past_unfit_walk
      carried ? (block.known | carried).freeze : nil
    end

    # The block to build the game with again where the build on +builder+ stopped for a finding after it took a place for
    # another kind (Choices#note_stand_in), and found the place: the finding may not stand, and is left to the next build.
    def without_finding(block, builder)
      return nil unless builder.choices.stood_in?

      found = found_by(builder, block.known)
      Places.nothing_new?(found, block.known) ? nil : block.rebuilt_with(known: block.known | found)
    end

    # What a build on +builder+, which knew +known+, found for the next. One that stopped part way for a finding of its
    # own names none.
    def found_by(builder, known = nil)
      builder.array_pools.decide!
      builder.choices.decide!
      found = builder.choices.found
      return found unless known && Places.nothing_new?(found, known)
      # All that is left to find is what the build left to the next.
      return builder.compiled_places.written unless Places.nothing_new?(builder.compiled_places.written, known)

      builder.choices.decide_rooms!
      builder.choices.found
    end

    # What #found_by finds and the fields of the rooms the build made (PerFrameVerbs#room_fields_learnt), for a build that
    # stopped part way. Without them an Array of objects read before the line that makes their room is refused again by
    # every later build, whose room is no more known than this one's.
    def found_with_rooms(builder, known)
      found_by(builder, known) | builder.room_fields_learnt(known)
    end

    # Puts back the fields of the parts setup made that make-once `||=` lines set while +builder+
    # built the game (Places#note_once_field), as they were: Ruby sets them on the pass the line
    # first runs, and the next build runs the line again.
    def put_back_once_fields(builder)
      builder.compiled_places&.put_back_once_fields if compiling?(builder)
    end

    # Is +builder+ building a game on the compiler? A test's game blocks are built on the
    # compiler too (Testing::CompiledBlocks).
    def compiling?(builder) = builder.is_a?(PerFrameVerbs)

    # Stops a game that tested a value the game works out in the code above its loop, which runs as
    # Ruby. Ruby takes any object as true, so `if over == 1` there takes its first side whatever
    # `over` holds, and the test it made is left over. The game's walked code never leaves one.
    def refuse_game_value_tests_in_setup!(builder)
      return unless compiling?(builder) && !builder.pending_conditions.empty?

      where = builder.pending_conditions.filter_map(&:source).first
      written = builder.console_written_words(builder.pending_conditions)
      raise Refused, "#{where ? "#{Messages::AuthorSource.file_and_line(where)}: " : ""}A test on a value the game works out " \
                     "cannot run above the game loop. #{written}Ruby takes it as true, so the first side of the `if` " \
                     "would always be built. To fix this, move the test into the `game_loop` or a `scene`."
    end

    # The files of VBlank's own library written as game code: their verbs are walked where a game
    # calls them, as a pack's of the game's are, and never run while the game builds. Paths under
    # the library folder, without `.rb`.
    LIBRARY_GAME_FILES = %w[
      effects/packs/menu
      original/unpacking_progress
      original/packing/format
      original/packing/gba
      original/packing/genesis
      original/packing/m4a
      dsl/bounds
      dsl/pixel_bounds
      dsl/spotlight
      dsl/pass_job
      dsl/status_bar
      dsl/list_text
      dsl/canvas
      dsl/recolors
      dsl/sprite_handle
      dsl/sprite
      dsl/hardware_sprite
      dsl/background
      dsl/pool
      effects/packs/screen_shake
      effects/packs/pulse
      effects/packs/follow_camera
      effects/packs/screen_fade
      effects/packs/screen_pixelate
      effects/packs/iris
      effects/packs/redraw_on_change
      effects/packs/music_fade
    ].freeze
    LIBRARY_GAME_CODE = Ractor.make_shareable(
      LIBRARY_GAME_FILES.map { |name| "#{VBlank::LIBRARY_FOLDER}vblank/#{name}.rb" }
    )

    # The files of the library of which only some methods are game code, and which. The rest of such
    # a file builds nodes from the values it is given and runs as Ruby. Paths under the library
    # folder, without `.rb`, each with the names of its methods written as game code.
    LIBRARY_GAME_METHODS = {
      "builder/spotlights" => %i[work_out_half_width],
      "builder/sprites" => %i[write_picked_pose],
      "builder/collision" => %i[record_wall_change record_walls_brought_up build_tile_collision]
    }.freeze

    # The lines of each method of LIBRARY_GAME_METHODS, by the path of its file.
    LIBRARY_GAME_LINES = Ractor.make_shareable(
      LIBRARY_GAME_METHODS.to_h do |name, methods|
        path = "#{VBlank::LIBRARY_FOLDER}vblank/#{name}.rb"
        found = []
        walk = lambda do |node|
          found << (node.location.start_line..node.location.end_line) if node.is_a?(Prism::DefNode) && methods.include?(node.name)
          node.compact_child_nodes.each { |child| walk.call(child) }
        end
        walk.call(Prism.parse_file(path).value)
        [path, found.freeze]
      end
    )

    # Is +path+ a file of the library written as game code throughout (LIBRARY_GAME_CODE)? A file of
    # which only some methods are (LIBRARY_GAME_METHODS) is not: ask #library_game_line?.
    def library_game_code?(path) = LIBRARY_GAME_CODE.include?(path)

    # Is line +line+ of +path+ written as game code: in a file that is throughout, or in a method of
    # LIBRARY_GAME_METHODS?
    def library_game_line?(path, line)
      library_game_code?(path) || LIBRARY_GAME_LINES.fetch(path, []).any? { |lines| lines.cover?(line) }
    end

    # Is +node+, a tree of the file +path+, written as game code? A file is answered by its path
    # alone, and the node's line is looked up only for a file of which some methods are
    # (LIBRARY_GAME_METHODS).
    def library_walk_of?(path, node)
      return true if library_game_code?(path)

      lines = LIBRARY_GAME_LINES[path] or return false
      line = node.location.start_line
      lines.any? { |covered| covered.cover?(line) }
    end

    # Is +method+ written as game code, as a method of VBlank's own?
    def library_game_method?(method)
      path, line = method.source_location
      !path.nil? && library_game_line?(path, line)
    end

    SetupHandles.walk_in_setup(DSL::PassJob)
    SetupHandles.walk_in_setup(DSL::StatusBar)
    SetupHandles.walk_in_setup(DSL::Canvas)
    SetupHandles.walk_in_setup(DSL::SpriteHandle)
    SetupHandles.walk_in_setup(DSL::Sprite)
    SetupHandles.walk_in_setup(DSL::HardwareSprite)
    SetupHandles.walk_in_setup(DSL::Background)
    SetupHandles.walk_under_verbs(DSL::ListText)
    SetupHandles.walk_under_verbs(Builder::Spotlights.singleton_class, only: %i[work_out_half_width])

    # Refuses +block+, handed to +name+ in +builder+'s game, where it is the game's own and the game is on the compiler
    # (BlockTakers): run as plain Ruby, what the cartridge must do would be done once, while building.
    #
    # Given +fix+ (a sentence), the refusal says why a `list` cannot take the block and how to write the game, in place of
    # the general words.
    def refuse_game_block!(builder, name, block, fix: nil)
      return if block.nil? || !compiling?(builder) || block.is_a?(WalkedBlock) || records_itself?(block)
      # A verb of the library written as game code, called above the game's loop, runs as Ruby and
      # says so there.
      return if builder.outside_frame? && builder.respond_to?(name, true) && Calls.walked_library_method?(builder.method(name))
      # A block made from a Symbol (`each(&:remove)`) is one call on what the verb hands it.
      # It has no code of its own to run once, so it records what the call does.
      return if block.source_location.nil?

      file, line = block.source_location
      place = file ? "#{File.basename(file)}:#{line}" : Messages::AuthorSource.author_file_and_line
      raise Refused.not_built_yet(place, "A block given to `#{name}`") unless fix

      raise Refused.at(place, "A block given to `#{name}`", why: "A `list` reads this block one time, while the game builds, to find which way to sort. It does not run the block as the game plays.", fix: fix)
    end

    # Refuses +name+ called with no block in +builder+'s game, where the game is on the compiler.
    # Ruby answers an Enumerator, which a console cannot keep.
    def refuse_missing_block!(builder, name)
      return unless compiling?(builder)

      raise Refused.at(Messages::AuthorSource.author_file_and_line, "`#{name}` with no block",
                       why: "Ruby gives an Enumerator for that, which the console cannot keep.",
                       fix: "To fix this, give `#{name}` a block that does the work for each thing.")
    end

    # Is +block+ VBlank's own? The library records its game code by hand, except in the files it
    # writes as game code (LIBRARY_GAME_FILES), whose blocks are walked as a game's are.
    def library_block?(block)
      file, line = block.source_location
      file.to_s.start_with?(VBlank::LIBRARY_FOLDER) && !library_game_line?(file, line)
    end

    # Does +block+ record its game code itself when it runs, as VBlank's own does? A verb runs it as
    # it is.
    def records_itself?(block) = library_block?(block)

    # The folder of the game files +formats+ are in, whose constants an unpacking on a bare builder may use: the folder
    # the game's own file is in, for a game that keeps its files together.
    def compiled_formats_folder(formats)
      format = formats.find { |each| compiled_game_format?(each) }
      File.dirname(format.singleton_class.instance_method(:routine).source_location.first)
    end

    # Is +format+'s routine written in a file of a game, not one of VBlank's own or a gem's?
    def compiled_game_format?(format)
      path = format.singleton_class.instance_method(:routine).source_location&.first
      !path.nil? && GameFiles.game_file?(path)
    end

    # Is +method+, a format's routine (Original::Packing::Format), walked from its tree in an
    # unpacking on the compiler? A format of VBlank's own written as game code (LIBRARY_GAME_FILES)
    # is walked, since run as Ruby its tests on what the game works out would all read as true.
    def walked_format_routine?(method)
      path = method.source_location&.first
      return false if path.nil?
      return library_game_method?(method) if path.start_with?(VBlank::LIBRARY_FOLDER)

      true
    end

    # The words a game with no file is refused in.
    NO_FILE_MESSAGE = "This game has no file, so VBlank cannot read it. To fix this, save it in a " \
                      "`.rb` file and run that file."

    # Does +path+, where Ruby says a block was written, name no file: standard input, `ruby -e` or `eval`?
    def no_file?(path) = ["-", "-e"].include?(path) || path.start_with?("(eval")

    # A game read from standard input, given with `ruby -e` or made by `eval` has no file whose tree
    # the compiler can read.
    def refuse_block_with_no_file!(block)
      path = block.source_location&.first
      return unless path && no_file?(path)

      raise Refused, NO_FILE_MESSAGE
    end
  end
end
