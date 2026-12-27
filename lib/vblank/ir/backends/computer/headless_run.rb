# frozen_string_literal: true

require "open3"
require "tmpdir"
require "zlib"

module VBlank
  module IR
    module Backends
      module Computer
        # A game run as a program with no window (runtime/rg_headless.c, rg_headless.js,
        # rg_headless.rb), driven and read back through
        # the calls a test makes on Backends::Reference — so a test written against the
        # interpreter can be handed this instead and never know.
        #
        # The program is talked to a frame at a time rather than handed every frame's buttons
        # up front: it prints where the game has got to and asks for the next frame's buttons,
        # and this answers. That is what lets an input script look at the game before it
        # decides, the way the interpreter's does.
        #
        # The class methods read what the program prints, a line at a time, and are the one
        # place that knows how it prints it.
        class HeadlessRun
          # How long the program may take to reach its next frame before it is taken to be stuck:
          # a game that loops without ever waiting for the screen never ends on its own.
          #
          # It is each frame that is timed, and not the whole run. Every frame's answer waits its
          # turn among Ruby's threads, which run one at a time, so a run of many frames beside
          # busy threads takes far longer than the game does, and is not stuck. Nor is it how
          # long the program stays silent: one stuck in a loop can go on printing, a line for
          # every sound it makes on the way round.
          LONGEST_FRAME_SECONDS = 60

          # The picture at one moment of a run, read the way the interpreter's screen is: #pixel
          # gives the colour at (x, y) as the player would see it, nil off the screen, #shown
          # every pixel that way row by row, and #stored_pixel and #to_a as it is STORED — no
          # window moved over the picture and no fade mixed in. #camera_x and #camera_y are where
          # that window sits. #width and #height are the screen's, which is the program's console's.
          Picture = Data.define(:shown, :stored, :width, :height, :camera_x, :camera_y) do
            def pixel(x, y) = on_screen?(x, y) ? shown[(y * width) + x] : nil

            def stored_pixel(x, y) = on_screen?(x, y) ? stored[(y * width) + x] : nil

            def to_a = stored.dup

            private

            def on_screen?(x, y) = x.between?(0, width - 1) && y.between?(0, height - 1)
          end

          # The picture as the window shows it, the whole screen: the game's screen as shown, and
          # where that is shown in a border, the border round it (rg_screen_framed). #pixel is nil
          # off the screen.
          Framed = Data.define(:pixels, :width, :height) do
            def pixel(x, y) = x.between?(0, width - 1) && y.between?(0, height - 1) ? pixels[(y * width) + x] : nil
          end

          # Where the game had got to at one frame boundary (RunComparison::Moment).
          Moment = RunComparison::Moment

          # Raised for something a test asks of the interpreter that the native lowering cannot
          # answer yet — which means the test's file was opted into native runs too early, or
          # the one test wants `skip_on_native`.
          CannotAnswer = RunComparison::CannotAnswer

          # Whose a sounding mixer voice is, as the C prints it (rg_mix_voice_reading's owner).
          GAME_OWNS = 0
          SONG_OWNS = 1
          EFFECT_OWNS = 2

          # The variables printed among +rows+ ("var name value"), by name.
          def self.variables_in(rows)
            rows.grep(/\Avar /).to_h { |row| _, name, value = row.split(" "); [name.to_sym, Integer(value)] }
          end

          # The lists printed among +rows+ ("list", the name, a tab, and the items oldest first), by
          # name. The tab ends the name, which may hold spaces.
          def self.lists_in(rows)
            rows.grep(/\Alist /).to_h do |row|
              name, items = row.delete_prefix("list ").split("\t", 2)
              [name.to_sym, items.to_s.split(" ").map { |item| Integer(item) }]
            end
          end

          # The whole picture printed among +rows+ ("picture" and four hex digits a pixel), which
          # a program prints when it is not writing its pictures to a file.
          def self.picture_in(rows)
            rows.find { |row| row.start_with?("picture ") }.delete_prefix("picture ").scan(/\h{4}/).map { |hex| hex.to_i(16) }
          end

          # Where the window sat over the picture, printed among +rows+ ("camera X Y").
          def self.camera_in(rows)
            rows.find { |row| row.start_with?("camera ") }.split(" ").drop(1).map { |number| Integer(number) }
          end

          # A picture as the one number the program prints for it each frame
          # (RunComparison.picture_check).
          def self.picture_check(shown) = RunComparison.picture_check(shown)

          # How many numbers a second the sound the program makes comes as (RG_SOUND_RATE).
          SOUND_RATE = 48_000

          # Every variable as the run ended, each moment of the run, and the sound log in the
          # interpreter's words (see SoundLog) — which, read from an input script or a watching
          # block, are as they stood at the frame it is asked about. +sound+ is the sound
          # itself, the left speaker's as whole numbers, for a run asked to record it, and
          # +sound_right+ the right speaker's.
          attr_reader :vars, :moments, :audio, :sound, :sound_right

          # The sound log as the run made it, every entry, whatever a test did to #audio: a test may
          # clear that one as it watches, the way it may clear the interpreter's, and this is what
          # the run is compared by. Each moment counts its entries from here.
          attr_reader :audio_played

          # Every entry of the sound log with the moment the program made it at, a Reference::TimedSound
          # each, in moment order, as Reference#timed_audio lists the interpreter's. The program prints the
          # moment before the first entry made there (rg_sound.c's print_sound_moment): the wake's, or for the
          # game's own sound the stamp of the pass that made it, and this works it out on the console's
          # timeline (IR::SoundTimeline).
          def timed_audio
            @timed_played.each_with_index.sort_by { |(placed, _), index| [placed.moment, placed.rank, index] }
                         .map { |(placed, _), _| placed.sound }
          end

          # One timed entry, with its place among those at one moment (Reference::SoundProgram's ranks).
          PlacedSound = Data.define(:moment, :rank, :sound)
          # The rank of each kind of moment the program prints.
          MOMENT_RANKS = { "own" => Reference::SoundProgram::PASS_END_RANK, "here_own" => Reference::SoundProgram::ROW_RANK,
                           "here" => Reference::SoundProgram::ROW_RANK, "blank" => Reference::SoundProgram::BLANK_WAKE_RANK,
                           "timer" => Reference::SoundProgram::TIMER_WAKE_RANK }.freeze

          # Whether the screen the run ended on is tear-free, as the interpreter answers it.
          attr_reader :buffered

          # How many times the run built the whole view again from its scenery and sprites.
          # The interpreter has no such count: it is what a test reads to see that a screen
          # standing still is not rebuilt every frame.
          attr_reader :repaints_painted

          # How many times the run set up a tile as drawn of a background read from the start file
          # for drawing (a tile's row in C, a tile in JavaScript): what a test reads to see that such
          # a tile is not worked out again for every pixel. Nil for a runtime that does not count it.
          attr_reader :drawn_tiles_set_up

          # The picture the run ended on as the window shows it (a Framed): for a game shown in a
          # border, the whole screen with the border round the game's. The interpreter has no
          # window, and plays the game's screen alone.
          attr_reader :framed

          # The save memory the run was handed, holding what the last run left in it.
          attr_reader :save

          # The interpreter's options, so a test makes either the same way. +save+ is the save
          # memory the game starts with (an IR::SaveImage), a new cartridge's unless one is
          # handed over. What a run leaves in its save memory is put back into it, so handing
          # the same one to two runs is the console turned off and on again, as it is for the
          # interpreter.
          def initialize(save: SaveImage.new)
            unless save.is_a?(SaveImage)
              raise ArgumentError, "save: must be a VBlank::IR::SaveImage. To make an empty save memory, " \
                                   "write VBlank::IR::SaveImage.new."
            end

            @save = save
            @longest_frame = LONGEST_FRAME_SECONDS
            @held = []
            @vars = {}
            @lists = {}
            @declared_lists = []
            @mix_slices = []
            @mixing = []
            @chiming = []
            @mix_peak = 0
            @mix_drops = [0, 0]
            @audio = []
            @audio_played = []
            @timed_played = []
            @sound_at = nil
            @sprites = []
          end

          # #list, #pool and #game_state, answered from what the program printed as the
          # interpreter answers them from what it holds.
          include Reference::ReadingBack
          include InterpreterSoundQuestions

          # Buttons held down for the whole run, replacing any held before. An input script
          # (#input_each_frame) decides instead when there is one. A part pull is a keyword
          # (`hold(l2: 40)`, Reference#hold). Gives back self.
          def hold(*buttons, **pulls)
            @held = pulls.empty? ? buttons : [*buttons, pulls]
            self
          end

          # Give the program +seconds+ to reach each frame before it is stopped, in place of
          # LONGEST_FRAME_SECONDS. This player's own, for a test of the limit itself. Gives back
          # self.
          def allowing_each_frame(seconds)
            @longest_frame = seconds
            self
          end

          # Keep the sound the run makes, for #sound to give back — every voice, or +only+ one of
          # them by the console's count (1 and 2 the square voices, 3 the wave voice, 4 the noise
          # voice), which is how one voice is heard at a time. Gives back self.
          def recording_sound(only: nil)
            @records_sound = true
            @heard_voice = only
            self
          end

          # Start the sound's frame sequencer so its first tick falls +samples+ into the run (1 to
          # 750), where a player's run puts it at 656: the phase the console's own run read, which a
          # check against the console hands over so a note's volume steps fall where the console's
          # do. Gives back self.
          def sequencing_sound_from(samples)
            @sequencer_first_tick = samples
            self
          end

          # Hand each frame's sound over as it is played (#last_frame_samples), for a speaker, and keep
          # none of it for the end of the run. Gives back self.
          def sounding_as_played
            @records_sound = true
            @sounds_as_played = true
            self
          end

          # The sound the frames played since this was last asked made, the left speaker's sample
          # then the right's, a moment at a time. The program writes it as it plays, so it is on
          # its file by the time the program asks for the next frame's buttons.
          def last_frame_samples
            return [] unless @sound_file

            bytes = File.binread(@sound_file, nil, @sound_read) || ""
            @sound_read += bytes.bytesize
            bytes.byteslice(0, bytes.bytesize & ~3).unpack("s<*")
          end

          # Keep no record of each frame, which a checked run compares and a playing of hours has no
          # room for. Gives back self.
          def forgetting_moments
            @forgets_moments = true
            self
          end

          # Give the cartridge a clock reading +time+ at power-on, as the interpreter's #clock_at
          # does, moved on a frame of the console's each frame; +set: false+ is a clock that is
          # there and was never set. A run never told has no clock. Gives back self.
          def clock_at(time, set: true)
            @clock_started = time
            @clock_set = set
            self
          end

          # Hand the program a file as it starts, as the interpreter's #hand_file does: +bytes+, which
          # the program is given as a file of its own (--start-file). Gives back self.
          def hand_file(bytes)
            @handed_file = bytes
            self
          end

          # Write the whole state (runtime/rg_state.h) at the frame boundary after frame +frame+, for
          # #state to give back once the run ends. Gives back self.
          def writing_state_after(frame)
            @state_after = frame
            self
          end

          # The state the run wrote (#writing_state_after), as the text the program wrote.
          attr_reader :state

          # Start from +state+, a state's text, read in at the first frame boundary: the run's frame 1
          # is then the frame after the one the state was written at. Gives back self.
          def starting_from_state(state)
            @state_in = state
            self
          end

          # Drive input that changes over time: the block is called for each frame with its
          # number (1, 2, 3, …) and gives back the buttons held during it. It may read the game
          # (#[], #screen, #sprites) as it stands at the end of the frame before. Gives back self.
          def input_each_frame(&block)
            @input_script = block
            self
          end

          # Watch a run frame by frame, as the interpreter's each_vblank does: the block is called
          # at each frame boundary with the frame's number, once that frame's buttons are
          # decided, and the game reads then (#[], #vars, #screen, #sprites, #audio) as it stood
          # at that boundary. It only watches: the game is waiting for its buttons while the block runs,
          # and nothing it does depends on what the block read. Gives back self.
          def each_vblank(&block)
            @on_vblank = block
            self
          end

          # The picture the run ended on — or, from inside an input script or a watching block,
          # the picture at the frame boundary it is asked about. The program writes each moment's
          # picture to a file, and it is read from there only when somebody asks, so a run nobody
          # watches reads the one it ends on and no other.
          def screen
            @screen ||= @pictures && picture_now
          end

          # The sprites the game last drew, back to front, as the interpreter's #sprites gives
          # them: each row saying whose it is, where, and which of its pictures it shows. Name a
          # sprite and only its rows come back; a name the game has no sprite for is refused in
          # the interpreter's words.
          def sprites(name = nil)
            name ? @drawn_sprites.rows_named(@sprites, name) : @sprites
          end

          # Plays +program+ for +frames+ frames — as many as the interpreter plays when it is not
          # told — or until it halts. Gives back self, as the interpreter's run does. A step
          # budget (+max_steps+) is the interpreter's own and is refused: the C keeps no count of
          # its steps.
          def run(program, max_steps: nil, frames: nil)
            prepare_run(program, max_steps: max_steps, frames: frames).call
          end

          # Does everything #run does before its first frame now, the build of the program it plays
          # among it, and gives back the lambda that plays it. A run stepped from a Fiber
          # (Playthroughs::LoweredGame) calls this outside the Fiber and the lambda inside: a
          # Fiber's stack is small, and reading or building a game's tree takes a call inside a
          # call for each level of it, so all of that must be done here.
          def prepare_run(program, max_steps: nil, frames: nil)
            raise RunComparison::AsksTheInterpreter, "a step budget (`max_steps:`)" if max_steps

            @save.use_memory!(SaveLayout.memory_of(program))
            @read_program = program
            @console = program.described_console
            IR::Buttons.refuse_keys_without_keyboard!(@held, @console)
            @keeps_save = Saving.named_by?(program)
            @vars = {}
            @lists = {}
            @declared_lists = program.walk.select { |node| node.kind == :list_new }.map(&:name).uniq
            @mix_slices = []
            @mixing = []
            @chiming = []
            @mix_peak = 0
            @mix_drops = [0, 0]
            @audio = []
            @audio_played = []
            @timed_played = []
            @sound_at = nil
            @screen = nil
            @sprites = []
            @sound_log = SoundLog.new(program, start_file: @handed_file)
            @chip_plays = IR::ChipSounds.of(program, program.described_console)
            @sound_timeline = SoundTimeline.of(program, program.described_console)
            @drawn_sprites = DrawnSprites.new(program)
            executable = headless_program(program)
            playing = lambda do
              play(executable, frames || Reference::DEFAULT_FRAMES)
              self
            ensure
              @save.restore_power # a cut is for one run, as it is for the interpreter
            end
          ensure
            @save.restore_power unless playing # nothing will be played
          end

          # A variable's stored number now — at the end of the run, or, from inside an input script
          # or a watching block, at the frame boundary it is asked at — and 0 for one the program
          # never names. #var and #[] give the game's number (Reference::ReadingBack).
          def raw_var(name)
            @vars.fetch(name, 0)
          end

          # The program the last #run played.
          attr_reader :read_program
          private :read_program

          # What the mixer made and is playing, as the interpreter answers it — at the end of the
          # run, or at the frame boundary a watching block or an input script asks at. Every
          # frame's slice of sound, oldest first; the recordings sounding, a voice each, in the
          # order of the voices; the most that sounded at once; how many plays were dropped; the
          # level a sounding recording of the game's plays at; and how far through its shape the
          # first voice sounding a recording is.
          #
          # A build for a computer mixes a game with a recording of sixteen bits at sixteen
          # (IR::Mixing.full_depth?), so its slices are what the interpreter gives as
          # #full_depth_sound, and the two names give the same slices here.
          def mixed_sound = @mix_slices.dup
          def full_depth_sound = mixed_sound
          # The plays of the sounds an FM chip makes (IR::ChipSounds) still sounding follow the
          # recordings, a voice each.
          def active_samples = @mixing.map { |recording, *| recording_name(recording) } + @chiming.map { |sound| @chip_plays.sounds.keys.fetch(sound) }
          def peak_voices = @mix_peak

          def level_of(name)
            _, _, level, = @mixing.find { |recording, *| recording_name(recording) == name }
            level
          end

          # How loud each sounding voice plays, out of 512, in the same order (Reference#loudness_by_voice).
          def loudness_by_voice = @mixing.map { |_, loudness, *| loudness }

          def sound_drops
            dropped, held = @mix_drops
            Diagnostics::SoundDrops::Reading.new(dropped: dropped, music_held: held, voices: @console.recordings_at_once)
          end

          def volume_of(name)
            _, loudness, = @mixing.find { |recording, _, _, owner| owner == GAME_OWNS && recording_name(recording) == name }
            loudness && VBlank::Audio::Sound::MIX_LEVELS.key(loudness)
          end

          # Whose each sounding voice is, in the same order: :game, [:song, lane], or the sound
          # effect's name and its lane.
          def sound_owners
            @mixing.map do |_, _, _, owner, effect, lane|
              case owner
              when GAME_OWNS then :game
              when SONG_OWNS then [:song, lane]
              when EFFECT_OWNS then [@sound_log.sound_effects.fetch(effect), lane]
              end
            end
          end

          def recording_name(number) = @sound_log.recordings.fetch(number).name

          # The C keeps no count of its steps, so nothing stops a run of it at one: it ends at
          # the frames asked for, or where the game halts. A game only a step budget would stop
          # never reaches the C at all (CheckedRun#refuse_endless_game_without_frames!).
          def stopped_at_budget? = false

          # Whether the cartridge's motor runs on the frame shown now (Reference#motor_on?), as the
          # runtime keeps it: a desktop or web build shakes no gamepad yet, but keeps the motor.
          def motor_on? = @motor_on || false

          # Which song is playing, by its name, or nil for none (Reference#music_playing).
          attr_reader :music_playing

          # The rest of what the interpreter answers, each said by name, so a test asking one meets
          # a sentence saying so rather than a NoMethodError that reads like a typo in the test.
          # test_native_headless_run.rb holds this list to every public method the interpreter
          # has, so one added there and not here fails that test.
          def frame = refuse_unanswered!(:frame)
          def frames_each_pass(&) = raise(RunComparison::AsksTheInterpreter, "for a pass to take several frames (`frames_each_pass`)")
          def frames_setting_up(*) = raise(RunComparison::AsksTheInterpreter, "how many frames setting up takes (`frames_setting_up`)")
          def play_sound_through_stopped_pass(*)
            raise RunComparison::AsksTheInterpreter, "to play the sound on through the pass it stops in (`play_sound_through_stopped_pass`)"
          end
          def fill_faces_with(*) = raise(RunComparison::AsksTheInterpreter, "to fill faces by a console chip's rules (`fill_faces_with`)")
          def fill_columns_with(*) = raise(RunComparison::AsksTheInterpreter,
                                           "to fill columns by a console chip's rules (`fill_columns_with`)")
          def draw_places_with(*) = raise(RunComparison::AsksTheInterpreter,
                                          "to draw places by a console's own rules (`draw_places_with`)")
          def mix_see_through_with(*) = raise(RunComparison::AsksTheInterpreter,
                                              "to mix a see-through layer by a console chip's rules (`mix_see_through_with`)")
          def log = refuse_unanswered!(:log)
          def sound_places = refuse_unanswered!(:sound_places)
          def recording_places = refuse_unanswered!(:recording_places)
          def screen_mode = refuse_unanswered!(:screen_mode)
          def sprites_by_depth = refuse_unanswered!(:sprites_by_depth)
          def write_save_copy(*) = refuse_unanswered!(:write_save_copy)
          def write_save_vars(*) = refuse_unanswered!(:write_save_vars)

          # What a test's play reads of the interpreter's own screen and sound.
          def placed_sprites(*) = refuse_unanswered!(:placed_sprites)
          def sprite_layer_off? = refuse_unanswered!(:sprite_layer_off?)
          def picture_in_blocks? = refuse_unanswered!(:picture_in_blocks?)
          def crowded_rows(*) = refuse_unanswered!(:crowded_rows)
          def crowded_row_messages(*) = refuse_unanswered!(:crowded_row_messages)
          def sounds_started = refuse_unanswered!(:sounds_started)

          # What a cartridge's checked run reads of the interpreter it holds the cartridge to.
          def on_voice_start(*) = refuse_unanswered!(:on_voice_start)
          def own_sounds_at_run_end = refuse_unanswered!(:own_sounds_at_run_end)
          def level_writes = refuse_unanswered!(:level_writes)
          def sound_call_in_stopped_pass? = refuse_unanswered!(:sound_call_in_stopped_pass?)
          def play_sound_past_run_end(**) = refuse_unanswered!(:play_sound_past_run_end)

          # Which player the person at this machine is. A headless program plays no match, and its
          # runtime answers the first player (rg_local_player), so that is the one answer it takes,
          # as a cartridge's run does (CartridgeHeadlessRun#local_player=).
          def local_player=(player)
            return if player == 1

            raise RunComparison::AsksTheInterpreter, "for the person at this machine to be player #{player} (`local_player=`)"
          end

          # To play the game as one machine of a match (Reference#play_as_match). The windowless program is
          # handed no match's seed or players, so it plays the presses alone; a tape of a match plays on
          # the interpreter only (Playthroughs::Tape).
          def play_as_match(**) = refuse_unanswered!(:play_as_match)

          # To add a seed to the game's random numbers once it has set itself up
          # (Reference#mix_seed_after_setup). The game as C is handed one (Native::HeadlessRun); the
          # other windowless programs are not yet.
          def mix_seed_after_setup(_seed) = refuse_unanswered!(:mix_seed_after_setup)

          # Which compiler the program's own language turns its code into machine code with, as the
          # program reports itself before its first frame: :yjit or :none from the Ruby lowering's, and
          # nil from a program that does not report one (C needs none, and node's is always on).
          attr_reader :running_jit

          private

          def refuse_unanswered!(name)
            raise CannotAnswer, "#{lowering_name} cannot answer `#{name}` yet, which this test asks the " \
                                "interpreter. Leave its file interpreter-only, or say `#{skip_helper_name}` in this one test."
          end

          # What a refusal calls this lowering, and the helper a test calls to skip it there. Each
          # build's run names its own.
          def lowering_name = raise(NotImplementedError, "#{self.class} must say what its lowering is called")
          def skip_helper_name = raise(NotImplementedError, "#{self.class} must say which helper skips a test on it")

          # The program a run plays: the game built to run with no window, which prints the same
          # lines whatever it is written in. Each build's run builds its own here.
          def headless_program(_program) = raise(NotImplementedError, "#{self.class} must build the program it plays")

          # How the program at +exe+ is started: the settings it gets besides this process's own,
          # and the command. A program built as C is started as itself; Ruby::HeadlessRun's is a
          # script, started by a Ruby.
          def program_command(exe) = [{}, exe]

          # What the program prints is read a line at a time, so the two big things it makes go
          # to files of their own, in a folder that lasts as long as the run: every moment's
          # picture, written over the one before and read when it is asked for (#screen), and
          # the sound, for a run asked to record it, read back when the program has finished.
          def play(exe, frames)
            Dir.mktmpdir("vblank-run") do |dir|
              File.open(File.join(dir, "picture"), "w+b") do |pictures|
                @pictures = pictures
                @sound_file = File.join(dir, "sound") if @sounds_as_played
                @sound_read = 0
                @pass_buttons = IR::Buttons::PassButtons.new
                play_frames(exe, frames, [*frame_options(pictures.path), *sound_options(dir), *save_options(dir),
                                          *held_options, *clock_options, *start_file_options(dir), *state_options(dir),
                                          *seed_options, *crowd_options])
              end
              @state = read_state_written(dir) if @state_after
              read_sound(File.join(dir, "sound")) if @records_sound && !@sounds_as_played
              @save.replace_with_sav(File.binread(save_file(dir)), from: "The save memory the program wrote") if @keeps_save
            end
          ensure
            @pictures = nil
            @sound_file = nil
          end

          # What the program is told about what it prints each frame.
          def frame_options(picture_path) = ["--picture-out", picture_path]

          # The seed the program adds to the game's random numbers: none, unless a build that takes one
          # was handed one.
          def seed_options = []

          # What a program is told of its crowded rows: nothing, unless a build that counts them was
          # asked to tell (Ruby::HeadlessRun#telling_crowded_rows).
          def crowd_options = []

          def save_file(dir) = File.join(dir, "save")
          def state_file(dir) = File.join(dir, "state")

          # The state the program wrote, refused where the run ended before the frame it was asked
          # to write it after.
          def read_state_written(dir)
            return File.read(state_file(dir)) if File.exist?(state_file(dir))

            raise ArgumentError, "the run ended before frame #{@state_after}, so it wrote no state. Play more frames, or " \
                                 "write the state after an earlier frame."
          end

          # The state written out (#writing_state_after) and read in (#starting_from_state), each
          # through a file beside the run's others.
          def state_options(dir)
            options = @state_after ? ["--state-out", state_file(dir), "--state-out-after", @state_after.to_s] : []
            return options unless @state_in

            path = File.join(dir, "state_in")
            File.binwrite(path, @state_in)
            [*options, "--state-in", path]
          end

          # The program writes the two speakers' samples a moment at a time, the left's first.
          def read_sound(path)
            samples = File.binread(path).unpack("s<*")
            @sound = samples.each_slice(2).map(&:first)
            @sound_right = samples.each_slice(2).map(&:last)
          end

          # A game that names save memory is handed this run's, as the .sav file the program
          # starts from and writes back when it ends (see #play) — and a cut waiting on it, as
          # the step the program's power goes off at.
          def save_options(dir)
            return [] unless @keeps_save

            File.binwrite(save_file(dir), @save.to_sav)
            ["--save", save_file(dir), *(["--save-cut-after", @save.power_left.to_s] if @save.power_left)]
          end

          # The file handed over (#hand_file), written beside the run's other files for the program
          # to read; nothing when none was.
          def start_file_options(dir)
            return [] unless @handed_file

            path = File.join(dir, "start_file")
            File.binwrite(path, @handed_file)
            ["--start-file", path]
          end

          # Buttons held for the whole run are down from power-on, before the game's first
          # statement, as the interpreter's are — and an input script decides only from the first
          # frame on, as the interpreter's does. Each is one line of each connected player's
          # buttons (IR::Buttons::PassButtons), which is what the program reads.
          def held_options
            @held.empty? ? [] : ["--held-from-power-on", @pass_buttons.headless_input_line(@held)]
          end

          # The clock's moment as the program takes it: the date and the hour the Time holds, as
          # seconds from the start of 1970 with no time zone (see IR::Clock.reading), and its part
          # of a second as the ticks of the console the program is built as.
          def clock_options
            return [] unless @clock_started

            said = IR::Clock.moved_on(@clock_started, 0)
            ticks = (said.subsec * @console.cycles_a_second).floor
            ["--clock-at", said.to_i.to_s, ticks.to_s, @clock_set ? "1" : "0"]
          end

          def sound_options(dir)
            return [] unless @records_sound

            ["--sound-out", File.join(dir, "sound"), *(["--sound-voice", @heard_voice.to_s] if @heard_voice),
             *(["--sequencer-first-tick", @sequencer_first_tick.to_s] if @sequencer_first_tick)]
          end

          # The picture in the program's file now, which is the picture of the moment it last
          # printed: every pixel as shown and then every pixel as stored, two bytes each with the
          # low byte first.
          def picture_now
            width = @console.screen_width
            height = @console.screen_height
            each = width * height
            pixels = @pictures.pread(each * 4, 0).unpack("v*")
            unless pixels.length == each * 2
              raise Computer::Error, "the program's picture file holds #{pixels.length} pixels, where two pictures are #{each * 2}"
            end

            Picture.new(shown: pixels.first(each), stored: pixels.last(each), width: width, height: height,
                        camera_x: @camera[0], camera_y: @camera[1])
          end

          # The whole screen in the program's file now, after the two pictures #picture_now reads,
          # for a game shown in a border or given a screen of its own (whose scene may show a smaller
          # one in the middle); the picture as shown for any other.
          def framed_now
            unless @console.bordered? || @console.screen_of_its_own
              return Framed.new(pixels: @screen.shown, width: @screen.width, height: @screen.height)
            end

            width, height = @console.framed_screen_size
            each = width * height
            pixels = @pictures.pread(each * 2, @console.screen_width * @console.screen_height * 4).to_s.unpack("v*")
            unless pixels.length == each
              raise Computer::Error, "the program's picture file holds #{pixels.length} pixels of the whole screen, where it is #{each}"
            end

            Framed.new(pixels: pixels, width: width, height: height)
          end

          def play_frames(exe, frames, options)
            @moments = []
            Open3.popen3(*program_command(exe), frames.to_s, *options) do |stdin, stdout, stderr, waiter|
              @program_out = stdout
              complaint = Thread.new { stderr.read }
              # A program that is stopped has its streams closed under this reader, which is
              # reported where the program is (#next_line) and not a second time from here.
              complaint.report_on_exception = false
              frame = 0
              @buttons_asked = 0
              rows = []
              expect_next_frame
              while (line = next_line(stdout, waiter, exe, frame))
                case line
                when /\Aframe (\d+)\z/ then frame = Integer(Regexp.last_match(1))
                                            rows = []
                when "end" then rows = []
                when /\Ajit (\w+)\z/ then @running_jit = Regexp.last_match(1).to_sym
                when /\Acrowded / then @on_crowded_row&.call(line.delete_prefix("crowded "))
                when /\Asound @ / then @sound_at = parse_sound_moment(line)
                when /\Asound / then @audio_played << @sound_log.entry_from(line)
                                     @audio << @audio_played.last
                                     @timed_played << placed_at_printed_moment(@audio_played.last)
                when "buttons?" then record_frame_and_send_buttons(stdin, frame, rows)
                else rows << line
                end
              end
              refuse_failed_run!(exe, waiter.value, complaint.value)
              record_end(rows)
            ensure
              stop_program(waiter)
            end
          end

          # A moment the program printed: where it is on the console's timeline, its place among the things
          # at that moment (MOMENT_RANKS), and the wake that made it (a Reference::Wake), or nil for the
          # game's own sound.
          PrintedMoment = Data.define(:moment, :rank, :wake)

          # The PrintedMoment of a line "sound @ <kind> <number>" or "sound @ timer <wake> <frame> <distance>".
          def parse_sound_moment(line)
            kind, number, frame, distance = line.split[2..]
            number = Integer(number)
            rank = MOMENT_RANKS.fetch(kind) { raise Computer::Error, "the program printed a sound moment of a kind there is not: #{line}" }
            unless kind == "timer"
              wake = Reference::Wake.blank(number) if %w[here blank].include?(kind)
              return PrintedMoment.new(moment: @sound_timeline.blank(number), rank: rank, wake: wake)
            end

            moment = @sound_timeline.blank(Integer(frame)) + Rational(Integer(distance), @sound_timeline.wake_clock.unit)
            PrintedMoment.new(moment: moment, rank: rank, wake: Reference::Wake.timer(number))
          end

          # +entry+ as a PlacedSound at the moment last printed.
          def placed_at_printed_moment(entry)
            at = @sound_at or raise Computer::Error, "the program logged a sound before it printed the moment of any"

            PlacedSound.new(moment: at.moment, rank: at.rank,
                            sound: Reference::TimedSound.new(moment: at.moment, wake: at.wake, sample: @sound_timeline.sample(at.moment), entry: entry))
          end

          # A frame boundary: the game as it stands is recorded, that frame's buttons are decided,
          # whoever is watching the run is shown the frame, and then the buttons are sent. That
          # is the interpreter's order, and the program is waiting for its buttons throughout, so
          # the picture in its file is this frame's for as long as anybody here can ask for it.
          #
          # The buttons are asked for by how many times they have been read. That is how the
          # interpreter asks its script, by the frame the screen shows (Reference#read_buttons). It is
          # the frame's own number, except in a game whose timer's handler waits: there the frame the
          # handler is held up in is counted and not shown, and the frame it reaches is shown twice,
          # with buttons read each time.
          def record_frame_and_send_buttons(stdin, frame, rows)
            @buttons_asked += 1
            read_state_from(rows)
            @screen = nil
            check = rows.find { |row| row.start_with?("picture-crc ") }.delete_prefix("picture-crc ").to_i(16)
            unless @forgets_moments
              @moments << Moment.new(frame: frame, variables: @vars, picture: check, sounds: @audio_played.size, sprites: @sprites,
                                     collections: game_state.except(:vars), sounding: active_samples, motor: motor_on?)
            end
            buttons = buttons_sent(@buttons_asked)
            @on_vblank&.call(frame)
            stdin.puts(@pass_buttons.headless_input_line(buttons))
            stdin.flush
            expect_next_frame
          end

          # The buttons the test's input script gives for +frame+, or the ones held for the whole run.
          def scripted_buttons(frame)
            held = @input_script ? Array(@input_script.call(frame)) : @held
            IR::Buttons.refuse_keys_without_keyboard!(held, @console)
            held
          end

          # The buttons sent to the program for +frame+. A checked run keeps a note of each, to play
          # the same ones on the interpreter (Computer::Check).
          def buttons_sent(frame) = scripted_buttons(frame)

          # The program has just been started, or handed a frame's buttons: from now it has
          # LONGEST_FRAME_SECONDS to reach the next frame. However long a test's input script
          # took to decide, or its watching block to look, is its own time, and is not counted.
          def expect_next_frame
            @frame_due = Process.clock_gettime(Process::CLOCK_MONOTONIC) + @longest_frame
          end

          def record_end(rows)
            read_state_from(rows)
            @screen = picture_now
            @framed = framed_now
            @buffered = rows.include?("pages 2")
            @repaints_painted = Integer(rows.find { |row| row.start_with?("repaints ") }.split(" ").last)
            set_up = rows.find { |row| row.start_with?("drawn-tiles-set-up ") }
            @drawn_tiles_set_up = set_up && Integer(set_up.split(" ").last)
            @moments << Moment.new(frame: :end, variables: @vars, picture: self.class.picture_check(@screen.shown),
                                   sounds: @audio_played.size, sprites: @sprites, collections: game_state.except(:vars),
                                   sounding: active_samples, motor: motor_on?)
          end

          # Where the game stands, as the program printed it at one moment.
          def read_state_from(rows)
            @vars = self.class.variables_in(rows)
            @lists = self.class.lists_in(rows)
            @sprites = @drawn_sprites.rows_in(rows)
            @camera = self.class.camera_in(rows)
            @motor_on = rows.include?("motor 1")
            @music_playing = song_playing_in(rows)
            read_mix_from(rows)
          end

          # The tune the player is on, as the music feature printed it (rg_music_moment_printed):
          # the number the log names it by, -1 for none. A game without the feature prints nothing,
          # and plays none.
          def song_playing_in(rows)
            row = rows.find { |line| line.start_with?("music_playing ") } or return nil
            # The log numbers songs from nought, so one more is their place counted from 1.
            Tunes.song_numbered(@read_program, Integer(row.delete_prefix("music_playing ")) + 1)
          end

          # What the mixer made and is playing, for a game that mixes recordings (see print_mix in
          # runtime/rg_headless.c): a new slice when one was made since the last moment, and the
          # voices and counts as they stand.
          def read_mix_from(rows)
            slice = rows.find { |row| row.start_with?("mix ") || row == "mix" }
            @mix_slices << slice.split(" ").drop(1).map { |sample| Integer(sample) } if slice
            mixing = rows.find { |row| row.start_with?("mixing") } or return

            chiming = rows.find { |row| row.start_with?("chiming") }
            @chiming = chiming ? chiming.split(" ").drop(1).map { |number| Integer(number) } : []
            @mixing = mixing.split(" ").drop(1).map { |number| Integer(number) }.each_slice(6).to_a
            @mix_peak = Integer(rows.find { |row| row.start_with?("mix_peak ") }.split(" ").last)
            @mix_drops = rows.find { |row| row.start_with?("mix_drops ") }.split(" ").drop(1).map { |number| Integer(number) }
          end

          # --- what ReadingBack reads #list, #pool and #game_state from ---

          # A list the program never reaches has no storage in the C and is not printed, and the
          # interpreter holds it, empty, from power-on: so a list the game declares and the
          # program did not print is empty.
          def list_items(name) = @lists.fetch(name) { @declared_lists.include?(name) ? [] : nil }&.dup
          def list_names = @declared_lists | @lists.keys

          # Every variable the program names. The interpreter holds only the ones a run has
          # written, so a variable the game names and never writes is here, at 0, and not there.
          def variables_now = @vars

          # Stops the program of +waiter+ (the thread Open3 waits for it with) where it is still
          # going. A run can end before its program does, by an error or by whoever plays the game
          # raising in its block. Open3 then closes the program's streams and waits for it to end,
          # for as long as that takes, and node has been seen never to finish ending.
          def stop_program(waiter)
            Process.kill(:KILL, waiter.pid) if waiter.alive?
          rescue Errno::ESRCH
            nil # it ended by itself in the meantime
          end

          # The next line the program printed, or nil once it has finished; a program that has
          # had as long as a frame may take since +frame+, and has not reached the next, is
          # stopped.
          def next_line(stdout, waiter, exe, frame)
            remaining = @frame_due - Process.clock_gettime(Process::CLOCK_MONOTONIC)
            unless remaining.positive? && stdout.wait_readable(remaining)
              stop_program(waiter)
              raise Computer::Error, "#{File.basename(exe)} had not reached the frame after frame #{frame} " \
                                "in #{@longest_frame} seconds, and was stopped"
            end
            stdout.gets&.chomp
          end

          def refuse_failed_run!(exe, status, complaint) = ProgramRun.refuse_unsuccessful_exit!(exe, status, complaint)
        end
      end
    end
  end
end
