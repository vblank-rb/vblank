# frozen_string_literal: true

module VBlank
  module Cartridge
    # A game's block, run — the one place a DSL block becomes a program.
    #
    # Running a block is four steps in a fixed order: make a {Builder}, evaluate the block
    # on it, finalize (which is also what emits every deferred function body), and take the
    # tree. Two callers need all four — {VBlank.build}, on its way to a cartridge, and
    # {Game#program}, which hands a test the tree the reference interpreter runs — and
    # written out twice the two copies drifted. `debug_halt` throws to stop the block where
    # it stands, and only one copy caught it, so a game with a `debug_halt` in it built a
    # cartridge quite happily and then raised the moment anything asked for its tree.
    #
    # It also carries what the run learned that is not in the tree. A few facts about a
    # program have nowhere to live in the tree — Conditions built and never branched on, the
    # frame syncs the game loop already covered, the software sprites (whose layer lives on
    # the handle) — and the guardrails need them. Reaching for those meant reaching into the
    # Builder, which is why the class a person learns the DSL from was also the build
    # pipeline's own surface. They come from here now, so the verb surface stays a verb
    # surface.
    class EvaluatedGame
      # Making one runs the block. There is no way to hold one that has not run yet, which is
      # what stops the four steps drifting apart again: a caller cannot do three of them.
      #
      # +progress+ is what the build says it is doing while it does it, and it is carried into
      # the Builder so that anything running inside the game's own block — the game itself, an
      # effect pack's verb — can say what it is doing too. The default says nothing, which is
      # the right answer for anything that is not a person waiting at a terminal.
      #
      # +settings+ is what this one build was told, which the game reads with `setting`.
      #
      # +options+ is how the game is built (see {Options}).
      #
      # +screen_as_asked+ gives the game the screen size it asks for (Builder#initialize).
      #
      # The block runs in a build session of its own (Builder::Session.building), closed when the
      # build ends, however it ends: a part made after it finds no game being built.
      def initialize(block, options: Options.new, progress: Messages::Progress.silent, settings: {}, screen_as_asked: false)
        make = -> { Builder.new(options: options, progress: progress, settings: settings, screen_as_asked: screen_as_asked) }
        @read_again = ->(again) { EvaluatedGame.new(again, options: options, progress: progress, settings: settings, screen_as_asked: screen_as_asked) }
        @smaller_build = !options.features_built.nil? || !options.starts.empty? || !settings.empty?
        # A game on the plain Ruby compiler is built again from the start while a build finds a
        # place its per-frame code writes that the build did not know of (RubyCompiler.next_build),
        # or a once the game makes as it plays (RubyCompiler.build_onces_known). A game on today's
        # front end is built once.
        @readings = 0
        game_folder = block.game_folder if block.is_a?(RubyCompiler::GameBlock)
        Original::RoutineBuild.keeping_packs_for_one_build do
          RubyCompiler.serializing_build(block) do
            seed = known_seed(block, options, settings, screen_as_asked)
            RubyCompiler::BuildPlace.reporting(progress, game_folder) { build_game(block, make, seed) }
          end
        end
        # Nothing changes the tree after this, so every pass that reads it can read an index
        # rather than walking it again (see IR::Node#mark_written!).
        @program = @builder.program.mark_written!
      end

      # The seed of the game +block+ is (RubyCompiler::KnownSeed), or nil. A block that knows places
      # already, as one built again to keep less in work memory does, has none: a seed's places
      # would take the place of its own.
      private def known_seed(block, options, settings, screen_as_asked)
        return unless block.is_a?(RubyCompiler::GameBlock) && block.known.empty?
        return unless RubyCompiler::KnownSeed.enabled?

        RubyCompiler::KnownSeed.new(block, options, [settings, screen_as_asked])
      end

      # Builds +block+: in one round where the game is unchanged since +seed+ kept its last round,
      # and else from the places it kept or from nothing, in as many rounds as it takes.
      private def build_game(block, make, seed)
        kept = seed&.read
        last_round = seed&.read_last_round
        unchanged = seed && seed.unchanged?(last_round) && kept_round_settles?(block, make, seed, last_round)
        build_in_rounds(block, make, seed, kept) unless unchanged
        @block.take_back_constants! if @block.is_a?(RubyCompiler::GameBlock)
      ensure
        @block.release_builder if @block.is_a?(RubyCompiler::GameBlock)
      end

      # Builds +block+ from the places of +kept+ where this build may start from those of a game
      # since edited, and else from nothing, and keeps what it settled on.
      private def build_in_rounds(block, make, seed, kept)
        outcome = if kept.nil? then :none
                  elsif !seed.edited_start_allowed? then :not_allowed
                  elsif !kept.worth_trying? then :left_alone
                  else seeded_round_settles?(block, make, kept) ? :accepted : :rejected
                  end
        say_seed_not_tried(outcome) if seed
        if outcome == :accepted
          seed.note_accepted(kept)
          seed.note_edited_start
          run_rounds(@first_try, make) if @first_try
        else
          written = false
          run_rounds(block, make) do |settled, last, earlier_seconds|
            next if seed.nil?

            unneeded = RubyCompiler::KnownSeed.unfound_in(@builder, settled.known)
            seed.write(settled, kept, outcome, unneeded: unneeded) unless written
            written = true
            next unless last

            seed.write_last_round(settled, @builder.program, unneeded: unneeded, saved_seconds: earlier_seconds)
          end
        end
      end

      # Builds the last round of an unchanged game, as +settled+ (RubyCompiler::KnownSeed::Settled)
      # kept it, and tells whether it is the game's build. Where it is not, the game is built as one
      # that changed.
      private def kept_round_settles?(block, make, seed, settled)
        block.note_outside
        start = rebuilt_from(block, settled.start)
        if settled.stops_kept
          start.trying(rebuilt_from(block, settled.stops_kept), settled.tried.to_set)
        end
        @block = start
        again = RubyCompiler.build_onces_known(start) { run_block(start, make) }
        return reject_seed(start, "a once or a changing object needed another round") if again

        learnt = RubyCompiler.next_build(start, @builder)
        unneeded = RubyCompiler::KnownSeed.unfound_in(@builder, start.known) - settled.unneeded
        unless learnt.nil? && unneeded.empty?
          added = learnt ? (learnt.known - start.known).size : 0
          return reject_seed(start, "#{added} places added, #{unneeded.size} not needed")
        end

        unless seed.same_program?(settled, @builder.program)
          return reject_seed(start, "the game it made is not the game kept: something the record does not see changed")
        end

        VBlank.logger.info("known seed") { "used: the game is unchanged, one round" }
        true
      rescue StandardError => e
        reject_seed(start, "the round stopped with #{e.class}")
      end

      private def rebuilt_from(block, start)
        block.rebuilt_with(known: start.known.to_set.freeze, room_classes: start.room_classes.to_set.freeze,
                           watched_locals: start.watched_locals.to_set.freeze)
      end

      # Builds +block+ once knowing the places of +kept+ (RubyCompiler::KnownSeed), and tells whether that round is the
      # game's build: it found nothing new, and wrote every place the seed holds. Where it is not, or the round stops
      # for any reason, the game is built from the start as without a seed.
      private def seeded_round_settles?(block, make, kept)
        # What the game keeps outside its build is noted before the seeded round changes it, so a build that
        # starts again puts it back as after any earlier round.
        block.note_outside
        seeded = rebuilt_from(block, kept)
        @block = seeded
        again = RubyCompiler.build_onces_known(seeded) { run_block(seeded, make) }
        return reject_seed(seeded, "a once or a changing object needed another round") if again

        learnt = RubyCompiler.next_build(seeded, @builder)
        unneeded = RubyCompiler::KnownSeed.unfound_in(@builder, seeded.known) - kept.unneeded
        if (learnt.nil? || first_try?(learnt, seeded)) && unneeded.empty?
          VBlank.logger.info("known seed") { "used: #{seeded.known.size} places, one round" }
          @first_try = learnt
          return true
        end

        added = learnt ? (learnt.known - seeded.known).size : 0
        reject_seed(seeded, "#{added} places added, #{unneeded.size} not needed")
      rescue StandardError => e
        reject_seed(seeded, "the round stopped with #{e.class}")
      end

      # Says the seed was not used and lets go of the seeded round's builder, taking off the game's
      # objects what the round kept on them (RubyCompiler::KeptCalls). Gives false.
      private def reject_seed(seeded, why)
        seeded&.release_builder if seeded.is_a?(RubyCompiler::GameBlock)
        say_seed_rejected(why)
      end

      # Says, at the info level, why no seed was tried, where none was.
      private def say_seed_not_tried(outcome)
        case outcome
        when :none then VBlank.logger.info("known seed") { "miss: none is kept for this game and console" }
        when :left_alone then VBlank.logger.info("known seed") { "left alone: it did not fit the builds before" }
        when :not_allowed
          VBlank.logger.info("known seed") { "not used: this build starts from nothing" }
        end
      end

      # Says, at the info level, that a kept seed was not used, and why. Gives false.
      private def say_seed_rejected(why)
        VBlank.logger.info("known seed") { "rejected: #{why}" }
        false
      end

      # Builds +block+ from the start until a round settles, and yields each round that settled with
      # whether it is the last and the CPU seconds the rounds before it took: the last one, and
      # before it the one whose reads past an Array's end are tried as nil next.
      private def run_rounds(block, make)
        earlier_seconds = 0
        while block
          round = @block = block
          began = RubyCompiler::KnownSeed.cpu_seconds
          again = RubyCompiler.build_onces_known(round) { run_block(round, make) }
          block = RubyCompiler.next_reading(round, @builder, again)
          yield round, block.nil?, earlier_seconds if block_given? && (block.nil? || first_try?(block, round))
          earlier_seconds += RubyCompiler::KnownSeed.cpu_seconds - began
          round.release_builder if round.is_a?(RubyCompiler::GameBlock)
        end
      end

      # Is +block+, the next round, the first to try reads past an Array's end as nil, after +round+
      # settled? What +round+ knew is what is kept for the next build: a try depends on nothing
      # else, and what a try learns is not checked as a seed's places are.
      private def first_try?(block, round)
        block.is_a?(RubyCompiler::GameBlock) && block.stops_kept.equal?(round)
      end

      private def run_block(block, make)
        RubyCompiler::BuildPlace.note_reading(@readings += 1)
        Builder::Session.building(make) do |builder|
          @builder = builder
          @builder.allow_unshaped_program!
          # `debug_halt` throws rather than returns, because it stops the game's block where it
          # stands and there is no other way out of somebody else's code. Catching it here is
          # what makes a truncated build a build like any other: everything above the call is
          # in the tree, everything below it never happened, and the tree that comes back is a
          # real (short) program rather than an exception.
          catch(:debug_halt) { @builder.instance_eval(&block) }
          RubyCompiler.refuse_game_value_tests_in_setup!(@builder)
          # ...and a setting the block never reached may simply be below the halt.
          @builder.check_settings_were_asked! unless @builder.debug_halted?
          # Finalizing the tree is also what paces it: `game_loop` runs once per frame and the
          # builder writes that wait itself, so nothing downstream has to think about it.
          @builder.finalize_program
        ensure
          RubyCompiler.put_back_once_fields(builder)
        end
      end

      # The game built to keep less in work memory, or nil where nothing is left to give up. This
      # block knows what the game writes, so one round builds each.
      #
      # - One routine for several copies of a method's (IR::CopiedRoutines) keeps the numbers it is
      #   handed, so first each copy is kept apart.
      # - A local given an item that may be nil keeps whether it is, so then every read past the end
      #   of an Array stops the game, but one the game asks about.
      def with_less_in_work_memory
        if @builder.copied_routines_merged?
          @read_again.call(@block.without_shortcut(:copied_routines_merged)).kept_smaller_by("the copies of each routine kept apart")
        elsif @block.is_a?(RubyCompiler::GameBlock) && @block.tried_nil_answers?
          @read_again.call(@block.stopping_again([])).kept_smaller_by("each read past the end of an Array stopping the game")
        end
      end

      # What this build gave up to keep less in work memory, in words, or nil.
      attr_reader :smaller_by

      def kept_smaller_by(words)
        @smaller_by = words
        self
      end

      # The op-tree the block built: what a backend lowers and what the reference
      # interpreter runs.
      attr_reader :program

      # The game's block as the last round of its build ran it, one that knows every place the game
      # writes, so a builder can run it once and have the whole game (Testing::CompiledBlocks). The
      # block it was given, where the game is not on the compiler.
      def settled_block = @block

      # The game's data pack (DSL::DataPack), or nil for a game with none.
      def declared_data_pack = @builder.declared_data_pack

      # What the game gave for its shell's first screen, or nil (Builder::ShellScreens#declared_shell_screen).
      def declared_shell_screen = @builder.declared_shell_screen

      # The data pack file the build made from the copy, or nil (Builder::DataPacks#made_data_pack_file).
      def made_data_pack_file = @builder.made_data_pack_file

      # Where the game keeps the value of each of its author's names (Builder#named_state_table).
      def named_state_table = @builder.named_state_table

      # The game's fonts made of its own pictures (Builder#declared_picture_fonts).
      def declared_picture_fonts = @builder.declared_picture_fonts

      # The fonts the game wrote words with (Builder#used_font_names).
      def used_font_names = @builder.used_font_names

      def declared_sprite_objects = @builder.declared_sprite_objects

      # Did the block stop early at a `debug_halt`? A truncated tree is deliberate, so the
      # guardrails and the ROM validation are skipped for one — they would report on a
      # program the author already knows is half a program.
      def debug_halted? = @builder.debug_halted?

      # The checks a build makes of this game, told what the run learned: the default ones, the game's packs' own, and
      # those that ask what is not in the tree, and the cartridge's own where +cartridge+ is true. VBlank.build runs them, and this library's own tests of game code.
      def checks(cartridge: false)
        facts = IR::Guardrails::BuildFacts.new(variables_with_no_var_line: variables_with_no_var_line,
                                               hidden_variable_notes: hidden_variable_notes,
                                               collections_from_arrays: collections_from_arrays,
                                               arrays_made_each_pass: @builder.arrays_made_each_pass)
        told_checks = IR::Guardrails.program_checks_for_build(cartridge: cartridge).map { |check| check.respond_to?(:told_of) ? check.told_of(facts) : check }
        told_checks + game_pack_checks +
          [IR::Guardrails::Checks::OrphanedCondition.new(unused_conditions, tests_thrown_away),
           IR::Guardrails::Checks::OrphanedExpression.new(expressions),
           IR::Guardrails::Checks::DroppedFrameSync.new(dropped_syncs, @builder.dropped_handler_syncs),
           IR::Guardrails::Checks::SyncInEveryPassFunc.new(@builder.waits_every_pass),
           IR::Guardrails::Checks::HandedNameWritten.new(handed_name_writes),
           IR::Guardrails::Checks::HiddenGameMethod.new(hidden_game_methods),
           IR::Guardrails::Checks::PressKeptFromSettingUp.new(kept_buttons),
           IR::Guardrails::Checks::OnceMadeAsPlayed.new(onces_made_as_played),
           IR::Guardrails::Checks::ObjectRoomGuessed.new(guessed_object_rooms),
           IR::Guardrails::Checks::ArrayRoomGuessed.new(guessed_array_rooms),
           IR::Guardrails::Checks::DrawnThingInNoArray.new(undrawn_things),
           IR::Guardrails::Checks::NoColourInField.new(colours_no_field_can_draw),
           IR::Guardrails::Checks::NameNoVerbTakes.new(names_no_verb_takes),
           IR::Guardrails::Checks::PlayedTextLarge.new(large_played_texts),
           IR::Guardrails::Checks::OutsideDataCopied.new(copied_outside_data),
           IR::Guardrails::Checks::ChangingNumberHandedOn.new(changing_numbers_handed_on),
           IR::Guardrails::Checks::WordsMadeFromChangedName.new(words_made_from_changed_names),
           IR::Guardrails::Checks::LayerHoldsNothing.new(sprites),
           IR::Guardrails::Checks::StackNotHonored.new(sprites)]
      end

      # The methods the game's files write at their top that one of VBlank's hides.
      def hidden_game_methods
        return [] unless RubyCompiler.compiling?(@builder) && @block.setup

        RubyCompiler::GameFiles.hidden_methods(@builder.singleton_class, @block.setup.source_location.first)
      end

      # Conditions built but never used — each one almost always handed to a native Ruby
      # `if`, which is truthy for a Condition, so the body ran unconditionally and the
      # comparison was silently ignored.
      def unused_conditions = @builder.pending_conditions

      # Tests the game's walked code made on a line of its own, and dropped.
      def tests_thrown_away = @builder.tests_thrown_away

      # Every expression the block worked out. The ones whose node never joined the tree
      # were built and thrown away — see the orphaned-expression guardrail.
      def expressions = @builder.expressions

      # How many `wait_vblank` calls the game loop already covered.
      def dropped_syncs = @builder.dropped_syncs

      def handed_name_writes = @builder.handed_name_writes

      # The Structs drawn as sprites that the game makes things of and does not draw
      # (RubyCompiler::UndrawnThing). None for a smaller build than the whole game, which may leave
      # out what draws them.
      def undrawn_things = RubyCompiler.compiling?(@builder) && !@smaller_build ? @builder.undrawn_things : []

      # The onces of a game on the plain Ruby compiler that run as the game plays, each a
      # RubyCompiler::Once::Note, and none for a builder that is not on the compiler.
      def onces_made_as_played = RubyCompiler.compiling?(@builder) ? @builder.played_once_notes : []

      # The rooms of objects of a game on the plain Ruby compiler whose size the game did not set
      # (RubyCompiler::ObjectRoom), and none for a builder that is not on the compiler.
      def guessed_object_rooms = RubyCompiler.compiling?(@builder) ? @builder.guessed_object_rooms : []

      # The Arrays of a game on the plain Ruby compiler that it adds to and gave no room
      # (RubyCompiler::ArrayRoom), and none for a builder that is not on the compiler.
      def guessed_array_rooms = RubyCompiler.compiling?(@builder) ? @builder.guessed_array_rooms : []
      def colours_no_field_can_draw = RubyCompiler.compiling?(@builder) ? @builder.colours_fields_cannot_draw : []
      def names_no_verb_takes = RubyCompiler.compiling?(@builder) ? @builder.names_verbs_cannot_take : []

      # The texts of a game on the plain Ruby compiler that can be long (RubyCompiler::TextRoom),
      # and none for a builder that is not on the compiler.
      def large_played_texts = RubyCompiler.compiling?(@builder) ? @builder.large_played_texts : []

      # The lines of setup that hand on a number the game changes later
      # (RubyCompiler::ChangingNumbers), and none for a builder that is not on the compiler.
      def changing_numbers_handed_on = RubyCompiler.compiling?(@builder) ? @builder.changing_numbers_handed_on : []

      # The lines of setup whose words were made from a name the game changes
      # (RubyCompiler::ReadingVerbs::SetupWordTests), and none for a builder that is not on the
      # compiler.
      def words_made_from_changed_names = RubyCompiler.compiling?(@builder) ? @builder.words_made_from_changed_names : []

      # The big data a game on the plain Ruby compiler keeps outside it that each build copies
      # (RubyCompiler::OutsideState#copied_data), and none for a builder that is not on the
      # compiler.
      def copied_outside_data = @block.is_a?(RubyCompiler::GameBlock) ? @block.outside.copied_data : []

      # The lines outside game code that keep a button for game code to read.
      def kept_buttons = @builder.kept_buttons

      # The variables normal Ruby needed that nobody declared (see Diagnostics::HiddenVariables).
      def hidden_variable_notes = @builder.hidden_variable_notes

      # The game variables kept in instance variables (see Diagnostics::InstanceVariableNumbers).
      def instance_variable_numbers = @builder.part_variables.notes

      def variables_with_no_var_line = @builder.variables_with_no_var_line

      # Each list or pool a plain Ruby Array made, with the local the game wrote (IR::Guardrails::BuildFacts).
      def collections_from_arrays = @builder.collections_from_arrays

      # The software sprites, in the order they were declared — which on a bitmap screen is
      # the order they are painted in.
      def sprites = @builder.sprites

      # Function names `dump_func` queued, to disassemble out of the lowered ROM.
      def dump_requests = @builder.dump_requests

      # The checks the game's own effect packs brought (see Builder#uses), for this build alone.
      def game_pack_checks = @builder.game_pack_checks
    end
  end
end
