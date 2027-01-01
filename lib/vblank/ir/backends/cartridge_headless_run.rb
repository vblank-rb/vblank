# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      # A console's own cartridge played in the emulator with nobody watching, driven and read back
      # through the calls a test makes on Backends::Reference — so a test written against the
      # interpreter can be handed this instead and never know. It makes the Moments every checked run
      # compares (RunComparison). The Game Boy Color's and the Super Nintendo's (GBC::HeadlessRun,
      # SNES::HeadlessRun) are this, each with what its console keeps its own way.
      #
      # How a pass is read. The emulator plays a frame at a time. Each console's runtime keeps, where
      # this can read it, how many passes of the game loop have ended, whether the game is waiting
      # at the end of one, and which pass the screen shows (each runtime's Frame, by the same names).
      # A pass's picture is copied to the console in the blank after it, so it is on the screen a
      # frame after the pass's numbers are final. So each pass's numbers are read when the game is
      # found waiting at its end, and its picture from the first frame that shows it, and the two
      # make the pass's moment. The buttons for each frame are set before the emulator plays it, and
      # the game reads them in its blank.
      #
      # What a console's run supplies for itself:
      #
      #   kit                     the console's kit (Console::Kit): its lowering builds the
      #                           cartridge, its title is in every refusal
      #   byte, read32, write32   the console's memory as this reads it, by the address the build
      #                           gave a place (half too, where the emulator reads two bytes faster)
      #   state, waiting?         how the runtime stands, read as wide as it keeps them
      #   set_buttons(buttons)    the buttons a game names, on the console's controller
      #   power_on                what is done before the first frame, past the buttons held
      #   read_fault              what the runtime kept of a fault: [code, list's place, first, second]
      #   picture_now(camera)     the emulator's picture, as a Picture
      #   screen_forced_off?      for a console whose run of no frames ends before the first
      #                           picture (#ends_before_first_picture?): whether the console has its
      #                           screen switched off now
      #   read_picture_drawn, picture_of_pass
      #                           for a console whose picture is read as the game waits (optional)
      #   record_moment, finish_after_halt
      #                           the moment of a pass, and the end of a game that halted
      #
      # and whatever else the interpreter answers that its console can (the sound, the clock).
      class CartridgeHeadlessRun
        CannotAnswer = RunComparison::CannotAnswer
        Moment = RunComparison::Moment

        # How many frames a pass may take before the game is taken to be stuck.
        LONGEST_PASS_FRAMES = 600

        # How many frames of one pass may be spent waiting for a sound to end
        # (#waiting_for_recording?), which are not counted with the rest: longer than a recording
        # lasts in any console's sound memory.
        LONGEST_SOUND_WAIT_FRAMES = 6000

        # The picture at one moment of a run, read the way the interpreter's screen is: #pixel gives
        # the colour at (x, y), nil off the screen, #shown every pixel row by row. #camera_x and
        # #camera_y are where the view sits over a painted picture (nought on a tiled screen, as the
        # interpreter's are).
        Picture = Data.define(:shown, :width, :height, :camera_x, :camera_y) do
          def pixel(x, y) = on_screen?(x, y) ? shown[(y * width) + x] : nil
          def stored_pixel(x, y) = pixel(x, y)
          def to_a = shown.dup

          private

          def on_screen?(x, y) = x.between?(0, width - 1) && y.between?(0, height - 1)
        end

        # Defines a method for each of +names+ that refuses by name: a question the interpreter
        # answers and this console's run cannot yet. Each is written out as a plain method, not
        # made from a block, so a test in a Ractor can call it.
        def self.refuses(*names)
          names.each do |name|
            class_eval("def #{name}(*, **, &) = refuse_unanswered!(:#{name})", __FILE__, __LINE__)
          end
        end

        attr_reader :vars, :moments, :rom, :save

        def initialize(save: SaveImage.new)
          unless save.is_a?(SaveImage)
            raise ArgumentError, "save: must be a VBlank::IR::SaveImage. To make an empty save memory, " \
                                 "write VBlank::IR::SaveImage.new."
          end

          @save = save
          @held = []
          @vars = {}
          @lists = {}
          @sprites = []
          @declared_lists = []
        end

        include Reference::ReadingBack
        include InterpreterSoundQuestions

        # A part pull is a keyword (`hold(l2: 40)`), held from IR::Buttons::HELD_FROM: a console's pad
        # is all or nothing.
        def hold(*buttons, **pulls)
          @held = on_controllers(pulls.empty? ? buttons : [*buttons, pulls])
          self
        end

        def input_each_frame(&block)
          @input_script = block
          self
        end

        # The buttons of each pass, for a run told them by pass and not by frame: +presses+[0] is
        # what the second pass takes, and the first takes the ones held from power-on. Each pass
        # takes its own however many frames the passes take, and #pass_with_other_buttons says of
        # any pass that did not.
        def input_each_pass(presses)
          @pass_presses = presses
          self
        end

        # The buttons pass +pass+ takes, on a run told them by pass (#input_each_pass).
        def buttons_of_pass(pass)
          return @held if pass == 1

          on_controllers(@pass_presses.fetch(pass - 2, []))
        end

        # The first of the first +passes+ passes in which the runtime held other buttons than the
        # pass was to take, as [pass, buttons told, buttons held], or nil. Only on a run told them
        # by pass.
        def pass_with_other_buttons(passes)
          return unless @pass_presses

          @buttons_held.keys.sort.each do |pass|
            next if pass > passes

            told = buttons_compared(buttons_of_pass(pass))
            held = buttons_compared(@buttons_held[pass])
            return [pass, told, held] unless told == held
          end
          nil
        end

        # The number of the last pass the run read, which is the pass before the one it stopped in.
        def last_pass_found = @last_pass_found

        def each_vblank(&block)
          @on_vblank = block
          self
        end

        # The picture the run ended on, or the one at the frame boundary an input script or a
        # watching block is asked at.
        def screen = @screen

        # The cartridge made from +program+, before anything is played: a checked run builds it first of
        # all, so whatever the lowering does not make is raised before the interpreter plays a frame of a
        # game it could never be held to.
        def build(program)
          @rom = cartridge_builder.build(program, title: "CHECKED")
          @built_for = program
          @rom
        end

        # Plays +program+ for +frames+ frames — as many as the interpreter plays when it is not told
        # — or until it halts. Gives back self.
        def run(program, max_steps: nil, frames: nil)
          raise RunComparison::AsksTheInterpreter, "a step budget (`max_steps:`)" if max_steps

          build(program) unless @built_for.equal?(program)
          # What a test held before the run is checked too, once the console is known.
          IR::Buttons.refuse_keys_without_keyboard!(@held, program.described_console)
          @places = @rom.built
          @drawn_sprites = SpriteNames.new(program)
          @declared_lists = program.walk.select { |node| node.kind == :list_new }.map(&:name).uniq
          @frames_took = {}
          @deciding = false
          @decided = nil
          @buttons_held = {}
          @last_pass_found = 0
          @moments = []
          @passes_missed = []
          @moments_read_late = []
          @vars = {}
          @lists = {}
          @sprites = []
          @music_playing = nil
          start_run(program)
          play(frames || Reference::DEFAULT_FRAMES)
          self
        end

        # A variable's stored number; #var and #[] give the game's (Reference::ReadingBack).
        def raw_var(name) = @vars.fetch(name, 0)

        # The program the last #run played.
        private def read_program = @built_for

        def stopped_at_budget? = false

        # The passes the run never read, by number: each one ended and went on to the next without the
        # game being found waiting at its end, so it has no moment, and the moments after it keep the
        # numbers the runtime counted them by. A console whose runtime can go on without waiting (the
        # Super Nintendo's, in a pass that ends inside the blank) leaves these; a checked run, which
        # must compare every pass, builds its cartridge so that none is left (#cartridge_builder).
        attr_reader :passes_missed

        # The passes whose moment was read only after the next pass was shown, by number
        # (#record_moment_read_late): their sounds were counted late. None in a game that keeps up.
        attr_reader :moments_read_late

        # Which song is playing, by its name, or nil for none (Reference#music_playing), as the
        # console's player kept it on the frame the run's picture is.
        attr_reader :music_playing

        # How many frames each pass answered for, by the pass's number, as the interpreter is told
        # it (Reference#frames_each_pass): one, for a game that keeps up.
        def frames_took(pass) = @frames_took.fetch(pass, 1)

        # The frames of every pass the run has played, which is where the interpreter's run ends,
        # since it is told each pass's frames: a frame the cartridge shows after that is one the
        # interpreter never plays.
        def frames_through_last_pass = @frames_took.values.sum

        # What it drew at the moment the run ended, as the interpreter gives it (Reference#sprites):
        # every sprite, back to front, or the ones the game declared as +name+.
        def sprites(name = nil) = name ? @drawn_sprites.rows_named(@sprites, name) : @sprites
        def sprites_by_depth = sprites # A console's sprite table holds them that way round

        # How many frames the cartridge spent setting up before the one its first pass was shown in, as
        # the interpreter is told it (Reference#frames_setting_up, CartridgeCheck#prepare_interpreter):
        # the count the console's runtime keeps one more, so nought is not counted yet, which its run reads
        # into @setting_up. None before the first pass is shown, and none on a cartridge that counts none.
        def setting_up_counted = [(@setting_up || 0) - 1, 0].max

        # The rest of what the interpreter answers that no console's run can, each refused by name.
        refuses :peak_voices, :sound_drops, :sound_owners, :sound_places, :frame, :log, :screen_mode, :buffered, :volume_of,
                :level_of, :loudness_by_voice, :recording_places, :write_save_copy, :write_save_vars, :full_depth_sound,
                :play_as_match, :mix_seed_after_setup, # A cartridge's random numbers start where its build put them
                # What a test's play reads of the interpreter's own screen and sound
                :placed_sprites, :sprite_layer_off?, :picture_in_blocks?, :crowded_rows, :crowded_row_messages, :sounds_started,
                # What a checked run reads of the interpreter it holds a cartridge to
                :on_voice_start, :own_sounds_at_run_end, :level_writes, :sound_call_in_stopped_pass?, :play_sound_past_run_end, :fog_faces_with,
                :timed_audio # A cartridge's sound is held to the interpreter by its log and its chip, not sample by sample

        # Two the interpreter is told rather than asked, and no console's run will ever take.
        def frames_each_pass(&) = raise(RunComparison::AsksTheInterpreter, "for a pass to take several frames (`frames_each_pass`)")
        def frames_setting_up(*) = raise(RunComparison::AsksTheInterpreter, "how many frames setting up takes (`frames_setting_up`)")
        def play_sound_through_stopped_pass(*)
          raise RunComparison::AsksTheInterpreter, "to play the sound on through the pass it stops in (`play_sound_through_stopped_pass`)"
        end
        def prepare_run(*, **)
          raise RunComparison::AsksTheInterpreter, "to set a run up apart from playing it (`prepare_run`)"
        end
        def fill_faces_with(*) = raise(RunComparison::AsksTheInterpreter, "to fill faces by a console chip's rules (`fill_faces_with`)")
        def draw_places_with(*) = raise(RunComparison::AsksTheInterpreter,
                                        "to draw places by a console's own rules (`draw_places_with`)")
        def fill_columns_with(*) = raise(RunComparison::AsksTheInterpreter,
                                         "to fill columns by a console chip's rules (`fill_columns_with`)")
        def mix_see_through_with(*) = raise(RunComparison::AsksTheInterpreter,
                                            "to mix a see-through layer by a console chip's rules (`mix_see_through_with`)")
        def show_poses_instead = raise(RunComparison::AsksTheInterpreter,
                                       "to draw poses as a console chip shows them (`show_poses_instead`)")

        # Which player the person at this machine is. A cartridge is never one machine of a match:
        # its person is always the first player, so that is the one answer it takes.
        def local_player=(player)
          return if player == 1

          raise RunComparison::AsksTheInterpreter, "for the person at this machine to be player #{player} (`local_player=`)"
        end

        # A file handed to the game as it starts (IR::StartFile). A cartridge holds its own data and is
        # never handed one; a cartridge build refuses a program that reads one.
        def hand_file(_bytes)
          raise RunComparison::AsksTheInterpreter, "for the game to be handed a file as it starts (`hand_file`), " \
                                                   "which a cartridge never is"
        end

        private

        def refuse_unanswered!(name)
          refuse_question!("the #{kit.title} lowering cannot answer `#{name}` yet, which this test asks the " \
                           "interpreter. Say `skip_on_#{kit.name}` in this one test.")
        end

        # Raises CannotAnswer with +message+: every question this run cannot answer is refused here, so
        # a test kit can make each one a skip (Testing::CartridgeCheckedPlayer).
        def refuse_question!(message) = raise(CannotAnswer, message)

        # What a console's run sets up for itself as a run starts, past what every one does.
        def start_run(_program) = nil

        # The console's lowering, made ready to build the cartridge played, as a game is built.
        def cartridge_builder = kit.lowering.new

        # Where each of the runtime's names is kept.
        def runtime = kit.lowering::Runtime

        # The save memory goes in as the file the emulator keeps a cartridge's battery-backed memory
        # in, and what the run left there comes back into the same image when the console is off
        # again — so one image handed to two runs is a power cycle, as it is for the interpreter.
        # The image takes the program's save memory first, as the interpreter's does, so its size
        # is the cartridge's (a Super FX cartridge's 64K, not the 32K an image starts as).
        def play(frames)
          program = @rom.built.source_program
          saves = SaveLayout.named_by?(program)
          refuse_power_cut! if saves
          @save.use_memory!(program) if saves
          Diagnostics::Emulator.with_cartridge(@rom, file_name: "game#{kit.description.extension}",
                                                     save: (@save if saves)) do |core, save_as_it_stands|
            @core = core
            @save_as_it_stands = save_as_it_stands
            power_on
            play_passes(frames)
          ensure
            @core = nil
          end
        end

        def refuse_power_cut!
          return unless @save.power_left

          raise RunComparison::AsksTheInterpreter, "for the power to be cut after #{@save.power_left} steps"
        end

        # Pass by pass until +frames+ have ended or the game stops: each pass's numbers when the game
        # is found waiting at its end, its picture once the screen shows it. The interpreter, told
        # to play +frames+ frames, plays one pass more and stops as that one ends, without a frame
        # boundary for it: the end of the run is that pass.
        #
        # Each pass is named by the runtime's count (#passes). One found waiting further on than the
        # pass after the last one read means the passes between ended without being found waiting
        # (#passes_missed).
        def play_passes(frames)
          pending = nil # [pass, variables, lists, sprites, sounds, camera] whose picture is not on the screen yet
          held_picture = nil # pending's picture as last shown, while its moment was not ready
          last_read = 0
          waited = 0
          waited_for_sound = 0
          loop do
            play_frame
            write_last_pass(frames)
            note_running_pass_buttons(last_read)
            if waiting_for_recording?
              waited_for_sound += 1
            elsif !stopped_mid_frame? && !starting?
              waited += 1
            end
            refuse_stuck_game!(last_read + 1) if waited > LONGEST_PASS_FRAMES || waited_for_sound > LONGEST_SOUND_WAIT_FRAMES
            # A pass's moment is taken while its picture is shown. One not ready by then (its sound
            # counted only after the next pass is shown: #moment_ready?) is taken once it is, with
            # the picture as last shown, and noted (#record_moment_read_late). The picture is the
            # frame's, so a run stopped part way through one waits for its end.
            if stopped_mid_frame?
              nil
            elsif pending && pass_on_screen?(pending.first) && !moment_ready?(pending.first, frames)
              held_picture = picture_of_pass(*pending[5, 2])
            elsif pending && (pass_on_screen?(pending.first) || held_picture) && moment_ready?(pending.first, frames)
              pass, variables, lists, @sprites, sounds, camera, drawn = pending
              on_screen = pass_on_screen?(pass)
              picture = on_screen ? picture_of_pass(camera, drawn) : held_picture
              record_moment_read_late(pass) unless on_screen
              pending = held_picture = nil
              @music_playing = @song_at_pass_end
              return record_moment(:end, variables, lists, picture, sounds) if pass > frames

              record_moment(pass, variables, lists, picture, sounds)
            end
            case state
            when runtime::Frame::HALTED
              @music_playing = read_music_playing
              return finish_after_halt
            when runtime::Frame::WENT_WRONG then raise_cartridge_fault!
            end
            next unless pending.nil? && pass_found?(last_read)

            missed = ((last_read + 1)...passes).to_a
            @passes_missed.concat(missed)
            last_read = @last_pass_found = passes
            note_buttons_held(passes)
            pending = [passes, read_variables, read_lists, read_sprites, read_sounds, read_camera, read_picture_drawn]
            @song_at_pass_end = read_music_playing
            pass_taken(passes)
            if ends_before_first_picture?(frames)
              @music_playing = @song_at_pass_end
              return end_before_first_picture(*pending[1..5])
            end

            # The pass before this one, and every one missed (the last of which is that pass), as far
            # back as the runtime keeps their frames.
            [*missed, passes - 1].uniq.last(runtime::Frame::STEPS_KEPT).each { |pass| note_frames_took(pass) if pass.positive? }
            mark_last_pass_taken if passes == frames
            hold_at_last_pass if passes > frames
            waited = waited_for_sound = 0
            @deciding = passes <= frames
            first_pass_ended if passes == 1
          end
        end

        # Whether the game is found at the end of a pass not read yet: waiting for the next frame, past the
        # last one read (+last_read+).
        def pass_found?(last_read) = waiting? && passes > last_read

        # Whether the last #play_frame stopped before its frame ended, at the end of a pass (a console
        # that stops its emulator there says so).
        def stopped_mid_frame? = false

        # Whether the console is still starting the program, so that none of the game's code has
        # run and the frame is no pass's.
        def starting? = false

        # Whether the program is waiting for a sound to end before it goes on, which takes as long
        # as the sound does. No console's program here waits so, unless its run says how to tell.
        def waiting_for_recording? = false

        # Whether the picture of +pass+, taken at its end, is on the screen now.
        def pass_on_screen?(pass) = shown_pass == pass

        # The pass numbered +pass+ has been read: a console whose program holds each pass for the reader
        # lets it go on.
        def pass_taken(_pass) = nil

        # Whether the moment of +pass+, shown now, can be read yet: a console whose runtime counts
        # a pass's sounds after its wait waits for the count.
        def moment_ready?(_pass, _frames) = true

        # The moment of +pass+ was ready only after the next pass was shown, so it is kept among
        # #moments_read_late. A console whose sounds are counted by a processor of its own notes it
        # as that processor's lateness instead.
        def record_moment_read_late(pass) = @moments_read_late << pass

        # Whether a run of +frames+ ends as the first pass does, before anything is shown.
        def ends_before_first_picture?(_frames) = false

        # A run of no frames, on a console whose runtime turns the screen on only as the first pass is
        # shown, ends as that pass does, and the game goes no further. The picture is the one the
        # console shows then. Where the console really has its screen switched off
        # (#screen_forced_off?), that is the interpreter's picture of a display switched off, plain
        # white (Reference::Framebuffer::HELD_OFF). Anything else is reported as shown, so a runtime
        # that lets the screen come on while it sets up disagrees with the interpreter.
        def end_before_first_picture(variables, lists, sprites, sounds, camera)
          hold_at_last_pass
          @sprites = sprites
          record_moment(:end, variables, lists, picture_before_first_pass(camera), sounds)
        end

        def picture_before_first_pass(camera)
          shown = picture_now(camera)
          return shown unless screen_forced_off?

          shown.with(shown: Array.new(shown.shown.size, Reference::Framebuffer::HELD_OFF))
        end

        # What is read once the first pass has ended.
        def first_pass_ended = nil

        # How many entries the sound log held as the game was found waiting, and where the camera
        # put the view: none and nowhere, for a console's run that reads neither then.
        def read_sounds = 0
        def read_camera = nil

        # The picture a pass drew, read as the game was found waiting at the pass's end, for a console
        # whose program draws straight into the picture shown, where by the time the pass is on the
        # screen the next pass may have drawn over it. Nil for a console whose picture is read once the
        # pass is shown (#picture_now).
        def read_picture_drawn = nil

        # The picture of a pass, once it is on the screen: +camera+ and +drawn+ as they were read while
        # the game waited (#read_camera, #read_picture_drawn).
        def picture_of_pass(camera, _drawn) = picture_now(camera)

        # The buttons are decided a screen frame at a time, numbered as the runtime counts the
        # frames it draws, since the runtime reads them in the screen's interrupt on every one —
        # so a pass that spans several frames reads each of them, as the interpreter's does. They
        # are decided from the first pass's end: until then they are the ones held from power-on.
        def decide_buttons
          return unless @deciding
          return give_buttons_by_pass if @pass_presses

          frame = next_screen_frame
          return if frame == @decided

          @decided = frame
          set_buttons(buttons_sent(frame))
        end

        # Puts on the controllers the buttons of the pass the game takes them for next.
        def give_buttons_by_pass = set_buttons(buttons_of_pass(pass_to_give))

        # The pass whose buttons the controllers must hold now. A runtime takes a pass's buttons
        # where the wait before it ends, so until then it is the pass about to start: while the game
        # waits, and while the pass that just ended still has work to do before it waits, known by
        # that pass not being shown yet. Past that it is the pass after the one the game runs.
        def pass_to_give = waiting? || shown_pass < passes ? passes + 1 : passes + 2

        # A runtime takes a pass's buttons where the wait before it ends and keeps them through the
        # pass, so they are noted while the pass runs, where the reader finds it running, and else
        # as the reader finds it ended. The first note of a pass is the one that stands.
        def note_buttons_held(pass)
          @buttons_held[pass] ||= buttons_held_now if @pass_presses
        end

        def note_running_pass_buttons(last_read)
          return unless @pass_presses && last_read.positive? && !stopped_mid_frame?

          note_buttons_held(last_read + 1) if !waiting? && passes == last_read
        end

        # The names of the buttons the runtime holds for the pass it runs, read from the words it
        # keeps them in, a word a player and a bit a button in IR::Buttons's order (#held_words).
        def buttons_held_now = buttons_named(held_words)

        # The names of the buttons set in +words+, a word a player.
        def buttons_named(words)
          @players_held = words.size
          words.each.with_index(1).flat_map do |word, player|
            IR::Buttons::NAMES.each_with_index.filter_map do |name, bit|
              IR::Buttons.name_for(name, player) if word[bit] == 1
            end
          end
        end

        # +buttons+ as the two sides are compared: the ones the game reads of the controllers the
        # build reads, in one order. A runtime need not keep a button the game never asks about.
        def buttons_compared(buttons)
          players = (1..@players_held)
          read = IR::Buttons::NAMES.select { |name| buttons_read.include?(name) && kit.description.buttons.include?(name) }
          players.flat_map { |player| read.map { |name| IR::Buttons.name_for(name, player) } } & buttons
        end

        def buttons_read
          asked = @built_for.walk.filter_map { |node| node.button if %i[held pressed pulled].include?(node.kind) }
          return IR::Buttons::NAMES if asked.include?(IR::Buttons::ANY)

          asked.map { |button| IR::Buttons::OTHER_NAMES.fetch(button, button) }
        end

        # The buttons the test's input script gives for +frame+, or the ones held for the whole run.
        def scripted_buttons(frame)
          held = @input_script ? on_controllers(@input_script.call(frame)) : @held
          IR::Buttons.refuse_keys_without_keyboard!(held, @built_for.described_console)
          held
        end

        # +held+ less the buttons of players this console has no controller for. A checked run
        # plays the interpreter with what the cartridge is given, so both sides hear the same.
        def on_controllers(held) = IR::Buttons.within_controllers(held, kit.description.controllers)

        # The buttons sent to the cartridge for +frame+. A checked run keeps a note of each, to play
        # the same ones on the interpreter (CartridgeCheck).
        def buttons_sent(frame) = scripted_buttons(frame)

        # The number of the screen frame the console plays next, as the runtime counts them.
        def next_screen_frame = word(runtime_place(runtime::Frame::FRAMES)) + 1

        # How many frames pass +pass+ took, as the runtime counted them where its wait ended
        # (Frame::STEPS) — read once the game waits at the end of the pass after it. The real
        # number, and not the one the game reads, which is held at IR::Frames::MOST: the music
        # and the buttons take every frame.
        def note_frames_took(pass)
          @frames_took[pass] = byte(runtime_place(runtime::Frame::STEPS) + (pass % runtime::Frame::STEPS_KEPT))
        end

        def read_variables = @places.variables.transform_values { |address| word(address) }

        # The song playing at the frame boundary after the pass, by its name, read as the game waits at
        # the pass's end: the player has not yet taken its step there, so this is the song that step
        # takes up (#next_song_number), which is what the interpreter's player is on at the boundary.
        def read_music_playing
          number = next_song_number or return nil
          IR::Tunes.song_numbered(@built_for, number)
        end

        # The number of the song the player takes up at its next step, in the order declared
        # (IR::Tunes.declared_songs) counted from 1, nought for none; nil for a game with no player.
        # A console whose build plays songs says how its player decides.
        def next_song_number = nil

        # A field of the player's, +bytes+ wide, or nil for a game whose build has no player.
        def music_field(name, bytes)
          place = @places.runtime[name] or return nil
          number_at(place, bytes)
        end

        # The step of a player that keeps the interpreter's fields (Reference::Player#switch_to_wanted_song),
        # each two bytes: the song it named and the one on, how many stops it was asked and has acted
        # on, and a song that played once and ended. One that ended stays quiet while the game names
        # it and has not stopped since; otherwise a song named, or a stop, is taken up.
        def song_taken_up(music)
          playing = music_field(music::PLAYING, 2) or return nil
          named = music_field(music::NAMED, 2)
          stopped = music_field(music::STOPS, 2) != music_field(music::STOPS_SEEN, 2)
          ended = music_field(music::ENDED, 2)
          return 0 if ended.positive? && ended == named && !stopped

          named != playing || stopped ? named : playing
        end

        # Every list as the runtime keeps it: a header (each runtime's Lists sets where in it the
        # capacity, the front and the length are, and how many bytes each is) and its slots, a ring
        # from the front. The slots follow the header, a slot as wide as the list, unless the build
        # placed them elsewhere: a pool's slot list kept in a layout of the console's own
        # (Backends::PoolLayout) has its slot 0 and the bytes from one slot to the next beside its
        # place.
        def read_lists
          layout = runtime::Lists
          field = layout::FIELD_BYTES
          @places.lists.to_h do |name, (address, _capacity, width, _label)|
            capacity = number_at(address + layout::CAPACITY, field)
            front = number_at(address + layout::FRONT, field)
            length = number_at(address + layout::LENGTH, field)
            place = slot_place_of(name, width)
            items = Array.new(length) do |i|
              slot = (front + i) % capacity
              read_slot(address + layout::HEADER + place.at(slot), place.width) / place.scale
            end
            [name, unsigned_list?(name) ? items.map { |item| item & 0xFFFF } : items]
          end
        end

        # Whether the build keeps list +name+ in two-byte slots read back with no sign
        # (NumberRanges#unsigned_half_lists): none, unless the console's run says so.
        def unsigned_list?(_name) = false

        # Where the slots of the list +name+, of +width+ bytes, are after its header: one after another,
        # unless the console's run says a pool's layout placed them otherwise (Backends::PoolLayout).
        def slot_place_of(name, width) = PoolLayout::SlotPlace.new(area: name, offset: 0, stride: width, width: width, scale: 1)

        # A slot of +width+ bytes, read back sign-extended as the interpreter's is.
        def read_slot(address, width)
          raw = number_at(address, width)
          top = 1 << ((8 * width) - 1)
          raw >= top ? raw - (top << 1) : raw
        end

        # The +width+ bytes at +address+ as one number, in the order the console keeps them: lowest byte
        # first, unless the console's processor is big-endian (#big_endian?).
        def number_at(address, width)
          (0...width).sum { |i| byte(address + i) << (8 * (big_endian? ? width - 1 - i : i)) }
        end

        # Whether the console keeps the high byte of a number at the lower address, as the 68000 does.
        # The Game Boy Color's and the Super Nintendo's processors keep the low byte there.
        def big_endian? = false

        def word(address) = IR::Int32.wrap(read32(address))
        def half(address) = number_at(address, 2)

        def runtime_place(name) = @places.runtime.fetch(name)

        # The emulator's picture as a list of 15-bit colours. The emulator writes it into one String
        # this run keeps (the one before it in another), and a picture of the same bytes as the last
        # is the same list again, so a screen that does not change makes nothing new. The list is
        # never changed.
        def shown_colors(width, height)
          @picture_bytes ||= String.new(encoding: Encoding::BINARY)
          @last_picture_bytes ||= String.new(encoding: Encoding::BINARY)
          buffer = @core.video_buffer_into(@picture_bytes)
          return @last_shown if @last_shown && buffer == @last_picture_bytes

          @picture_bytes, @last_picture_bytes = @last_picture_bytes, @picture_bytes
          @last_shown = Array.new(width * height) do |i|
            at = i * 4
            (buffer.getbyte(at) >> 3) | ((buffer.getbyte(at + 1) >> 3) << 5) | ((buffer.getbyte(at + 2) >> 3) << 10)
          end.freeze
        end

        # The last pass the run reads: the game is told to show it and go no further.
        def hold_at_last_pass = write32(runtime_place(runtime::Frame::HOLD), 1)
        # The interpreter stops a run at the boundary after the last pass compared, before it
        # moves its timers on (Frame::LAST_PASS_TAKEN).
        def mark_last_pass_taken = write32(runtime_place(runtime::Frame::LAST_PASS_TAKEN), 1)

        # The same stop, in a build that keeps the last pass by number (LoweringPlan#keeps_last_pass_number?):
        # +frames+, the passes the interpreter reports, written to Frame::LAST_PASS after every frame played,
        # since what the cartridge does as it starts can clear its memory after the first.
        def write_last_pass(frames)
          place = @places.runtime[runtime::Frame::LAST_PASS] or return

          write32(place, frames)
        end

        def passes = word(runtime_place(runtime::Frame::PASSES))
        def shown_pass = read32(runtime_place(runtime::Frame::SHOWN))

        # --- what ReadingBack reads #list, #pool and #game_state from ---

        def list_items(name) = @lists.fetch(name) { @declared_lists.include?(name) ? [] : nil }&.dup
        def list_names = @declared_lists | @lists.keys
        def variables_now = @vars

        # +pass+ is the pass the cartridge had not ended, counted from 1.
        def refuse_stuck_game!(pass)
          raise RunComparison::StuckPass, "The #{kit.title} cartridge did not end pass #{pass} in " \
                                          "#{LONGEST_PASS_FRAMES} frames. The game is stuck in that pass, " \
                                          "so the run stopped it."
        end

        # The game went wrong: the interpreter's words for what went wrong, from what the runtime
        # kept of it.
        def raise_cartridge_fault!
          code, place, first, second = read_fault
          list = @places.lists.find { |_, (address, *)| address == place }&.first
          raise ProgramError, fault_message(code, list, first, second)
        end

        # The sentence for the fault the runtime kept as +code+ (CartridgeFaults), with the two
        # numbers it kept beside it and the list it named, if any.
        def fault_message(code, list, first, second)
          case code
          when CartridgeFaults::INDEX_OUT_OF_RANGE then Faults.index_out_of_range(list, first, second)
          when CartridgeFaults::LIST_FULL then Faults.list_full(list, first)
          when CartridgeFaults::LIST_EMPTY then Faults.list_empty(list, first.zero? ? :back : :front)
          when CartridgeFaults::COPY_TOO_LONG then Faults.copy_too_long(list, first, second)
          when CartridgeFaults::COPY_PAST_TABLE then Faults.copy_past_table(first, second)
          when CartridgeFaults::PICTURE_NOT_THERE then Faults.picture_missing(first, second)
          when CartridgeFaults::DRAW_ORDER_NAMES_NONE then Faults.draw_order_names_none(first, second)
          when CartridgeFaults::STOPPED then Nodes::Stop.words(@built_for, first, read_variables)
          when CartridgeFaults::SOUND_QUEUE_FULL then Faults.too_many_sound_requests(first)
          when CartridgeFaults::SOUND_ROWS_FULL then Faults.too_many_row_requests(first)
          when CartridgeFaults::SAVE_READ_OUTSIDE then Faults.save_outside("read", first, second)
          when CartridgeFaults::SAVE_WRITE_OUTSIDE then Faults.save_outside("wrote to", first, second)
          else console_fault_message(code, first, second)
          end
        end

        # The sentence for a fault only this console's runtime keeps, from what it kept.
        def console_fault_message(code, _first, _second) = "the game went wrong (#{code})"
      end
    end
  end
end
