# frozen_string_literal: true

require "digest"
require "tmpdir" # here and not where it is used: see the note at the top of the verifier

module VBlank
  module Playthroughs
    # A game driven with nobody at the controls, from a script that sets out what to press.
    #
    #   walk = VBlank.playthrough "walk to the signpost" do
    #     wait frames: 10
    #     press :start
    #     hold :right, frames: 40
    #     moment :at_the_signpost
    #   end
    #
    #   played = walk.play(cartridge) { |moment, game| ... }
    #   played.frames    # how many frames went by
    #   played.moments   # { at_the_signpost: 52 }
    #
    # What it is for. A game can otherwise only be played by a person, or poked for a few
    # frames by a test that writes out which buttons are down on which frame. This is the
    # whole idea those pieces were missing: say what to do the way a person would say it, and
    # get the same five minutes of play every time.
    #
    # A script counts frames. A frame is one picture the console shows, a sixtieth of a second,
    # and the console looks at its buttons on every one — so "down for forty frames" is an
    # exact thing to say, and the same on every machine.
    #
    # What a frame is not is a trip round the game's own loop. A game that fits its work into a
    # frame goes round once for each, and then a button down for forty frames is seen forty
    # times. One that does not fit takes two frames a trip, or three, and sees it fewer.
    #
    # ...OR it watches the game. Counting is exact and brittle: the day a screen takes a frame
    # longer to come up, every step after it is a frame out. So a step can instead wait until
    # something is true of the game, and the script carries on from the frame it first is.
    #
    # Frames are counted from 1. Frame 1 is the first one the playthrough plays, and a moment
    # is the frame that had just been played when the script named it.
    #
    # It plays in the emulator, on a cartridge the build made or on a cartridge file — which
    # is how a cartridge the framework did not build is played. Without the emulator it stops
    # where the cartridge is opened, with what to install.
    class Playthrough
      # What playing one gave back. +frames+ is how many were played, +moments+ the frame each
      # named moment fell on, and +game+ the cartridge as the last frame left it — the same
      # reader a test of a running cartridge uses, so anything can be asked of it. +tape+ is
      # the presses that were made, written down (see Tape). +pictures+ is the screen at each
      # named moment: every pixel's colour, a row at a time from the top, which is how
      # Graphics::PNG takes one. +picture_files+ is where each of those was written as a PNG,
      # by moment — nothing at all unless the playing was asked to write them. +save+ is the
      # cartridge's save memory as the last frame left it (an IR::SaveImage), to write to a
      # file or to start another playing from; nil for a cartridge that has none.
      Played = Data.define(:frames, :moments, :game, :tape, :pictures, :picture_files, :save)

      attr_reader :name

      # +script+ is the block of steps. It is read here, once, so a mistake in it is reported
      # where the playthrough is declared and not part way through playing it.
      #
      # Each playing reads it again (#steps_for_playing). A steer or a wait is a block, and a
      # script can keep a count beside it (`walked = 0; steer("walk") { walked += 1; ... }`):
      # steps read once would share that count between playings, and a playthrough played a
      # second time (a comparison plays its first lead-in twice, once to learn the presses and
      # once beside the other cartridge) would find its count already run out. Read again, every
      # playing starts with the script as written. What a script reaches outside its block is
      # its own to start again.
      def initialize(name, &script)
        raise ArgumentError, %(VBlank.playthrough needs a block of steps: VBlank.playthrough("NAME") { ... }) unless script

        @name = name
        @script = script
        @steps = steps_for_playing
      end

      private def steps_for_playing = Script.new(@name).tap { |steps| steps.instance_eval(&@script) }.steps.freeze

      # What a snapshot of a console that played this script as its lead-in is kept under
      # (SnapshotCache): a digest of the steps, which on the same cartridge press the same buttons on the
      # same frames every time. A step with a block (`wait_until`, `hold_until`, `steer`) is kept under
      # the digest of the whole file the block is written in, and the line it starts on, so editing the
      # block or the file beside it makes a new snapshot.
      #
      # That is as far as it can see. A block that calls a method, or reads a constant, from another
      # file is not seen to change when that file does; `NO_SNAPSHOT_CACHE=1` plays the lead-in again to
      # check a run against. Nil where a step cannot be kept under anything (a block written where there
      # is no file to read, or a step holding an object that has no stable text): such a lead-in is played
      # every time and no snapshot is kept of it.
      def snapshot_fingerprint
        parts = @steps.map { |step| step_fingerprint(step) }
        parts.include?(nil) ? nil : Digest::SHA256.hexdigest(parts.inspect)
      end

      private def step_fingerprint(step)
        case step
        when Watch then block_fingerprint(step.condition)&.then { |block| [:watch, step.buttons, step.words, step.within, block] }
        when Steer then block_fingerprint(step.chooser)&.then { |block| [:steer, step.words, step.within, block] }
        else
          text = step.inspect
          text.match?(/0x\h{6,}/) ? nil : text
        end
      end

      private def block_fingerprint(block)
        file, line = block.source_location
        return nil unless file && File.file?(file)

        [Digest::SHA256.hexdigest(File.read(file)), line]
      end
      # Play the script on +cartridge+, from power-on unless it is given a save to hold or a
      # lead-in to play first. At each named moment the block is
      # handed the moment's name and the running cartridge, so the game can be asked about
      # exactly there. +save+ is what the cartridge's save memory holds when the console is
      # switched on; left out, it is a cartridge nobody has played. +pictures_in+ is a folder
      # to write the screen at each moment into, as a PNG named for the moment; left out, no
      # file is written.
      #
      # +lead_in+ is another playthrough, played on the cartridge first and not counted:
      # see `power_on_and_lead_in`.
      #
      # +on+ is the way to run the game (a word of LoweredGame.ways; the emulator unless set), and
      # +window+ a device to show it on at the console's frame rate (see WindowStepper).
      #
      # +in_passes+ makes every count in the script a count of passes of the game loop, or of a
      # variable of the game named here, in place of frames (see PassStepper).
      #
      # +count_passes+ asks the Advance's cartridge to count its passes for `game.passes` where the
      # playing would not (see Playthrough.counts_passes?). Every other way counts them anyway.
      #
      # +progress+ (a Messages::Progress) is told how far the playing has got as it goes: a phase
      # from the start and one on from each moment, and the frame each has reached.
      #
      # +cartridge+ can also be the game itself (what `VBlank.game` gives back), for a way that runs
      # the game itself: it is checked as a build checks it and played, and no cartridge is made (see
      # UnbuiltGame.of, which checks it once for many playings).
      #
      # +seed+ is added to the game's random numbers once the game has set itself up (see SEEDED_WAYS),
      # so one build plays as many runs of the random numbers as there are seeds. Nil adds nothing.
      #
      # +on_crowded_row+ is called with the words for each crowd of sprites the console cannot draw,
      # once each, on a way that tells of them (LoweredGame#tell_crowded_rows).
      def play(cartridge, save: nil, lead_in: nil, pictures_in: nil, on: nil, window: nil, in_passes: nil,
               count_passes: false, seed: nil, progress: Messages::Progress.silent, on_crowded_row: nil, &at_each_moment)
        Playing.play(@name, steps_for_playing, cartridge, save: save, lead_in: lead_in, pictures_in: pictures_in, on: on, window: window,
                                               in_passes: in_passes, count_passes: count_passes, seed: seed, progress: progress,
                                               on_crowded_row: on_crowded_row, &at_each_moment)
      end

      # The ways a playing can be given a seed of its own: the interpreter, and the game as C, with its
      # picture or its rules alone. Each adds the seed to the game's random numbers at the end of the
      # game's first pass, the one it sets itself up in, as every machine of a match adds the match's
      # seed (Reference#play_as_match), so a game that chose `seed 7` keeps its choice and each seed is
      # another run from there. A cartridge's random numbers start where its build put them: a seed of
      # the playing's own would have to change its bytes, or every cartridge would be built for it.
      # The game as JavaScript or as Ruby is not handed one yet.
      SEEDED_WAYS = %w[interpreter native logic].freeze

      # A seed is a whole number the console's numbers hold, given to a way that takes one.
      def self.refuse_unusable_seed!(seed, on, match: nil)
        return if seed.nil?

        unless seed.is_a?(Integer) && seed.between?(IR::Int32::MIN, IR::Int32::MAX)
          raise ArgumentError, "`seed:` was #{seed.inspect}. It must be a whole number that fits in 32 bits, " \
                               "like `seed: 4`."
        end
        if match
          raise ArgumentError, "This tape is of a match, which has a seed of its own. To fix this, leave out `seed:`."
        end
        return if SEEDED_WAYS.include?(on)

        raise ArgumentError, "This playing starts the random numbers at seed #{seed}. #{on ? "The #{on} way" : 'The emulator'} " \
                             "cannot add a seed to the game's random numbers. The ways that can are " \
                             "#{SEEDED_WAYS.join(', ')}: play there, with `on: \"logic\"` or `--on logic`. To play " \
                             "the seed on a cartridge, build the cartridge with that seed."
      end

      # The game itself handed over in place of a cartridge (a Cartridge::Game), for a way that runs the
      # game itself: checked and not built (UnbuiltGame.of). Anything else is passed on as it is. The
      # emulator plays a cartridge's bytes, so a game is built for it first, by its author.
      def self.unbuilt_if_game(given, on, progress)
        return given unless given.is_a?(Cartridge::Game)

        if on.nil? || on == LoweredGame::EMULATOR
          raise ArgumentError, "This is a game, not a cartridge, and the emulator plays a cartridge. To fix this, " \
                               "build the cartridge (`game.build_rom`) and play that, or play the game another way " \
                               "(`on: \"logic\"`)."
        end
        UnbuiltGame.of(given, progress: progress)
      end

      # Play this script on +game+, a console that is already running, as the lead-in to
      # something else: the presses are made and the frames go by, and no tape is kept of
      # them. A moment it names is nobody's to ask for, and a wait in it that never ends
      # gives up as any wait does, saying it was this script's.
      #
      # It is played by a playing that has no cartridge to say a tape was recorded on: it is
      # here for its hands on the console. +stepper+ plays its frames (a WindowStepper, for a
      # window). What comes back is the buttons it held on each frame, as the console reads
      # them, for a comparison whose other cartridge plays on past its own lead-in (see
      # Comparison::LinedUp#start_after_lead_ins!).
      def play_as_lead_in(game, stepper: game)
        playing = Playing.new(@name, nil, game, nil, stepper: stepper, save: nil, folder: nil)
        steps_for_playing.each { |step| step.play(playing) }
        playing.keys_by_frame
      end

      # Play the script on +first+ to learn its presses, then play +first+ and +second+ side
      # by side on those presses, comparing the two pictures after every frame. +settings+ set
      # how alike they have to be, and which stretches of the playthrough are not looked at
      # (see Comparison). They are read before the script is played, so one that makes no
      # sense does not cost a playing to find — a stretch that names a moment included,
      # since a script names its moments where it is declared.
      #
      # Or, asked for `same: :script`, play the script on each of the two by itself and
      # compare them at each named moment.
      def compare(first, second, **settings) = Comparison.new(first, second, moment_names, **settings).run_playthrough(self)

      # Write one picture of one frame on two cartridges at +path+: their two screens on
      # that frame side by side, with the difference between them. The script is played on
      # +first+ to learn its presses, as it is for a comparison, and both are then played on
      # those as far as the frame (see Comparison::PictureRequest). +at+ is the frame, by
      # its number or by the name of a moment, and +difference+ whether the picture marks
      # where the two differ. +settings+ are the ones of a comparison that a picture has a
      # use for (see Comparison::PICTURE_SETTINGS). The path is handed back.
      def write_side_by_side_picture(first, second, path, at: nil, difference: true, **settings)
        request = Comparison::PictureRequest.new(path, at: at, difference: difference)
        Comparison.for_picture(first, second, moment_names, **settings).write_picture_of_playthrough(self, request)
      end

      # The names of the moments the script declares, in the order it declares them.
      def moment_names = @steps.flat_map(&:names)

      # Whether the script has a step that steers.
      def steers? = @steps.any?(Steer)

      # Whether a playing on the Advance's cartridge counts its passes, for `game.passes`: where the
      # playing is counted in them (+in_passes+ true), where it steers (+steps+, or +lead_in+'s), since
      # a steering block is how a bot decides once a pass, and where it was asked to (+asked+).
      #
      # The Advance's cartridge has no count of its own passes. The emulator counts them by stopping
      # at the game loop on every pass, and it checks for that stop on every instruction it runs
      # (Diagnostics::AdvanceReading#passes), which a game that keeps the processor busy pays for
      # most. So a playing that has no use for the count runs without it: a script of presses and
      # waits, or one that only watches for a screen. Every other way of running counts its passes
      # at no cost, and so does every other console's cartridge.
      def self.counts_passes?(steps, lead_in:, in_passes:, asked:)
        asked || in_passes == true || steps.any?(Steer) || lead_in&.steers? || false
      end

      # A console switched on with +cartridge+ in it and no frame played yet: the reader over
      # one running cartridge that everything here plays on and asks. +save+ is what the
      # cartridge's save memory holds. It is a copy that goes into the console, so the one
      # handed over is as it was afterwards and can start another.
      #
      # +count_passes+ keeps count of the game's passes (Verifier#passes) where the cartridge can report
      # them, which one built elsewhere cannot.
      def self.power_on(cartridge, save: nil, count_passes: false)
        cartridge = cartridge_from(cartridge)
        Diagnostics::Verifier.new(cartridge, frames: 0, vars: cartridge.var_addresses, save: save&.dup,
                                             count_passes: count_passes && !cartridge.built.nil?)
      end

      # A console switched on and brought to where playing should begin: holding +save+, and
      # with +lead_in+ played on it, a playthrough of its own.
      #
      # What a lead-in is for. A cartridge somebody else made shows its logos and an
      # introduction before its first screen, and another does not, so two cartridges that
      # are the same game are out of step from power-on before a button is pressed. A
      # lead-in for each gets each to the same place by its own road — usually a wait that
      # watches for the first screen — and what is played or compared starts there. Its
      # frames are not counted and its presses are on no tape: frame 1 is the first frame
      # after it.
      #
      # +on+ and +window+ are as for #play, and +count_passes+ marks that the playing will ask for them.
      # +match+ is the match a tape replays (a Tape::Match), which only the interpreter takes (Tape#play
      # refuses it anywhere else). What comes back is a Started: the game, to ask, and what steps it.
      def self.power_on_and_lead_in(cartridge, save: nil, lead_in: nil, on: nil, window: nil, count_passes: false,
                                    match: nil, seed: nil, pace: nil, on_crowded_row: nil)
        refuse_unbuilt_game_on_emulator!(cartridge, on)
        game = if on && on != LoweredGame::EMULATOR
                 lowered_game(cartridge, on, save, speaker: !window.nil?, match: match, seed: seed, pace: pace,
                                                   on_crowded_row: on_crowded_row)
               else
                 power_on(cartridge, save: save, count_passes: count_passes || !window.nil?)
               end
        stepper = window ? window_stepper(cartridge, game, window) : game
        lead_in_keys = lead_in ? lead_in.play_as_lead_in(game, stepper: stepper) : []
        Started.new(game: game, stepper: stepper, lead_in_keys: lead_in_keys)
      end

      # Where a playing of a tape starts when it starts after a frame of it (Tape#play's
      # +starting_after+): the frame, the presses up to it (SnapshotCache::Presses), and the
      # SnapshotCache the console is put there from, or nil to play there from power-on.
      StartAfter = Data.define(:frame, :presses, :snapshots)

      # A console switched on with +cartridge+ in it and brought to the frame after +presses+ (a list
      # of SnapshotCache::Presses) without being looked at: put back from a snapshot in +snapshots+
      # where one is given, else played there. +save+ is what the save memory held at power-on.
      def self.power_on_after(cartridge, presses, save: nil, snapshots: nil)
        cartridge = cartridge_from(cartridge)
        open = -> { power_on(cartridge, save: save) }
        return open.call.tap { |game| presses.each { |held| game.step(held.frames, keys: held.keys) } } unless snapshots

        refuse_snapshot_without_save_memory!(cartridge)
        snapshots.console_after(presses, cartridge, save: save, &open)
      end

      # What a start after a frame cannot be given: +snapshots+ that are not a SnapshotCache, or with
      # no start, and a start that is not a frame or a moment's name. +what+ names what was given
      # them, at the start of a sentence ("The comparison").
      def self.refuse_unusable_start!(starting_after, snapshots, what:)
        SnapshotCache.refuse_not_cache!(snapshots)
        Tape.refuse_unusable_start!(starting_after)
        return unless starting_after.nil? && snapshots

        raise ArgumentError, "#{what} was given `snapshots:` and no `starting_after:`. A snapshot is used only " \
                             "to start after a frame. Give `starting_after:` the frame, or remove `snapshots:`."
      end

      # A console whose snapshot leaves out the save memory its cartridge keeps would be put back
      # holding the save it was switched on with (Console::Kit#snapshot_leaves_out_save_memory?).
      def self.refuse_snapshot_without_save_memory!(cartridge)
        kit = Console.for(cartridge.console)
        return unless kit.snapshot_leaves_out_save_memory?(cartridge)

        raise ArgumentError, "The cartridge keeps a save, and a snapshot of a #{kit.title} does not hold what it saved. " \
                             "A start from a snapshot would play with the save it had at power-on. To fix this, " \
                             "remove `snapshots:`, and the cartridge is played to the start."
      end

      # A game switched on and ready to play: +game+, the running game a playing asks, and +stepper+,
      # what plays its frames — the game itself, or a WindowStepper showing it in a window.
      # +lead_in_keys+ is the buttons the lead-in held on each of its frames, as the console reads
      # them: empty for none.
      Started = Data.define(:game, :stepper, :lead_in_keys)

      # What steps +game+ in +window+, at the console's frame rate and with the game's sound.
      def self.window_stepper(cartridge, game, window)
        console = cartridge_from(cartridge).console
        rate = (game.sound_rate if game.respond_to?(:sound_rate)) || Diagnostics::SoundRecording::CARTRIDGE_RATES.fetch(console)
        WindowStepper.new(game, window, frame_seconds: Console.described(console).frame_seconds, sound_rate: rate)
      end
      private_class_method :window_stepper

      # The emulator plays a cartridge's bytes, and a game that was not built into one has none.
      def self.refuse_unbuilt_game_on_emulator!(cartridge, on)
        return unless cartridge.is_a?(UnbuiltGame) && (on.nil? || on == LoweredGame::EMULATOR)

        raise ArgumentError, "This game was not built into a cartridge, so the emulator cannot play it. To fix this, " \
                             "give a way that runs the game itself (`on: \"ruby\"`), or build the cartridge " \
                             "(`game.build_rom`) and play that."
      end

      # The game inside +cartridge+ run the way +on+ names. That takes the game, so a cartridge
      # somebody else made, which is only its bytes, plays on the emulator alone.
      def self.lowered_game(cartridge, on, save, speaker: false, match: nil, seed: nil, pace: nil, on_crowded_row: nil)
        cartridge = cartridge_from(cartridge)
        unless LoweredGame::RUNS.include?(on)
          raise ArgumentError, "There is no way to run a game called #{on.inspect}. The ways are " \
                               "#{LoweredGame.ways.join(', ')}."
        end
        program = cartridge.source_program or
          raise ArgumentError, "A cartridge file plays on the emulator alone. To play on #{on}, give the game file."
        refuse_save_without_memory!(program, cartridge.header_title) if save

        yjit = cartridge.yjit if cartridge.is_a?(UnbuiltGame)
        names_from = cartridge if cartridge.is_a?(UnbuiltGame)
        LoweredGame.new(program, on, speaker: speaker, match: match, seed: seed, yjit: yjit, names_from: names_from,
                                     save: save, pace: pace, on_crowded_row: on_crowded_row)
      end

      # A save handed to a game with no save memory would be dropped without a word.
      def self.refuse_save_without_memory!(program, title)
        return if IR::SaveLayout.named_by?(program)

        raise ArgumentError, "`save:` was given, and #{title} keeps nothing in save memory. To fix this, remove " \
                             "`save:`, or keep something with `save_var` or `save_data`."
      end

      # What a playing can count in passes. The same buttons on the same pass give the same game only
      # for a game that moves by its passes. A game cannot be seen to, but one that reads the frame
      # clock moves by frames, and one that waits for the screen in places of its own has more waits
      # than passes. For both, a variable the game counts is the way to name what counts, and that
      # is the game's to answer for. A cartridge file has no passes it can report, and no names.
      def self.refuse_unusable_pass_count!(cartridge, in_passes)
        return if in_passes.nil?

        unless in_passes == true || in_passes.is_a?(Symbol)
          raise ArgumentError, "`in_passes:` was #{in_passes.inspect}. It must be true, to count the passes of the game " \
                               "loop, or the name of a variable that the game adds to."
        end
        program = cartridge.source_program or
          raise ArgumentError, "A playing counted in passes takes a cartridge built here. A cartridge file cannot say its " \
                               "passes. To fix this, give the game file, or leave out `in_passes:`."
        return refuse_unknown_pass_variable!(program, in_passes) unless in_passes == true

        problem = pass_count_problem(program) or return
        raise ArgumentError, "This game #{problem}, so the same buttons on the same pass can play another game. To fix " \
                             "this, keep a count in a variable of the game, and give its name: `in_passes: :steps`."
      end

      def self.pass_count_problem(program)
        return "counts frames (`frames_since_power_on`, `once_a_frame` or a timer)" if IR::Frames.reads_frame_clock?(program)
        return "waits for the screen in places of its own" unless IR::Frames.waits_only_at_loop_top?(program)

        nil
      end
      private_class_method :pass_count_problem

      # A variable that counts is one the game changes, so its name is written somewhere in the game.
      def self.refuse_unknown_pass_variable!(program, name)
        return if program.walk.any? { |node| %i[set add].include?(node.kind) && node.var == name }

        raise ArgumentError, "`in_passes: #{name.inspect}` names a variable, and this game does not add to a variable " \
                             "#{name}. To fix this, give the name of a variable that the game adds to, or give `in_passes: true`."
      end
      private_class_method :refuse_unknown_pass_variable!

      def self.refuse_lead_in_not_playthrough!(lead_in)
        return if lead_in.nil? || lead_in.is_a?(Playthrough)

        raise ArgumentError, "A lead-in was #{lead_in.inspect}. It must be a playthrough, which is played before the " \
                             "frames that count: `VBlank.playthrough(\"past the logos\") { wait_until(...) { ... } }`."
      end

      # The cartridge that was handed over, which is one the build made or the path of a
      # cartridge file — a cartridge somebody else made, or one of this framework's written
      # to disk. A path is read into a CartridgeFile, which can be run and looked at like
      # any other and has no names for anything in it. A cartridge passes straight through,
      # so asking twice reads a file once.
      def self.cartridge_from(given)
        return given if given.is_a?(UnbuiltGame) || (given.respond_to?(:buffer) && given.respond_to?(:built))

        unless path?(given)
          raise ArgumentError, "A playthrough was given #{described(given)} to play. It must be a cartridge the build " \
                               "made (`VBlank.build`, `game.build_rom`), or the path of a cartridge file."
        end
        if bytes_given_as_path?(given)
          raise ArgumentError, "A playthrough was given #{given.bytesize} bytes of data to play, and not the path of a " \
                               "cartridge file. Write the bytes to a file, and give the path of that file."
        end
        Diagnostics::CartridgeFile.new(given)
      end

      # The save that was handed over, as save memory: the save another playing handed back,
      # or the path of a save file, read as a SaveFile until the cartridge gives where its save
      # memory is in it. Nothing handed over is no save, and a cartridge nobody has played.
      #
      # A save the framework has a model of is copied, so what was handed over is left as it
      # was. One it only has the bytes of cannot be changed, and is handed on as it is.
      def self.save_from(given)
        return given if given.nil? || given.is_a?(Diagnostics::SaveBytes)
        return given.dup if given.is_a?(IR::SaveImage)

        unless path?(given)
          raise ArgumentError, "`save:` was #{given.inspect}. It must be the save a playthrough handed back " \
                               "(`played.save`), or the path of a save file."
        end
        if bytes_given_as_path?(given)
          raise ArgumentError, "`save:` was #{given.bytesize} bytes of data, and not the path of a save file. To start from " \
                               "the bytes of a save, give `VBlank::IR::SaveImage.from_sav(bytes)`."
        end
        raise ArgumentError, "There is no save file at #{given}. Give the path of a save file." unless File.file?(given)

        SaveFile.new(bytes: File.binread(given), from: "The save file at #{given}")
      end

      # A save file read from a path, which can be the emulator's own file and not the save memory
      # alone: a Super FX board's file has the chip's working RAM before the save, and a clock's
      # file the clock's bytes after it. Where the save memory is in it is the cartridge's to give
      # (Console::Kit#save_file_of), so it becomes a save once the cartridge is known. The clock's
      # bytes go with it (IR::SaveImage#clock_state).
      SaveFile = Data.define(:bytes, :from) do
        def memory_for(cartridge) = Playthrough.save_in(cartridge, bytes, from: from)
      end

      # Bytes as long as the save memory are the save memory written on its own
      # (IR::SaveImage#write_sav), whatever shape the console's emulator keeps its own file in.
      # Any other bytes are read as that file.
      #
      # The save in +bytes+, the emulator's save file of +cartridge+: its save memory, with the
      # clock's bytes the emulator keeps after it.
      def self.save_in(cartridge, bytes, from:)
        program = cartridge.source_program
        if program && bytes.bytesize == IR::SaveLayout.memory_of(program).size
          return Diagnostics::SaveBytes.save_holding(bytes, from: from, clock_state: nil)
        end

        layout = Console.for(cartridge.console).save_file_of(cartridge)
        Diagnostics::SaveBytes.save_holding(layout.memory_in(bytes), from: from, clock_state: layout.clock_in(bytes))
      end

      # +save+ made to fit +cartridge+, or refused. A cartridge this framework built records how
      # much save memory it has, and a chip cannot change size: a save of another size came
      # from another game, or is not a save at all. A cartridge it did not build records
      # nothing, so its save is taken as it comes.
      def self.save_fitted_to(cartridge, save)
        save = save.memory_for(cartridge) if save.is_a?(SaveFile)
        program = cartridge.source_program or return save
        memory = IR::SaveLayout.memory_of(program)
        if save.is_a?(Diagnostics::SaveBytes)
          raise ArgumentError, "#{save.from} is #{save.bytesize} bytes, and this cartridge has #{memory.kilobytes}K of " \
                               "save memory. A save file is as big as its cartridge's save memory. " \
                               "Give a save that came from this game."
        end
        save.tap { |fitted| fitted.use_memory!(program) }
      rescue IR::SaveImage::WrongSize => e
        raise ArgumentError, "The save is #{e.save_kilobytes}K, and this cartridge has #{e.program_kilobytes}K of save " \
                             "memory. A save fits only a cartridge with the same size of save memory. " \
                             "Give a save that came from this game."
      end

      # A path is short and a cartridge or a save is thousands of bytes, so text that long,
      # or text with a nought byte in it, is the bytes themselves handed over where a path
      # was meant. They are named for what they are and not printed.
      LONGEST_PATH = 4096
      private_constant :LONGEST_PATH

      def self.path?(given) = (given.is_a?(String) && !given.empty?) || given.respond_to?(:to_path)
      def self.bytes_given_as_path?(given) = given.is_a?(String) && (given.bytesize > LONGEST_PATH || given.include?("\0"))

      # Something handed over where it does not go, as a refusal says it: a plain value as Ruby
      # writes it, and anything else by its kind, since written out it can be a cartridge's
      # worth of bytes.
      def self.described(given)
        case given
        when nil, Integer, Symbol, String then given.inspect
        else "a #{given.class}"
        end
      end
      private_class_method :path?, :bytes_given_as_path?, :described

      # One playing, as it goes: the cartridge running, and a tape of every press made on it so
      # far. Each step plays itself on this. +title+ is the name of what is being played, for
      # an error to say whose playing it was.
      class Playing
        # Play +steps+ on +cartridge+, switched on and led in, and hand back what that came to.
        #
        # Everything handed over is made ready first, so what will not do is refused before
        # the console is switched on: the save, then the folder for pictures, then the
        # cartridge. A save has to fit its cartridge, so with one the cartridge is looked at
        # early, and a save of the wrong size is refused before a folder is made for nothing.
        #
        # The lead-in is played once the console is on and before the playing begins, so
        # none of it is on the tape.
        #
        # +start+ (a StartAfter, from Tape#play) brings the console to a frame of +steps+ without
        # looking at it, and the playing goes on from the frame after (#play_after_start).
        def self.play(title, steps, cartridge, save: nil, lead_in: nil, pictures_in: nil, on: nil, window: nil, in_passes: nil,
                      count_passes: false, match: nil, seed: nil, start: nil, progress: Messages::Progress.silent,
                      on_crowded_row: nil, &at_each_moment)
          Playthrough.refuse_lead_in_not_playthrough!(lead_in)
          Playthrough.refuse_unusable_seed!(seed, on, match: match)
          cartridge = Playthrough.unbuilt_if_game(cartridge, on, progress)
          save = Playthrough.save_from(save)
          save = Playthrough.save_fitted_to(cartridge = Playthrough.cartridge_from(cartridge), save) if save
          folder = PictureFolder.at(pictures_in, steps.flat_map(&:names))
          cartridge = Playthrough.cartridge_from(cartridge)
          Playthrough.refuse_unusable_pass_count!(cartridge, in_passes)
          counting = Playthrough.counts_passes?(steps, lead_in: lead_in, in_passes: in_passes, asked: count_passes)
          # Making the game the way +on+ names (a big game written as Ruby, or built as C) takes a
          # while before its first frame, so it is a phase of its own.
          progress.step("Starting game")
          started = if start
                      after = Playthrough.power_on_after(cartridge, start.presses, save: save, snapshots: start.snapshots)
                      Started.new(game: after, stepper: after, lead_in_keys: [])
                    else
                      Playthrough.power_on_and_lead_in(cartridge, save: save, lead_in: lead_in, on: on, window: window,
                                                                  count_passes: counting, match: match, seed: seed,
                                                                  on_crowded_row: on_crowded_row)
                    end
          game = started.game
          stepper = in_passes ? PassStepper.new(game, in_passes, stepper: started.stepper) : started.stepper
          playing = new(title, cartridge, game, at_each_moment, stepper: stepper, frame_stepper: started.stepper,
                        save: save, folder: folder, led_in: !lead_in.nil?, in_passes: in_passes, match: match,
                        seed: seed, progress: progress)
          if start
            progress.step("playing from frame #{start.frame + 1}")
            playing.play_after_start(steps, start.frame)
          else
            progress.step(lead_in ? "playing from after the lead-in" : "playing from power-on")
            steps.each { |step| step.play(playing) }
          end
          playing.played
        ensure
          progress.done
          game.finish if game.respond_to?(:finish)
        end

        # +game+ is the console, running, with +cartridge+ in it. +save+ is what the
        # cartridge's save memory held as the console was switched on, or nil for a
        # cartridge nobody has played, and +led_in+ whether a lead-in was played first:
        # both are what the tape records of where it started. +folder+ is where the picture
        # at each moment is written (see PictureFolder), or nil for none to be written.
        # +in_passes+ names what the counts are counted in, for the tape to record (see Tape), and
        # +progress+ is told the frame reached as each hold ends and a phase at each moment. +stepper+
        # plays the frames each hold asks for: the game itself, or a WindowStepper or PassStepper over it.
        # +frame_stepper+ plays a frame at a time whatever the counts are in, for a step that waits on the
        # game (Until): the game itself, or a WindowStepper.
        # +match+ is the match a tape replays (a Tape::Match), for the tape this playing makes, or nil;
        # +seed+ the seed this playing added to the game's random numbers, for the tape too, or nil.
        def initialize(title, cartridge, game, at_each_moment, save:, folder:, stepper: game, frame_stepper: stepper,
                       led_in: false, in_passes: nil, match: nil, seed: nil, progress: Messages::Progress.silent,
                       where: Playthrough.in_words(title), keeps_picture_of_giving_up: true)
          @keeps_picture_of_giving_up = keeps_picture_of_giving_up
          @title = title
          @where = where
          @seed = seed
          @progress = progress
          @cartridge = cartridge
          @game = game
          @stepper = stepper
          @frame_stepper = frame_stepper
          @frames_waited_on_game = 0
          @save = save
          @led_in = led_in
          @in_passes = in_passes
          @match = match
          @at_each_moment = at_each_moment
          @folder = folder
          @taping = Tape::Taping.new
          @pictures = {}
          @picture_files = {}
        end

        # Write +frames+ frames with +buttons+ down on the tape, and play them. The tape is written
        # first, so a game that stops with an error part way through has the frames on its tape.
        def hold(buttons, frames)
          @taping.hold(buttons, frames)
          @stepper.step(frames, keys: Playthrough.key_mask(buttons))
          @progress.show_detail("frame #{@taping.frames}")
        end

        # Play a frame at a time with +buttons+ down, until the block answers yes of the game.
        # The game is asked after each frame, so this stops on the first frame the answer is
        # yes. After +within+ frames of no it gives up (see GaveUp).
        def hold_until(buttons, words, within)
          within.times do
            hold(buttons, 1)
            answer = yield(@game)
            refuse_non_boolean_answer!(words, answer)
            return if answer
          end
          raise GaveUp.new(title: @title, words: words, waited: within, frame: @taping.frames,
                           picture: write_picture_of_frame)
        end

        # Play +step+'s pattern a frame at a time until the game reads its value (see Until). A playing
        # counted in passes puts the step on its tape as itself, since its frames are another number on
        # another build; one counted in frames puts the frames, as a watching step does.
        def repeat_until(step)
          held = step.play_pattern(@game, @frame_stepper) do |buttons|
            @in_passes ? @frames_waited_on_game += 1 : @taping.hold(buttons, 1)
            @progress.show_detail("frame #{frames_played}")
          end
          unless held
            raise step.gave_up(title: @title, frame: frames_played, game: @game, picture: @keeps_picture_of_giving_up)
          end

          @taping.add_until(step) if @in_passes
        end

        # How many frames have been played: the tape's count, or for a playing counted in passes the
        # frames its passes took and those its steps that wait on the game took.
        # Public for a playing whose steps are asked for one at a time (ImmediatePlaying).
        def frames_played = @in_passes ? @stepper.frames_played + @frames_waited_on_game : @taping.frames

        # Ask the block what to press, a frame at a time, until it answers that it is done. The block is
        # asked before each frame, so what it sees is the frame just played, and what it answers
        # is down for the next one. Every frame goes on the tape, which is why a tape of a steered
        # script needs no block. After +within+ frames it gives up (see GaveUp).
        def steer(words, within)
          within.times do
            answer = yield(@game)
            return hold([], 1) if answer == Steer::DONE && @taping.frames.zero? # a moment names a frame
            return if answer == Steer::DONE

            refuse_unusable_steering!(words, answer)
            hold(answer, 1)
          end
          raise GaveUp.new(title: @title, words: words, waited: within, frame: @taping.frames,
                           picture: write_picture_of_frame, tried: "tried to #{words}")
        end

        def refuse_unusable_steering!(words, answer)
          unless answer.is_a?(Array)
            raise ArgumentError,
                  "The block of `steer #{words.inspect}`, #{@where}, answered #{answer.inspect}. " \
                  "It must answer a list of the buttons to hold, like `[:up, :b]` or `[]` for none, " \
                  "or `#{Steer::DONE.inspect}` when the step is over."
          end
          unknown = (answer - Playthrough.pressable_buttons).first or return

          raise ArgumentError,
                "The block of `steer #{words.inspect}`, #{@where}, answered #{unknown.inspect}, " \
                "a button the console does not have. The buttons are #{Playthrough.pressable_button_words}."
        end

        # The screen as it is now, written where a person can open it.
        #
        # In a folder of its own that nothing takes away, unlike everything else a playing
        # makes: the picture is what the error points at, so it has to be there after the
        # playing is gone. A playing that keeps none (a test's play, which writes its own report)
        # gets nil.
        def write_picture_of_frame
          return unless @keeps_picture_of_giving_up

          write_screen(PictureFolder.new(Dir.mktmpdir("playthrough"), []), "frame-#{@taping.frames}", @game.frame_gba)
        end

        # +pixels+ written into +folder+ as +name+, at the size of the console's screen.
        def write_screen(folder, name, pixels)
          folder.write(name, pixels, width: @game.screen_width, height: @game.screen_height)
        end

        # Cuts the tape at +frames+, for a playing whose game stopped with an error part way through
        # a hold. Public for ImmediatePlaying.
        def end_tape_at(frames) = @taping.end_at(frames)

        # A watching block has to answer yes or no. Ruby takes every number for yes, nought
        # included, so a block that answers one — `flags & 4`, the way the test is written in
        # C — would end the wait on its first frame whatever the game was doing.
        def refuse_non_boolean_answer!(words, answer)
          return if [true, false].include?(answer)

          raise ArgumentError,
                "The block that waits until #{words}, #{@where}, answered #{answer.inspect}. " \
                "It must answer true or false. To ask about a number, compare it, " \
                "like `(game.var(:flags) & 4) != 0`."
        end

        # Give the frame just played a name, keep the picture of it, and hand the game over
        # to whoever is watching. The picture is taken now because it cannot be taken later:
        # the console goes on to its next frame and this one is gone.
        #
        # A picture asked for as a file is written now too, and not when the playing ends:
        # a playthrough that gives up further on leaves the pictures of how far it got.
        def mark(name)
          @taping.moment(name)
          @pictures[name] = @game.frame_gba
          @picture_files[name] = write_screen(@folder, name, @pictures[name]) if @folder
          @progress.step("Playing on from #{name}")
          @at_each_moment&.call(name, @game)
        end

        # Play +steps+ on a console already on frame +start+ of them: what they hold up to that
        # frame goes on the tape without a frame being played, a hold the start falls inside is cut
        # there, and the rest is played. A moment at or before the start is on the tape, with no
        # picture, and its block is not handed the game. Before the start the game was never on that
        # frame here. On the start's own frame it is, but a console put back from a snapshot has
        # played no frame yet, so its screen holds no picture until the next one (the emulator draws
        # a frame as it plays it): the moment would be handed a blank screen where a playing from
        # power-on shows the frame. So it is not handed the game at all, warm or cold alike.
        def play_after_start(steps, start)
          played = 0
          steps.each do |step|
            if step.is_a?(Moment) && played <= start
              @taping.moment(step.name)
            elsif played >= start
              step.play(self)
            else
              passed_over = [start - played, step.frames].min
              @taping.hold(step.buttons, passed_over)
              hold(step.buttons, step.frames - passed_over) if step.frames > passed_over
            end
            played += step.frames
          end
        end

        # The buttons held on each frame played so far, one key mask a frame.
        def keys_by_frame = @taping.keys_by_frame

        # What this playing came to. The frames and the moments are the tape's own, so the
        # two can never disagree.
        def played
          tape = Tape.recorded_on(@cartridge, @taping.steps, save: @save, led_in: @led_in, in_passes: @in_passes,
                                                             match: @match, seed: @seed)
          Played.new(frames: tape.frames, moments: tape.moments, game: @game, tape: tape,
                     pictures: @pictures, picture_files: @picture_files, save: save_left)
        end

        # The cartridge's save memory as the last frame left it, or nil for a cartridge with
        # none. Whatever size it is: a cartridge somebody else made can keep a save of a
        # size the framework has no model of, and that one comes back as its bytes. It is the
        # save memory alone, without what else the emulator keeps in its file, and the clock's
        # bytes carried beside it, so a playthrough started from it finds the clock as this one
        # left it (Playthrough.save_in).
        def save_left
          return @game.save_memory if @game.respond_to?(:save_memory)

          bytes = @game.save_bytes or return nil
          save = Playthrough.save_in(@cartridge, bytes, from: "The save this playthrough left")
          save unless save.to_sav.empty?
        end
      end

      # The buttons a script can press: the Advance's, since those are the bits key_mask knows.
      # IR::Buttons is every console's, and a script pressing one of the rest would get past
      # the checks and stop with a Ruby error once it played. Every other player's are the
      # same buttons, written :p2_start, :p3_start and on, for a game that reads that player.
      #
      # And the keys of a PC keyboard (IR::Buttons::KEYBOARD_NAMES), which only a DOS program is
      # pressed: the reader refuses them for a cartridge of any other console, saying so.
      PRESSABLE = ((1..IR::Buttons::MOST_PLAYERS).flat_map do |player|
        Console::ADVANCE.buttons.map { |button| IR::Buttons.name_for(button, player) }
      end + IR::Buttons::KEYBOARD_NAMES).freeze

      def self.pressable_buttons = PRESSABLE

      # The buttons a script can press, in words: the first player's by name, and how another
      # player's are written. A script names them as Symbols (`:a`), a tape as plain words (`a`).
      def self.pressable_button_words(as_symbols: true)
        written = ->(name) { as_symbols ? name.inspect : name.to_s }
        "#{Console::ADVANCE.buttons.map(&written).join(', ')}. Another player's buttons have the player's number " \
          "in front, like #{written.call(:p2_a)} or #{written.call(:"p#{IR::Buttons::MOST_PLAYERS}_start")}. " \
          "A DOS program also has the keys of a PC keyboard, named key_ and the key, like " \
          "#{written.call(:key_q)} or #{written.call(:key_f5)}"
      end

      # How an error says which playthrough a step is in.
      def self.in_words(title) = "in playthrough #{title.inspect}"

      # The buttons as the console reads them: one bit apiece, each named for its button.
      def self.key_mask(buttons) = IR::Buttons.mask(buttons)

      # +buttons+ once each, in the order the console numbers them — so two holds of the same
      # buttons are the same hold however they were written.
      def self.in_console_order(buttons) = IR::Buttons::EVERY_HOLDABLE & buttons

      # Buttons kept down for a number of frames — none at all, for a wait. It is also a line
      # of a tape, and gives the three things a tape asks of a line: the moments it names
      # (none), the text it is written as, and itself made longer when the frames after it
      # have the same buttons down.
      Hold = Data.define(:buttons, :frames) do
        def play(playing) = playing.hold(buttons, frames)
        def names = []
        def tape_line = "#{frames} #{buttons.empty? ? Tape::NOTHING_DOWN : buttons.join(' ')}"
        def extended_by(held, more) = held == buttons ? with(frames: frames + more) : nil
      end

      # Buttons kept down — or none — until something is true of the game. +words+ say what,
      # for a person; +condition+ is asked of the running cartridge after each frame; +within+
      # is how many frames to go on asking.
      Watch = Data.define(:buttons, :words, :within, :condition) do
        def play(playing) = playing.hold_until(buttons, words, within, &condition)
        def names = []
      end

      # Buttons chosen a frame at a time from the running game. +words+ say what the step is for,
      # +chooser+ answers each frame's buttons or DONE, and +within+ is how many frames it can take.
      Steer = Data.define(:words, :within, :chooser) do
        def play(playing) = playing.steer(words, within, &chooser)
        def names = []
      end

      class Steer
        DONE = :done
      end

      # A pattern of presses repeated until a variable of the game reads a number: +var+ is its name,
      # +value+ the number, +pattern+ the Holds to repeat, in frames (none, for nothing pressed), and
      # +within+ how many frames it can take.
      #
      # It is for the stretches a tape of passes cannot count: a title waiting for a press, a fade, a
      # tally, a death, a win screen. A tape counted in a variable of the game (`in_passes: :steps`)
      # moves on as that variable rises, and on such a stretch it stands still; counted in passes of
      # the game loop, the stretch is a different number of passes on a build whose fade is longer.
      # This step waits on the game instead, so it is the same step on every build and every way of
      # running one, and it goes on a tape of passes as itself, a line of its own.
      #
      # The pattern is in frames, not passes, since the count stands still here. Where it lands does
      # not matter, because the console notes a press on every frame and hands it to the game the
      # next time the game looks (the interpreter's `@pressed`, gathered frame by frame in
      # Reference#advance_frame): a `pressed` read once a pass, or inside `once_a_frame`, sees a tap
      # whichever frame of the pass it fell on. So a tap repeated until the game moves needs no
      # frame of its own. What a slow pass can do is fold two taps into one, which a repeat
      # answers with the next tap.
      #
      # The variable is read by name, as a count of passes reads it (PassStepper), before each frame:
      # a step that already holds plays nothing. After +within+ frames it gives up (#gave_up).
      Until = Data.define(:var, :value, :pattern, :within) do
        def play(playing) = playing.repeat_until(self)
        def frames = 0
        def names = []
        def extended_by(_held, _more) = nil

        def tape_line
          line = "#{Tape::UNTIL_WORD} #{var} is #{value}"
          line += " within #{within}" unless within == Until::LONGEST
          pattern.empty? ? line : "#{line}: #{pattern.map(&:tape_line).join(', ')}"
        end

        # Play frames on +stepper+ with the pattern's buttons down, until +game+ reads the value, each
        # frame's buttons handed to the block before the frame is played, so that a game that stops
        # with an error in a frame has it on the tape. Whether the value was read in time.
        def play_pattern(game, stepper)
          within.times do |played|
            return true if held?(game)

            buttons = buttons_on(played)
            yield buttons
            stepper.step(1, keys: Playthrough.key_mask(buttons))
          end
          held?(game)
        end

        # What a step that never held raises: the step as a tape writes it, and what the variable read
        # when it gave up, with the picture of the screen then. +title+ and +frame+ are as for GaveUp.
        def gave_up(title:, frame:, game:, picture: true)
          if picture
            folder = PictureFolder.new(Dir.mktmpdir("playthrough"), [])
            written = folder.write("frame-#{frame}", game.frame_gba, width: game.screen_width, height: game.screen_height)
          end
          GaveUp.new(title: title, words: tape_line, waited: within, frame: frame, picture: written,
                     tried: "repeated `#{tape_line}`, and #{var} still read #{game.var(var)}",
                     longer: "give the step a bigger `within:`, or a tape line `within 7200`")
        end

        private

        def held?(game) = game.var(var) == value

        # The pattern's buttons on the frame +played+ frames into the step, the pattern repeated.
        def buttons_on(played)
          return [] if pattern.empty?

          into = played % pattern.sum(&:frames)
          pattern.each do |hold|
            return hold.buttons if into < hold.frames

            into -= hold.frames
          end
        end
      end

      class Until
        # How many frames a step goes on, unless it sets its own: a minute, as long as a count of
        # passes waits for its count to move (PassStepper::MOST_FRAMES_STILL).
        LONGEST = 3600
      end

      # A name for the frame that has just been played. As a line of a tape it plays no frames,
      # names one moment, and is never made longer.
      Moment = Data.define(:name) do
        def play(playing) = playing.mark(name)
        def frames = 0
        def names = [name]
        def tape_line = "moment #{name}"
        def extended_by(_held, _more) = nil
      end

      class Moment
        # What a moment can be called: a word of letters, digits and underscores. A tape
        # writes the name down as a word and reads it back as one, so a name has to be one.
        NAME = /\A[A-Za-z][A-Za-z0-9_]*\z/

        # Why a moment cannot be named +name+ HERE, as one word a caller turns into its own
        # sentence — a script and a tape say it differently — or nil when it can. +named+ are
        # the moments there are already, and +any_frames+ whether a frame has been played.
        def self.problem_with(name, named:, any_frames:)
          return :not_a_plain_name unless name.is_a?(Symbol) && NAME.match?(name)
          return :before_any_frame unless any_frames
          return :named_already if named.include?(name)

          nil
        end
      end

      # The steps of a script, as the block writes them. Each word here is one a script can
      # use; what they add up to is a plain list, in order: buttons held for a count of frames,
      # buttons held until something is true of the game, and moments named along the way.
      #
      # The block is run with this as itself, so `press` and `hold` need nothing written in
      # front of them. A local variable from around the block is still in reach inside it; a
      # method or an instance variable of the place the block was written is not.
      class Script
        attr_reader :steps

        # +title+ is the playthrough's name, and +where+ how the errors of a step say whose step it is.
        def initialize(title, where: Playthrough.in_words(title))
          @title = title
          @where = where
          @steps = []
          @named = []
        end

        # Tap: the buttons go down for one frame and come up for one. The frame up is part of
        # the tap, so two taps in a row are two presses and not one long hold.
        def press(*buttons)
          refuse_missing_buttons!(:press, buttons)
          refuse_unknown_buttons!(:press, buttons)
          @steps << Hold.new(buttons: buttons, frames: 1) << Hold.new(buttons: [], frames: 1)
          self
        end

        # Keep the buttons down for +frames+ frames, then let go.
        def hold(*buttons, frames:)
          refuse_missing_buttons!(:hold, buttons)
          refuse_unknown_buttons!(:hold, buttons)
          refuse_invalid_frame_count!(:hold, frames)
          @steps << Hold.new(buttons: buttons, frames: frames)
          self
        end

        # Let +frames+ frames go by with nothing pressed.
        def wait(frames:)
          refuse_invalid_frame_count!(:wait, frames)
          @steps << Hold.new(buttons: [], frames: frames)
          self
        end

        # How many frames a step that watches the game goes on asking, unless it sets its own: ten
        # seconds of play.
        LONGEST_WAIT = 600

        # Let frames go by with nothing pressed until the block answers yes of the game. +words+
        # say what is being waited for, in the middle of a sentence: "the file menu is up".
        # The block is handed the running cartridge and asked after every frame, so the script
        # carries on from the first frame the answer is yes. It always plays one frame at least.
        def wait_until(words, within: LONGEST_WAIT, &condition)
          add_watch_step(:wait_until, Watch.new(buttons: [], words: words, within: within, condition: condition))
        end

        # The same, with the buttons down while it waits: walk right until the hero is at the
        # door. They come up when the wait ends. The words come first, as they do in
        # `wait_until`, and the buttons after.
        def hold_until(words, *buttons, within: LONGEST_WAIT, &condition)
          refuse_watch_without_words!(:hold_until, words) # first: a button written first is the words missing
          refuse_missing_buttons!(:hold_until, buttons, otherwise: "wait_until")
          refuse_unknown_buttons!(:hold_until, buttons)
          add_watch_step(:hold_until, Watch.new(buttons: buttons, words: words, within: within, condition: condition))
        end

        # Choose each frame's buttons from what the game is doing, for a game whose enemies, ball or
        # opponent move for themselves, which no list of presses written beforehand can answer. The
        # block is handed the running cartridge before each frame and answers the buttons to hold
        # for that frame (`[:up, :b]`, or `[]` for none), or `:done` to end the step. Nothing here
        # knows what the game is: whatever decides the buttons is the block's.
        #
        #   steer "reach the lift", within: 20_000 do |game|
        #     next :done if game.var(:floor) == 2
        #     game.var(:x) < 100 ? [:right] : [:up]
        #   end
        #
        # Every frame goes on the tape, so the tape plays back with no block and no reader.
        def steer(words, within: LONGEST_WAIT, &chooser)
          refuse_watch_without_words!(:steer, words)
          unless chooser
            raise ArgumentError,
                  "`steer(#{words.inspect})` #{@where} has no block. Give it a block that reads " \
                  "the game and answers the buttons to hold, like `{ |game| game.var(:x) < 100 ? [:right] : :done }`."
          end
          refuse_invalid_frame_count!(:steer, within, keyword: "within:")
          @steps << Steer.new(words: words, within: within, chooser: chooser)
          self
        end

        # Repeat the presses in the block until a variable of the game reads +is+, or let frames go by
        # with nothing pressed when there is no block. The block is a script of its own, of `press`,
        # `hold` and `wait`, counted in frames and played over and over:
        #
        #   repeat_until(:screen, is: PLAYING) { press :start }
        #   repeat_until :_tally_showing, is: 0
        #
        # The variable is read before each frame, so the step ends on the first frame it reads the
        # number, part way through the presses or before any. In a playing counted in passes the step
        # goes on the tape as itself (see Until), which is how a tape gets past a stretch the count
        # does not move on. +within+ is how many frames it can take, a minute unless it sets its own.
        def repeat_until(var, is:, within: Until::LONGEST, &presses)
          refuse_unusable_until!(var, is)
          refuse_invalid_frame_count!(:repeat_until, within, keyword: "within:")
          @steps << Until.new(var: var, value: is, pattern: pattern_from(var, presses), within: within)
          self
        end

        # Name the frame that has just been played, so it can be asked for afterwards.
        def moment(name)
          refuse_unusable_moment!(name)
          @named << name
          @steps << Moment.new(name: name)
          self
        end

        private

        def refuse_unusable_until!(var, value)
          unless var.is_a?(Symbol) && Tape::VARIABLE_NAME.match?(var)
            raise ArgumentError,
                  "`repeat_until` #{@where} was given #{var.inspect}. It must start with the " \
                  "name of a variable of the game, as a symbol, like `repeat_until :screen, is: 3`."
          end
          return if value.is_a?(Integer)

          raise ArgumentError,
                "`repeat_until #{var.inspect}` #{@where} was given is: #{value.inspect}. " \
                "is: must be a whole number, the number the variable reads when the step is over."
        end

        # The presses of +block+, read as a script of their own, or none for no block. A step there
        # that does not press, hold or wait for a count of frames is refused: the pattern is played
        # over and over, so it has to be the same frames each time.
        def pattern_from(var, block)
          return [] unless block

          steps = Script.new(@title, where: @where).tap { |script| script.instance_eval(&block) }.steps
          if steps.empty? || !steps.all?(Hold)
            raise ArgumentError,
                  "The block of `repeat_until #{var.inspect}` #{@where} must hold only " \
                  "`press`, `hold` and `wait` steps. These are repeated until the step is over. To let frames go " \
                  "by with nothing pressed, leave out the block."
          end
          steps.map { |hold| hold.with(buttons: Playthrough.in_console_order(hold.buttons)) }
        end

        # +step_name+ is the step as the script wrote it, for the errors to quote.
        def add_watch_step(step_name, watch)
          refuse_watch_without_words!(step_name, watch.words)
          refuse_watch_without_block!(step_name, watch)
          refuse_invalid_frame_count!(step_name, watch.within, keyword: "within:")
          @steps << watch
          self
        end

        # The words are what a wait that never ends has to say for itself.
        def refuse_watch_without_words!(step_name, words)
          return if words.is_a?(String) && !words.strip.empty?

          raise ArgumentError,
                "`#{step_name}` #{@where} must start with a few words that say what it " \
                "waits for, like `#{step_name}(\"the file menu is up\")`. It was given #{words.inspect}."
        end

        def refuse_watch_without_block!(step_name, watch)
          return if watch.condition

          raise ArgumentError,
                "`#{step_name}(#{watch.words.inspect})` #{@where} has no block. " \
                "Give it a block that reads the game and is true when the wait is over, " \
                "like `{ |game| game.var(:screen) == 1 }`."
        end

        # +otherwise+ is the step that does the same with nothing pressed.
        def refuse_missing_buttons!(step_name, buttons, otherwise: "wait")
          return unless buttons.empty?

          raise ArgumentError,
                "`#{step_name}` #{@where} names no button. " \
                "Name one or more of #{button_list}. To let frames go by with nothing pressed, use `#{otherwise}`."
        end

        def refuse_unknown_buttons!(step_name, buttons)
          unknown = (buttons - Playthrough.pressable_buttons).first or return

          raise ArgumentError,
                "`#{step_name} #{unknown.inspect}` #{@where} names a button " \
                "the console does not have. The buttons are #{button_list}."
        end

        def button_list = Playthrough.pressable_button_words

        def refuse_invalid_frame_count!(step_name, frames, keyword: "frames:")
          return if frames.is_a?(Integer) && frames >= 1

          raise ArgumentError,
                "`#{step_name}` #{@where} was given #{keyword} #{frames.inspect}. " \
                "#{keyword} must be a whole number, 1 or more."
        end

        # The rules are Moment's own, shared with a tape read from a file; the words are this
        # script's. Every step but a moment plays a frame or more, so there has been a frame
        # once there are more steps than moments.
        def refuse_unusable_moment!(name)
          problem = Moment.problem_with(name, named: @named, any_frames: @steps.length > @named.length) or return

          raise ArgumentError, "moment #{name.inspect} #{@where} #{MOMENT_PROBLEMS.fetch(problem)}"
        end

        MOMENT_PROBLEMS = {
          not_a_plain_name: "is not a name a moment can have. A moment is named with a symbol of letters, " \
                            "digits and underscores, like :at_the_door.",
          before_any_frame: "comes before any frame. A moment names the frame the console just played. " \
                            "Put a step before it, like `wait frames: 1`.",
          named_already: "is the second moment of that name. A name must mean one frame. " \
                         "Give this moment a different name.",
        }.freeze
      end
    end

    # A wait that never ended. The script waited for something to be true of the game, and
    # after as many frames as it was willing to wait it still was not. A playthrough that
    # hung there would say nothing at all, so it stops and says which wait it was, the frame
    # it gave up on, and where it left a picture of the screen at that frame — which is
    # usually the whole answer: the game is on a screen the script did not expect.
    class GaveUp < StandardError
      attr_reader :words, :waited, :frame, :picture

      # The picture's path gets a line of its own, so it can be copied whole.
      def initialize(title:, words:, waited:, frame:, picture:, tried: "waited until #{words}",
                     longer: "give the step a bigger `within:`")
        @words = words
        @waited = waited
        @frame = frame
        @picture = picture
        super("Playthrough #{title.inspect} #{tried}. That did not happen in #{waited} frames. " \
              "It stopped on frame #{frame}. Look at the screen on that frame first:\n#{picture}\n" \
              "If the game is where you expect and needs longer, #{longer}.")
      end
    end
  end

  class << self
    # Declare a playthrough: a game driven with nobody at the controls, from the steps in the
    # block. Nothing is played yet; see {Playthroughs::Playthrough#play}.
    #
    # It is also remembered, so a file that only declares playthroughs can be loaded and
    # asked what it declared — which is how the command line plays a script file.
    def playthrough(name, &script)
      Playthroughs::Playthrough.new(name, &script).tap do |declared|
        Ractor.current[:vblank_registered_playthroughs] = registered_playthroughs + [declared]
      end
    end

    # Every playthrough declared so far, in the order they were. Kept for each core
    # separately, as the declared games are: a test that declares one on one core is not
    # seen from another.
    def registered_playthroughs = Ractor.current[:vblank_registered_playthroughs] || [].freeze

    # Forget them, so that what a file declares can be told from what came before it.
    def forget_registered_playthroughs!
      Ractor.current[:vblank_registered_playthroughs] = nil
    end
  end
end
