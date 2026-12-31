# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class SNES
        # A Super Nintendo cartridge played in the emulator with nobody watching, driven and read back
        # through the calls a test makes on Backends::Reference (CartridgeHeadlessRun says how a pass
        # is read). Each frame starts with the vertical blank before it, and stops as the next blank
        # begins, so a pass's picture is copied to the console at the start of the frame that shows
        # it. What is the Super Nintendo's own: its work RAM read by offset, the sound log the
        # cartridge keeps and the sound unit's registers, the recordings sounding, a picture held
        # within a step for a see-through layer, and a run of no frames ending before the screen is
        # on.
        class HeadlessRun < CartridgeHeadlessRun
          include RunEndPlaces
          # A picture held within a step of each channel, the picture of a Moment for a game with a
          # layer half see-through (Lowering::Picture#refuse_unmade_see_through!). The console adds
          # the two sides' 5-bit channels and halves the sum; the interpreter widens both to eight
          # bits, mixes them and narrows the mix back, which comes out a step higher for some pairs
          # (31 over 30 among them). So a pixel the interpreter mixed is held within a step of each
          # channel, and every other pixel exactly: the step belongs to the mix, and a fade or a
          # colour a step out anywhere else is a fault. A layer shown whole where it should be
          # halved, a pixel out of place or a wrong colour is many steps out. The pixels are kept
          # packed, two bytes each, as a check number reads them (RunComparison.picture_check).
          # +mixed+, on the interpreter's side only, is a byte a pixel: 1 where it mixed.
          #
          # Two pictures a step apart are equal, so all that #hash can use of a picture is its size.
          NearPicture = Data.define(:packed, :mixed) do
            def self.of(shown, mixed = nil) = new(packed: shown.pack("v*"), mixed: mixed&.pack("C*"))

            # Whether two 15-bit colours are within a step of each other in each channel.
            def self.within_one_step?(mine, theirs) = [0, 5, 10].all? { |at| (((mine >> at) & 31) - ((theirs >> at) & 31)).abs <= 1 }

            def ==(other)
              return false unless other.is_a?(NearPicture) && other.packed.bytesize == packed.bytesize
              return true if other.packed == packed

              near = mixed || other.mixed
              return false unless near

              packed.unpack("v*").zip(other.packed.unpack("v*"), near.bytes).all? do |mine, theirs, was_mixed|
                mine == theirs || (was_mixed == 1 && NearPicture.within_one_step?(mine, theirs))
              end
            end

            alias_method :eql?, :==

            def hash = packed.bytesize.hash

            # The check number the picture has held exactly, for #torn_frames.
            def check = Zlib.crc32(packed)
          end

          # What a Moment holds of the picture +shown+: its check number, or for a game with a
          # see-through layer (+near+) the picture itself (NearPicture), with which pixels were
          # +mixed+ where the interpreter marks them.
          def self.moment_picture(shown, near, mixed = nil) = near ? NearPicture.of(shown, mixed) : RunComparison.picture_check(shown)

          # Whether +program+'s pictures are held within a step (NearPicture).
          def self.near_pictures?(program) = !SeeThrough.layers(program).empty?

          # A count the cartridge keeps in two bytes (the sound program's wakes and log, the marks
          # sent), read as the whole count it stands for: past 65,535 the two bytes start again from
          # nought, and the reader keeps counting.
          module SixteenBitCount
            module_function

            # The whole count +word+ stands for, read on from +total+, never behind it.
            def forward(total, word) = total + ((word - total) & 0xFFFF)

            # The whole count +word+ stands for nearest +total+, ahead of it or behind.
            def nearest(total, word) = total + (((word - total + 0x8000) & 0xFFFF) - 0x8000)
          end

          # By the number of each drawing that kept a sprite to its old pose, the sprites it kept
          # and the number of the picture each was shown with (#read_pose_waits).
          attr_reader :waits_noted

          # What the built cartridge tells of the sprites it keeps to rooms
          # (Lowering::PoseRooms::Rooms), or nil for none.
          def built_rooms = @places.pose_rooms

          # +watch_picture+ reads the picture after every frame the console draws, not only at the
          # end of each pass, to find which were all black (#black_frames). It is a whole screen
          # read each frame, so only a test that asks for it pays for it.
          def initialize(save: SaveImage.new, watch_picture: false)
            super(save: save)
            @watch_picture = watch_picture
          end

          # For a run made with +watch_picture+: the block is handed every frame the console draws,
          # as its pixels in rows, for a test of a frame that falls between two passes.
          def each_frame_drawn(&block)
            @frame_watcher = block
            self
          end

          # A Super Nintendo cartridge has no rumble motor, so it never runs (Reference#motor_on?).
          def motor_on? = false

          # The sound log up to the moment the run ended, or the one at the frame boundary a watching
          # block is asked at, in the interpreter's words (the build's sound_entries, by the number the
          # cartridge's own log keeps: Runtime::Sound, read as Music.interpreter_entry). It is the
          # test's to clear as it watches, as the interpreter's is: what comes after is added to what
          # the test left.
          def audio
            @audio.concat(in_interpreter_words(@logged_entries[@audio_handed...@sounds])) if @sounds > @audio_handed
            @audio_handed = [@audio_handed, @sounds].max
            @audio
          end

          # The sound log up to the moment the run ended, every entry, whatever a test did to #audio.
          def audio_played = in_interpreter_words(@logged_entries.take(@sounds))

          # Every entry the cartridge logged, past where the run ended too.
          def whole_audio = in_interpreter_words(@logged_entries)

          # How many wakes the sound program ended after the next blank's words to it had begun
          # (Runtime::SoundProgram::WAKES_LATE), as it counted them at the last pass read: each took
          # more than its frame, by however little. None for a game whose sound is not on the program.
          # Public for the sound program's cost tests, which hold a wake's key-ons to the sum of one
          # that started at its blank, so only where no wake before it ran late.
          def wakes_ended_late = @wakes_ended_late || 0

          # Every entry the cartridge logged, as it logged them: the same as #whole_audio but that a
          # stop names the tune it stopped ([:stop_music, name], Music.stop_entry), which the
          # interpreter's log does not say and the writes the stop means depend on.
          def audio_as_logged = @logged_entries.dup

          # The S-DSP's 128 registers as the emulator held them each time the game was found waiting
          # at a pass's end, each with how many entries the sound log held then: [entries, registers],
          # oldest first — what the sound unit was really told, for a checked run to hold to the
          # interpreter's sound log as far as those entries (DSPWrites.after). Empty for a game that
          # makes no sound.
          attr_reader :dsp_reads

          # For each of #dsp_reads, how many wakes the sound program had finished, or nil in a game
          # whose sound is not on it.
          attr_reader :dsp_read_wakes

          # At each of #dsp_reads, the ways (DSPWrites::OWN_SOUND_WRITE_SETS) of the game's own
          # sounds that the sound unit had yet to make (#own_sounds_unmade).
          attr_reader :own_sounds_unmade_each_read

          # At each of #dsp_reads, how many entries the console had logged as the pass before the
          # one then waiting ended: those after are the sounds of the pass just ended.
          attr_reader :console_logged_before_each_read

          # The game's own sounds one pass asked for, as the console logged them: the pass's number,
          # the blank that ended it and the log's entries. The pass is nil for the one the run ended
          # in, halted or past the last frame asked for, whose sounds the interpreter's log holds
          # too. No wait of its ends where the run reads, so its blank is the one after the marks
          # the console had sent as it logged the sounds (nil where it asked for none).
          OwnSoundsAsked = Data.define(:pass, :blank, :entries)

          # Each pass the run played that asked for a sound of the game's own (OwnSoundsAsked), in
          # order.
          def own_sounds_asked
            from = 0
            asked = @pass_reads.keys.sort.take_while { @last_pass_read && it <= @last_pass_read }.map do |pass|
              read = @pass_reads.fetch(pass)
              entries = own_sound_entries(from...read.logged)
              from = read.logged
              OwnSoundsAsked.new(pass: pass, blank: read.marks, entries: entries)
            end
            if @stopped_pass || @halted
              numbers = from...(@stopped_pass&.logged || @cpu_entries.size)
              first = numbers.find { DSPWrites.own_sound_write_set(@cpu_entries[it]) }
              asked << OwnSoundsAsked.new(pass: nil, blank: (@cpu_marks[first] + 1 if first), entries: own_sound_entries(numbers))
            end
            asked.reject { it.entries.empty? }
          end

          # Every write the sound unit made to the S-DSP (SoundStamps#dsp_writes). Public so a test
          # can stand in a cartridge that writes a sound of its own wrong or late.
          def sound_unit_writes = @stamps.dsp_writes

          # The turns blank +number+ sent for a sound of the game's own
          # (SoundStamps#own_sound_turns). Public so a test can stand in a cartridge that sends one
          # late.
          def own_sound_turns(number) = @stamps.own_sound_turns(number)

          private def own_sound_entries(numbers)
            @cpu_entries[numbers].select { DSPWrites.own_sound_write_set(it) }
          end

          # The wake that made each entry of the sound log, in order, nil for one the console made,
          # in a game whose songs play on the sound program.
          attr_reader :logged_wakes

          # The key-on bits of the commands still listed at each of #dsp_reads (Runtime::Strikes.key_ons_listed): a
          # listed key-on may show in KON at the next read, and not before it is struck.
          attr_reader :listed_key_ons_each_read

          # For each of #dsp_reads, the register written by a command the sound unit had not yet
          # taken (#unanswered_command, #register_last_sent), or nil.
          attr_reader :register_on_way_each_read

          # The registers as the run ended.
          def dsp_registers = @dsp_reads.last&.last

          # The registers this moment, for a test watching from #each_vblank. #dsp_registers keeps only
          # what it read with the sound queue empty, and a tune striking chords can keep the queue full
          # for many frames while the chip goes on changing.
          def live_dsp_registers = @core.dsp_registers

          # The recordings sounding as the run ended, in the order of their places, as the
          # interpreter gives them (Reference#active_samples): the cartridge's own count
          # (Runtime::Recordings), heard or not.
          def active_samples = (@sounding || []).map(&:first)

          # How far through its shape the first place sounding recording +name+ is, out of
          # Audio::Envelope::FULL, at the same moment as #active_samples (Reference#level_of): FULL
          # for one with no shape. Nil when none sounds it.
          def level_of(name) = (@sounding || []).find { |sounding, _| sounding == name }&.last

          # Whose each place sounding a recording was as the run ended, in the order of the places
          # (Reference#sound_owners): :game for the game's own, [:song, part] for a song's recorded
          # part (its place among the song's recorded parts), [effect, part] for a sound effect's.
          def sound_owners = @owners || []

          # The plays and notes that found every place busy, and the most places songs held at one of
          # those moments (Reference#sound_drops), as the cartridge had counted them at the moment the
          # run ended or a watching block asks at.
          def sound_drops
            dropped, held = @drops || [0, 0]
            Diagnostics::SoundDrops::Reading.new(dropped: dropped, music_held: held, voices: Runtime::Recordings::PLACES)
          end

          # The sound unit's 64K of memory as the run ended — its program, the sample table and the
          # recordings — for a test to read a recording the DSP plays. Nil for a game with no sound.
          attr_reader :apu_ram

          # What was heard: the loudest sample bsnes played in each screen frame from power-on, left
          # or right, as a number from 0 to 32768. The registers hold what the sound unit was told
          # at the end of each pass; this gives what came out between, so a test can measure a
          # sound's shape — a rest's silence, a fade's length — where the registers cannot see it.
          # Taking it every frame also keeps the emulator from holding every sample of the run.
          # A frame is the finest it sees: what happens inside one is not in it.
          attr_reader :loudest_each_frame

          # For a run made with +watch_picture+: the frames the console drew all black after the
          # first it drew anything, counted from nought. The interpreter has no frame between two
          # passes to compare with, so a black frame there — the screen switched off to copy a big
          # change to video RAM — is what the checked run never sees and a player does.
          def black_frames
            first_lit = @black_each_frame.index(false) || @black_each_frame.size
            (first_lit...@black_each_frame.size).select { |frame| @black_each_frame[frame] }
          end

          # For a run made with +watch_picture+: the frames the console drew, after the first it drew
          # anything, that show no pass's whole picture — a pass's change half copied, or its colours
          # sent before its tiles. A pass's picture is the one read once the pass was shown, as the
          # checked run holds it to the interpreter's; every frame between two passes is the first
          # of them or the second, unless the copy between is seen arriving. A frame all black is
          # not torn: it is the screen switched off for a big load (Runtime::Paint::LOAD_SCREEN_OFF),
          # a frame that shows nothing, which #black_frames names.
          def torn_frames
            whole = @moments.map { |moment| moment.picture.is_a?(NearPicture) ? moment.picture.check : moment.picture }
            first_lit = @black_each_frame.index(false) || @black_each_frame.size
            (first_lit...@picture_each_frame.size).reject { |frame| @black_each_frame[frame] || whole.include?(@picture_each_frame[frame]) }
          end

          # The Advance's mix, a stream of sound its processor makes from every recording: a Super
          # Nintendo plays each recording on a voice of its sound chip, and makes no such stream.
          def mixed_sound
            refuse_question!("a Super Nintendo plays each recording on a voice of its own sound chip, so it has no " \
                             "mixed sound to read.")
          end

          # The rest of what the interpreter answers, each refused by name.
          refuses :clock_at

          private

          def kit = Console.for(:snes)

          # The Super Nintendo's player keeps the interpreter's fields (CartridgeHeadlessRun#song_taken_up).
          def next_song_number
            return program_song_taken_up if sound_program?

            song_taken_up(Runtime::Music)
          end

          # The song the sound program takes up at its next wake: the one the pass asked for, or none where
          # it names a song that ended, with no stop since (Runtime::SoundProgram, "A song that plays
          # once"). Read as the game waits, after the program's last wake.
          def program_song_taken_up
            program = Runtime::SoundProgram
            wanted = half(runtime_place(program::WANTED))
            return wanted unless @songs_end

            ram = @core.apu_ram
            stops = (half(runtime_place(program::PUBLISHED)) & program::STOPS_FIELD) >> 8
            return wanted unless stops == ram.getbyte(program::STOPS_SEEN)

            playing = ram.getbyte(program::PLAYING)
            ended = if playing.anybits?(program::SONG_ENDING) then playing & (program::SONG_ENDING - 1) # at its end, silenced next
                    elsif playing.zero? then ram.getbyte(program::SONG_ENDED)
                    end
            ended == wanted ? 0 : wanted
          end

          def start_run(program)
            @near = HeadlessRun.near_pictures?(program)
            @moved_wakes = {} # by number, the moment a wake is put at (#move_wake_at_blank)
            @blanks_asked = {} # the blanks whose nearest wake the stamps have placed
            @timeline = IR::SoundTimeline.of(program, program.described_console).with_moved_wakes(@moved_wakes)
            @stamps = nil
            @measured_first_wake = nil
            @pixel_size = program.described_console.pixel_size
            @logged_entries = []
            @cpu_entries = [] # in a game on the sound program, the console's entries
            @cpu_marks = [] # ...and the count of marks the console had sent as it logged each
            @spc_entries = [] # ...and the sound program's, each with its wake
            @spc_read = 0
            @play_turns = {} # by a console entry's number, [its turn, dropped] for a play or a stop of a recording
            @turns_tagged = 0 # the last turn a console entry's tag named
            @turn_wakes = {} # by a turn's number, the wake that heard it
            @turns_heard = 0
            @wakes_done = 0
            @unfinished_wakes = 0
            @writes_dropped = nil
            @queue_drops = nil
            @late_wakes = []
            @spc_song = nil
            @songs_end = CompactSongs.tunes_end?(program)
            @compact_songs_played = nil
            @last_pass_read = nil
            @stopped_pass = nil
            @sounds = 0
            @audio = []
            @audio_handed = 0
            @dsp_reads = []
            @register_on_way_each_read = []
            @unanswered = @late_command = nil
            @dsp_read_wakes = []
            @own_sounds_unmade_each_read = []
            @console_logged_before_each_read = []
            @halted = false
            @logged_wakes = []
            @listed_key_ons_each_read = []
            @wake_reads = {}
            @settled_reads = {}
            @timer_wakes_counted = 0
            @wakes_by_pass = {}
            @pass_reads = {}
            @stopped_mid_frame = false
            @wakes_watched = false
            @apu_ram = nil
            @sounding = nil
            @lanes_at_halt = nil
            @places_at_halt = nil
            @lane_owners_at_halt = nil
            @drops = nil
            @owners = nil
            @loudest_each_frame = []
            @black_each_frame = []
            @picture_each_frame = []
            @setting_up = nil
            @waits_noted = {}
          end

          # The count is written as the screen comes on for the first pass, which may be after the
          # game was found waiting at that pass's end: read again as the pass's moment is.
          def read_setting_up = @setting_up = half(runtime_place(Runtime::Frame::SETTING_UP))

          # A game that reads the third or fourth player is played with a Super Multitap in the
          # second port, as a person playing it with four would have.
          def power_on
            @core.plug_in_multitap if Runtime::Frame.reads_multitap?(@rom.built.source_program)
            watch_pass_ends if sound?
            set_buttons(@held)
            return watch_console_frames unless sound_program?

            @stamps = SoundStamps.new(@rom.built.source_program.described_console, counts_blanks: @timeline.timer?,
                                      keeps_writes: @places.runtime.key?(Runtime::SoundProgram::OWN_SOUND_COUNT))
            blank = SoundStamps::Interrupt.new(start: @places.code.fetch("rt_vblank_interrupt"),
                                               done: @places.code.fetch("rt_vblank_work_done"))
            holds = hold_places
            @stamps.start(@core, blank_interrupt: blank, row_send: row_send_places, holds: holds.values,
                                 rest_hold: holds["rt_spc_rest_free"], call: call_places)
            keep_drop_counts if compact_songs_played.places.positive?
            take_timer_states if timer_wake_reads? # the first ask starts the log
          end
          private def keep_drop_counts
            @stamps.keep_drop_counts(@core, dropped_at: Runtime::SoundProgram::NOTES_DROPPED,
                                            wakes_done_at: Runtime::SoundProgram::WAKES_DONE)
          end

          # A game whose songs the console plays is watched for where each frame of its player
          # begins and where they are over, and for each entry of the sound log, so that a checked
          # run counts a slide in the frames the player ran (#note_console_frames).
          def watch_console_frames
            return unless sound? && @places.code.key?("rt_music_slides")

            @console_places = %w[rt_music_frame rt_sound_frame_done rt_sound_log].map { |label| @places.code.fetch(label) }
            @console_frames = 0
            @in_console_frame = false
            @core.log_arrivals_at(*@console_places)
            @core.take_arrivals
          end

          # What the console's player did since this was last asked: the frames begun, and the frame
          # each new entry of the log counts from (#logged_wakes), the one that logged it, or the
          # next one for an entry logged between two frames, as a `now: true` call logs it
          # (Runtime::Music, rt_music_play_now).
          def note_console_frames
            return unless @console_places

            dropped, arrivals = @core.take_arrivals
            raise CannotAnswer, "the emulator did not keep every frame of the Super Nintendo cartridge's player" if dropped.positive?

            arrivals.each do |arrival|
              case arrival.which
              when 0 then @console_frames, @in_console_frame = @console_frames + 1, true
              when 1 then @in_console_frame = false
              else @logged_wakes << (@in_console_frame ? @console_frames : @console_frames + 1)
              end
            end
          end

          # The hold around a command of the game's. The probe logs sixteen places, one too few
          # where a game sends both at rows and at its calls, so this one is left out there: a
          # blank's mark sent as that hold ends then fails the run, and nothing passes that would
          # not have.
          GAME_COMMAND_HOLD = "rt_spc_free"

          # The sections where the runtime holds the sound unit's mailboxes (SoundProgram.emit_busy
          # and .emit_free, named by what holds them), those the build has.
          HOLDS = %w[rt_spc_free rt_spc_publish_free rt_row_request_free rt_row_interrupt_sent rt_spc_rest_free].freeze

          def hold_places
            held = HOLDS.select { |named| @places.code.key?("#{named}_busy") }
            held -= [GAME_COMMAND_HOLD] if @places.code.key?("rt_spc_send_now") && row_send_places
            held.to_h do |named|
              [named, SoundStamps::Hold.new(set: @places.code.fetch("#{named}_busy"), free: @places.code.fetch("#{named}_owed"),
                                            done: @places.code.fetch("#{named}_done"))]
            end
          end

          # Where the send of a `now: true` request is entered and returns, or nil in a game that
          # makes none.
          def call_places
            return unless @places.code.key?("rt_spc_send_now")

            SoundStamps::Call.new(start: @places.code.fetch("rt_spc_send_now"), done: @places.code.fetch("rt_spc_send_now_done"))
          end

          # Where the row send is entered and where it has sent its word (Runtime::SoundRows'
          # rt_row_send, and the rt_row_dropped the settle calls once it has), or nil in a game
          # that sends no request at a row.
          def row_send_places
            return unless @places.code.key?("rt_row_send")

            SoundStamps::Interrupt.new(start: @places.code.fetch("rt_row_send"),
                                       done: @places.code.fetch("rt_row_dropped"))
          end

          # The buttons a game names, on the controller's: the same names, A, B, the shoulders L and R.
          # The second controller's go to the second port, and through a Super Multitap the third's
          # and fourth's to its next plugs.
          def set_buttons(buttons)
            Buttons.by_controller(Buttons.held_names(buttons).map(&:to_sym), controllers: Console::SUPER_NINTENDO.controllers)
                   .each_with_index { |held, port| @core.set_buttons(held, port: port) }
          end

          def held_words
            Runtime::Frame::CONTROLLERS.map(&:held).take_while { |name| @places.runtime.key?(name) }
                                       .map { |name| half(runtime_place(name)) }
          end

          # Stops the emulator where a pass has ended (Runtime::Frame's rt_wait_vblank_shown, before the
          # game is held or goes on) and where its wait has ended (Runtime::Sound's rt_sound_frame_done,
          # after the frame boundary's music and the blank's mark). A pass that ends inside a blank
          # goes straight on, so a reader looking at the end of each frame finds it waiting only
          # when the pass takes the blank to end; one stopped at these addresses finds every pass,
          # and reads its sound log as the interpreter's pass holds it.
          def watch_pass_ends
            @core.watch_at(@places.code.fetch("rt_wait_vblank_shown"), @places.code.fetch("rt_sound_frame_done"))
          end

          # A pass's moment waits for the count of its sounds (#sounds_counted?), but for the moment
          # the run ends on.
          def moment_ready?(pass, frames) = pass > frames || sounds_counted?(pass)

          # The sound program's wake at the blank after +pass+ was still going as the next pass was
          # shown: it took more than its frame (#late_wakes).
          def record_moment_read_late(pass) = @late_wakes << pass

          # A run of no frames ends as the first pass does, before anything is shown
          # (CartridgeHeadlessRun#end_before_first_picture): Runtime::Frame turns the screen on as the
          # first pass is shown.
          def ends_before_first_picture?(frames) = frames.zero?

          # The screen held in forced blank, which bsnes draws as colour 0 on every pixel of its whole
          # picture (every pixel, not only the ones a game of big pixels is read by). The probe gives
          # no reading of the picture chip's own forced-blank bit, so the pixels are all there is to
          # go on: a screen on that shows nothing but black reads the same, and is then held to the
          # interpreter's switched-off white.
          def screen_forced_off? = @core.colors.none?(&:positive?)

          # FRAME 1 can be read before it is decided. An emulated frame ends as the console starts its
          # vertical blank, and the blank's interrupt reads the controller as it starts — so a first
          # pass that ends late in a frame finds that frame's interrupt, frame 1's, taken before the
          # emulator stops and the pass is seen to be over: frame 1 read the buttons held from
          # power-on. Writing the right ones into the game's memory afterwards would hide a fault in
          # the very routine that reads them, so the frame is found first: a copy of the game is
          # played as far as the end of its first pass, on a console of its own, and the real one
          # is handed frame 1's buttons before that frame runs. Only a game told its buttons a frame
          # at a time needs the copy: any other holds the same ones from power-on. The block saying
          # them is asked for a frame's once, and only when that frame comes, since a test's block
          # can count from the first frame it is asked about.
          def play(frames)
            @frames_played = 0
            @frame_one_at = @input_script || @pass_presses ? frame_first_pass_ended : nil
            super
          end

          # How many emulated frames the game takes to be found waiting at the end of its first
          # pass, played on a copy of the save memory, so the real run starts from what this one did.
          def frame_first_pass_ended
            Diagnostics::Emulator.with_cartridge(@rom, file_name: "game#{kit.description.extension}",
                                                       save: (@save.dup if SaveLayout.named_by?(@rom.built.source_program))) do |core|
              @core = core
              power_on
              ended_at = (1..LONGEST_PASS_FRAMES).find do
                core.run_frame
                state != Runtime::Frame::RUNNING || (waiting? && passes >= 1)
              end
              ended_at if frame_one_read_early?
            ensure
              @core = nil
            end
          end

          # Has the blank that reads frame 1 come, with the first pass ended and nothing shown? A
          # game that takes several frames to set up has not read frame 1 yet at all.
          def frame_one_read_early? = set_up? && word(runtime_place(Runtime::Frame::FRAMES)) == 1 && shown_pass.zero?

          # Whether the frames setting up took are counted, and the runtime counts from frame 1
          # (Runtime::Frame::SETTING_UP, kept one more).
          def set_up? = half(runtime_place(Runtime::Frame::SETTING_UP)).positive?

          # Every frame before that reads frame 1's buttons, as the interpreter, which plays no frame
          # setting up, reads them once for its first pass.
          def next_screen_frame = set_up? ? super : 1

          # Frame 1 was handed over in time, so it is not decided again.
          def first_pass_ended
            @decided = 1 if @deciding && frame_one_read_early?
            read_setting_up
          end

          # The moment of +frame+ — a pass's number, or :end for the moment the run ended on. +sounds+
          # is how many entries the sound log held as the game was found waiting (#read_sounds).
          #
          # A pass's sounds include its frame boundary's music, which the interpreter plays after the
          # pass, before anything reads the frame (Reference#advance_frame). The cartridge plays it
          # where the wait ends (Runtime::Music), after the game was found waiting, so a pass's moment
          # takes the count read as that wait ended (#read_pass_boundary), which #play_passes waits
          # for (#sounds_counted?). The moment the run ended on has no boundary after it.
          def record_moment(frame, variables, lists, picture, sounds)
            read_setting_up if frame == 1
            read_pose_waits
            @vars = variables
            @lists = lists
            @screen = picture
            if sound_program? && frame != :end
              read = @pass_reads.fetch(frame)
              read_sound_entries(read.logged) # the sound unit's entries up to the pass's wakes, which it has finished by now
              @wakes_by_pass[frame] = wakes_expected(read.marks)
              @sounds = merged_count(read.logged, @wakes_by_pass[frame])
              @last_pass_read = frame
            elsif sound_program? && @last_pass_read
              @sounds = sounds_at_end
            else
              @sounds = frame == :end || !sound? ? sounds : @pass_reads.fetch(frame).logged
            end
            @apu_ram = @core.apu_ram if frame == :end && sound?
            @writes_dropped = half(runtime_place(Runtime::Sound::DROPPED)) if frame == :end && @places.runtime.key?(Runtime::Sound::DROPPED)
            @queue_drops = half(runtime_place(Runtime::Sound::QUEUE_DROPPED)) if frame == :end && @places.runtime.key?(Runtime::Sound::QUEUE_DROPPED)
            @sounding = recordings_at(frame)
            read_last_wake if frame == :end && timer_wake_reads?
            @stamps.take(@core) if frame == :end && @stamps&.dsp_writes # to the last sound of the game's own
            # A run's end counts what was lost as far as the last pass compared, as the
            # interpreter has: the passes after it are not played there.
            @drops = drops_now unless frame == :end && sound_program? && @last_pass_read
            @owners = owners_now if frame == :end
            @moments << Moment.new(frame: frame, variables: variables, picture: HeadlessRun.moment_picture(picture.shown, @near),
                                   sounds: @sounds, sprites: @sprites, collections: game_state.except(:vars),
                                   sounding: active_samples.map { |name| [name, level_of(name)] })
            @on_vblank&.call(frame) unless frame == :end
          end

          # The merged log's entries at the moment the run ended on: the console's, and the
          # program's from the wakes up to the end of the last pass read. That moment is read at the
          # end of the pass after it, or where the game halted in it, whose blanks the interpreter
          # never plays, though the sound program wakes at each of them. So what the console logged
          # in that pass, its own sounds, comes after the wakes the interpreter played and no more,
          # and the DSP's registers read there are not held to the log.
          def sounds_at_end
            logged = console_logged(half(runtime_place(Runtime::Sound::LOGGED)))
            read_sound_entries(logged)
            last = @pass_reads.fetch(@last_pass_read)
            wakes = wakes_expected(last.marks)
            @stopped_pass = StoppedPass.new(logged_before: last.logged, logged: logged, wakes: wakes)
            @logged_entries = merged_sound_entries
            count = merged_count(logged, wakes)
            if @dsp_reads.last && @dsp_reads.last.first > count
              @dsp_reads.pop
              @dsp_read_wakes.pop
              @own_sounds_unmade_each_read.pop
              @console_logged_before_each_read.pop
            end
            @unfinished_wakes -= 1 if @last_read_unfinished
            count
          end

          # How many entries the cartridge's sound log holds now, those read into the log in the
          # interpreter's words, and the S-DSP's registers kept beside the count (#dsp_reads); 0 for
          # a game that makes no sound.
          def read_sounds
            return 0 unless sound?

            logged = half(runtime_place(Runtime::Sound::LOGGED))
            return read_sounds_of_program(console_logged(logged)) if sound_program?

            read_sound_entries(logged)
            note_console_frames

            command = unanswered_command
            note_unanswered(command)
            unless sound_writes_waiting?
              @dsp_reads << [logged, dsp_registers_after_strikes]
              @dsp_read_wakes << (@console_frames unless @in_console_frame)
              @register_on_way_each_read << (command && register_last_sent)
              @listed_key_ons_each_read << (@places.runtime.key?(Runtime::Strikes::FROM_SENT) ? Runtime::Strikes.key_ons_listed(@core.apu_ram) : [])
            end
            logged
          end

          # #read_sounds in a game whose songs play on the sound unit (Runtime::SoundProgram): the
          # console's +logged+ entries and the program's from every wake it has finished, its
          # registers held to them only when it has finished every wake marked. A pass that found it
          # part way through a wake is counted (#unfinished_wakes), so a checked run that would hold
          # the registers to the log nowhere says so rather than passing.
          def read_sounds_of_program(logged)
            read_sound_entries(logged)
            done = wakes_done
            count = merged_count(logged, done)
            @marks_late = half(runtime_place(Runtime::SoundProgram::MARKS_LATE))
            @rows_deferred = half(runtime_place(Runtime::SoundRows::DEFERRED)) if @places.runtime.key?(Runtime::SoundRows::DEFERRED)
            @wakes_ended_late = spc_word(Runtime::SoundProgram::WAKES_LATE)
            settled = wakes_settled?(done)
            @last_read_unfinished = settled.nil? ? false : !settled
            if settled
              @dsp_reads << [timer_count(logged, done, count), @core.dsp_registers]
              @dsp_read_wakes << done
              @own_sounds_unmade_each_read << own_sounds_unmade
              before_pass = console_logged_before_newest_pass(logged)
              @console_logged_before_each_read << (before_pass - unheard_plays(before_pass, done))
            elsif !settled.nil?
              @unfinished_wakes += 1
            end
            @wakes_watched ||= compact_songs_played.places.positive?
            read_wake_after_frame if @wakes_watched
            count
          end

          # How many entries the console had logged before the pass it is in began, of its +logged+
          # entries now. A pass that halts the game is not counted, so while it runs the wait of the
          # pass the count names has ended, and that is where its entries start.
          private def console_logged_before_newest_pass(logged)
            counted = @pass_reads[passes]&.logged
            return counted if counted && counted < logged

            @pass_reads[passes - 1]&.logged || 0
          end

          # ### The registers each wake left
          #
          # A game whose recorded parts play from the sound program has every wake's registers read.
          # On a timer they are read where the program found its timer had counted next
          # (Core#take_timer_states): a wake starts on that read, so what is there then is what the
          # wake before left, however soon the next comes. On the blank clock a wake comes once a
          # blank, and they are read after each frame.
          #
          # A blank that falls between a wake and the next tick writes shaped notes' volumes anew
          # before that read. So on a timer the registers are read after each frame too, as the last
          # wake done left them, where the program had done all its work then. The checked run holds
          # both.
          #
          # +blank_count+ is how many blanks' work on the places the program had done, in the low four bits of the
          # console's count of marks, and +key_ons+ how many writes to KON had keyed a voice.
          WakeRead = Data.define(:registers, :key_ons, :blank_count)

          # Whether the registers are read at the sound program's timer ticks.
          def timer_wake_reads? = sound_program? && @timeline.timer? && compact_songs_played.places.positive?

          def take_timer_states = @core.take_timer_states

          # Each wake's registers from the ticks the sound program found since the last read.
          def read_timer_wakes
            dropped, states = take_timer_states
            if dropped.positive?
              raise ArgumentError, "More ticks of the sound unit's timer came in one frame than the emulator keeps, so #{dropped} were not read."
            end

            states.each do |state|
              keep_timer_wake(state.direct_page, state.registers, @stamps.key_ons_written_by(state.dsp_clocks))
            end
          end

          # The wake the sound program's +page+ (its first page of memory) says it had done last,
          # kept with +registers+.
          def keep_timer_wake(page, registers, key_ons)
            done = @timer_wakes_counted = SixteenBitCount.forward(@timer_wakes_counted, spc_word(Runtime::SoundProgram::WAKES_DONE, page))
            @wake_reads[done] = WakeRead.new(registers: registers, key_ons: key_ons, blank_count: blanks_worked(page))
          end

          # The last wake has no tick after it where the run ends first, so it is read as the run
          # ends: only where no wake has begun past it, since a wake in flight has its own tick,
          # which holds the one before.
          def read_last_wake
            @stamps.take(@core)
            read_timer_wakes
            done = wakes_done
            return if @wake_reads.key?(done) || done != @stamps.ticks_seen

            keep_timer_wake(@core.apu_ram.byteslice(0, RubySNESEmulator::Core::DIRECT_PAGE_BYTES), @core.dsp_registers, @stamps.key_ons.size)
          end

          # How many blanks' work on the places +page+ had done: the blank's counter nibble it last
          # counted (BLANK_LAST), less the blanks still owed (BLANK_OWED), less how far the
          # console's counter nibble stands from its count of marks, since both step by one a blank.
          def blanks_worked(page)
            nibble_ahead = (half(runtime_place(Runtime::Sound::SENT)) >> 4) - half(runtime_place(Runtime::SoundProgram::MARKS))
            ((page.getbyte(Runtime::SoundProgram::BLANK_LAST) >> 4) - page.getbyte(Runtime::SoundProgram::BLANK_OWED) - nibble_ahead) & 0x0F
          end

          # The registers read after each frame, once the first pass has been read (before then
          # nothing has set the counts), so a pass that takes several frames leaves none of its
          # wakes unread: only where the program has finished every wake marked, as a frame that
          # ended part way through one holds neither that wake's nor the one's before. They are all
          # that a game on the blank clock has, and are kept apart from the ticks' reads on a timer.
          def read_wake_after_frame
            done = wakes_done
            return unless wakes_settled?(done)

            @stamps.take(@core)
            reads = timer_wake_reads? ? @settled_reads : @wake_reads
            reads[done] = WakeRead.new(registers: @core.dsp_registers, key_ons: @stamps.key_ons.size,
                                       blank_count: marks_total(half(runtime_place(Runtime::SoundProgram::MARKS))) & 0x0F)
          end

          # The S-DSP's registers as wake +wake+ of the sound program left them, counted from 1, or
          # nil where they were not read. Public for a test to hold every wake of a run to be read,
          # and to stand in a wrong read.
          public def dsp_registers_after_wake(wake) = @wake_reads[wake]&.registers

          # Every value written to KON that keys a voice, in order, from power-on to the wake at
          # the blank ending pass +pass+, in a game on the sound program. Nil where that
          # wake's registers were not read. Public so a test can stand in a cartridge that keys a
          # note late or never.
          public def key_ons_after_pass(pass)
            read = @wake_reads[@wakes_by_pass[pass]] or return
            @stamps.key_ons.take(read.key_ons)
          end

          # The volumes each key-on of voice +voice+ found it at, oldest first
          # (SoundStamps#key_on_volumes).
          # Public so a test can stand in a note started at the wrong volume.
          public def key_on_volumes(voice) = @stamps.key_on_volumes(voice)

          # How many entries of the merged sound log the sound program had logged at that wake
          # (#key_ons_after_pass), or nil.
          public def logged_after_pass(pass)
            wake = @wakes_by_pass[pass]
            merged_count(@pass_reads.fetch(pass).logged, wake) if @wake_reads.key?(wake)
          end

          # The S-DSP's registers as the sound program left them at the wake at the blank ending pass
          # +pass+, in a game on it with recorded parts, or nil where they were not read.
          def dsp_registers_after_pass(pass) = dsp_registers_after_wake(@wakes_by_pass[pass])

          # Whether the registers read for pass +pass+ (#dsp_registers_after_pass) were read once
          # the sound program had done the work of that pass's own blank (true), or only the work of
          # the blanks before it (false). Nil where none were read.
          def blank_work_done_at_pass(pass) = blank_work_done_in(@wake_reads[@wakes_by_pass[pass]], pass)

          # The registers read after a frame with the wake of pass +pass+ the last one done, on a
          # timer (#read_wake_after_frame), or nil where no frame ended so. Public so a test can
          # stand in a wrong read.
          public def settled_registers_after_pass(pass) = @settled_reads[@wakes_by_pass[pass]]&.registers

          # #blank_work_done_at_pass, of the read #settled_registers_after_pass gives.
          def settled_blank_work_done_at_pass(pass) = blank_work_done_in(@settled_reads[@wakes_by_pass[pass]], pass)

          def blank_work_done_in(read, pass)
            pass_marks = @pass_reads[pass]&.marks
            return if read.nil? || pass_marks.nil?

            ((read.blank_count - pass_marks) & 0x0F) < 8
          end

          # How many passes ended with the sound program part way through a wake (#read_sounds_of_program).
          attr_reader :unfinished_wakes

          # How many DSP writes sent at once the sound unit had not answered in time for, as the run ended
          # (Runtime::Sound::DROPPED).
          public def writes_dropped = @writes_dropped || 0

          # How many writes the console dropped from its full sound queue to make room as the run
          # ended (Runtime::Sound::QUEUE_DROPPED): the game asked for more than the queue holds before it
          # waited for the screen, and the sound unit did not answer soon enough to make the room.
          public def queue_drops = @queue_drops || 0

          # The passes whose blank's wake on the sound program was still going as the next pass was
          # shown, so it took more than its frame: none in a game that keeps up.
          attr_reader :late_wakes

          # How many of the blank's marks the sound unit was not ready for (Runtime::SoundProgram::MARKS_LATE),
          # as the cartridge counted them at the last pass read; none for a game whose sound is not on
          # the program.
          def marks_late = @marks_late || 0

          # How many times the timed interrupt of a game that sends sound at screen rows found the pass holding the
          # mailboxes and put its send off a line (Runtime::SoundRows::DEFERRED), as of the last pass read.
          public def rows_deferred = @rows_deferred || 0

          # Each entry the sound program logged, with the number of the wake that logged it, in the interpreter's
          # words, for a checked run to find which wake took in a request.
          def spc_entry_wakes = @spc_entries.map { |wake, entry| [wake, Music.interpreter_entry(entry)] }

          # The game's own plays and stops of recordings that a wake has heard, each as
          # [wake number, entry]. The console logs them, and the sound program says which wake heard
          # each (Runtime::SoundProgram, "The game's own recordings").
          def recording_entry_wakes
            @cpu_entries.each_with_index.filter_map do |entry, number|
              turn, = @play_turns[number]
              [@turn_wakes[turn], Music.interpreter_entry(entry)] if turn && @turn_wakes.key?(turn)
            end
          end

          # A copy of +program+ whose first wake falls at +seconds+, for the interpreter to play (Node#copy leaves
          # +program+ as it was), or +program+ itself where +seconds+ is nil (a game on no timer).
          def self.program_with_first_wake(program, seconds)
            return program unless seconds

            copy = program.copy
            copy.walk.find { |node| node.kind == :song && node.interrupt_rate }.first_wake_at = seconds
            copy
          end

          # The first wake's moment in seconds as the cartridge had it, found from the sound unit's first timer tick
          # (SoundStamps), or nil for a game on no timer or before that tick.
          attr_reader :measured_first_wake

          # The timeline of the game's sound as played: the driver's, with its first wake where the cartridge's
          # first tick fell once the run has found it.
          attr_reader :timeline

          # The moments the sound unit's traffic was stamped at (SoundStamps), or nil for a game on
          # no timer. A game on the blank clock is stamped too, for the key-ons it writes
          # (#key_ons_after_pass), but has no ticks or words to hold to a clock.
          def stamps = (@stamps if @timeline.timer?)

          # Reads the frame's stamps, and once the first timer tick is in, puts the timeline's first wake where
          # it fell: the sound program starts its timer from the first blank's mark and the timer divides a clock
          # of its own, so that moment is the cartridge's to say and not the driver's (the interpreter plays it
          # there too, CheckedRun).
          def note_sound_stamps
            return unless @stamps && @timeline.timer?

            @stamps.take(@core)
            read_timer_wakes if timer_wake_reads?
            return if @stamps.ticks_seen.zero?

            console = @rom.built.source_program.described_console
            first = Rational(@stamps.tick_moment(1)) / console.cycles_a_second
            return if first == @measured_first_wake # the blanks' place can move a little as marks are found

            @measured_first_wake = first
            @timeline = IR::SoundTimeline.new(console: console, wakes_a_second: @timeline.wakes_a_second, first_wake_at: first)
                                         .with_moved_wakes(@moved_wakes)
          end

          # How many wakes the sound program had finished as the last pass was read, for a test of how often it woke
          # (0 for a game with no sound program).
          public def wakes_finished = @wakes_done

          # The wakes the sound program has finished, as a whole count (SixteenBitCount).
          def wakes_done
            @wakes_done = SixteenBitCount.forward(@wakes_done, spc_word(Runtime::SoundProgram::WAKES_DONE))
          end

          # Whether the sound program stands where the blanks so far put it, as the game is found waiting:
          # true when its registers can be held to the log, nil when they cannot be read (a wake in flight),
          # false when it is not where it should be: on the timer, a wake count that is wrong, or a blank the program has
          # not yet done its work for (#blank_work_done?), which a pass read then counts as unfinished (#unfinished_wakes).
          #
          # On the blank clock that is each blank's mark answered. On the timer it is every wake the sound
          # unit has begun finished: the ticks it found (SoundStamps) are the wakes begun, so fewer wakes
          # done than ticks found means one is still going, and more is a count that is wrong.
          def wakes_settled?(done)
            return done == wakes_expected(marks_total(half(runtime_place(Runtime::SoundProgram::MARKS)))) unless @timeline.timer?

            begun = @stamps.ticks_seen
            return false if done > begun

            return nil unless done == begun

            blank_work_done?
          end

          # Whether the sound program has taken in every blank the console sent, where it does work at each (Runtime::SoundProgram,
          # "blank_mixed", in a game with recorded parts on a timer): its last blank counted (BLANK_LAST) is the console's. A
          # registers read before then holds the places as they stood before the blank's mix, which the interpreter's moment is read after.
          def blank_work_done?
            return true unless compact_songs_played.places.positive?

            @core.apu_ram.getbyte(Runtime::SoundProgram::BLANK_OWED).zero? &&
              (@core.apu_ram.getbyte(Runtime::SoundProgram::BLANK_LAST) & 0xF0) == (half(runtime_place(Runtime::Sound::SENT)) & 0xF0)
          end

          # The ways of the game's own sounds that the sound unit has not made yet, by the turns
          # that make them: those the ring still holds for the next blank, and the last one sent
          # where it is not answered, which it is once its sound is made (Runtime::SoundProgram,
          # "The game's own sounds"). The console logs a pass's sounds as it ends and the sound unit
          # makes them at the blank, so a look between the two finds them in the log and not in the
          # registers.
          def own_sounds_unmade
            program = Runtime::SoundProgram
            return [] unless @places.runtime.key?(program::OWN_SOUND_COUNT)

            ring_bytes = program.ask_ring_bytes(compact_songs_played.effects.effects.size,
                                                staged: @places.runtime.key?(program::ASK_RING_STAGED), own_sounds: true, plays: plays?)
            head = half(runtime_place(program::ASK_RING_HEAD))
            turns = (0...((half(runtime_place(program::ASK_RING_TAIL)) - head) % ring_bytes)).step(2).map { |at| head + at }
            answered = @core.apu_ram.getbyte(Runtime::Sound::LAST_ANSWERED) & 0x0F
            turns.unshift(head - 2) unless answered == (half(runtime_place(Runtime::Sound::SENT)) & 0x0F)
            turns.filter_map do |at|
              place = at % ring_bytes
              next unless (half(runtime_place(program::ASK_RING_COMMANDS) + place) & 0xFF & ~program::TURN_MORE) == program::OWN_SOUND

              @rom.built.own_sound_write_sets.fetch(half(runtime_place(program::ASK_RING_WORDS) + place) & 0xFF)
            end
          end

          # The log entries the registers stand for: the console's and the wakes done so far, which on the
          # timer is not the pass's own count (+count+), for the sound unit has gone on some wakes since.
          def timer_count(logged, done, count)
            @timeline.timer? ? merged_count(logged, done) : count
          end

          # How many of the timer's wakes come before blank +marks+ (IR::SoundTimeline#wakes_before,
          # with the wake at it put where the sound unit ran it, #move_wake_at_blank), or on the
          # blank clock one for each mark.
          def wakes_expected(marks)
            return marks unless @timeline.timer?

            move_wake_at_blank(marks)
            @timeline.wakes_before(@timeline.blank(marks))
          end

          # ### A wake that falls about a blank
          #
          # The sound program does a blank's work, the count of its recordings' frames, where it has
          # read the blank's counter: before a wake whose look after its tick finds the counter, or
          # that ticks after the read, and after a wake that ticked first and found nothing there
          # (Runtime::SoundProgram, "turn_wake"; fullsnes, "SNES APU Main CPU Communication Port").
          # The timer divides a clock of its own, so a tick within samples of a blank can fall on
          # the other side of it from the timeline's even beat. That is the one state allowed here:
          # the wake nearest blank +blank+ is put just before it or just after it, as the stamps
          # show (SoundStamps#ran_before_blank?), and the interpreter and this reader both count it
          # there. Where the stamps cannot say, the beat stands. Each blank is asked once.
          #
          # A wake is moved only where its beat is within CheckedRun::TICK_FOUND_LATE_SAMPLES of the
          # blank, either side, which is as late as a tick is found. A longer limit would hide a
          # program that looks for the blank well after its tick, and so takes a pass's requests a
          # wake early.
          private def move_wake_at_blank(blank)
            return if @blanks_asked[blank] || !@stamps

            moment = @timeline.blank(blank)
            wake = @timeline.nearest_grid_wake(moment)
            beat = @timeline.grid_wake(wake)
            return if @timeline.sample(beat - moment).abs > CheckedRun::TICK_FOUND_LATE_SAMPLES

            before = @stamps.ran_before_blank?(wake, blank)
            return if before.nil?

            @blanks_asked[blank] = true
            @moved_wakes[wake] = moment - 1 if before && beat >= moment
            @moved_wakes[wake] = moment + 1 if !before && beat <= moment
          end

          # The wakes put to one side of a blank or the other (#move_wake_at_blank), every blank the
          # run stamped asked, for the interpreter to play them there too (Reference#move_wakes).
          def moved_wakes
            return {} unless stamps

            (1..stamps.blanks_seen).each { |blank| move_wake_at_blank(blank) }
            @moved_wakes
          end

          # Where the console's entry, logged with +marks+ marks sent, falls among the program's wakes: after
          # the wakes before the blank that ends its pass (the pass's end is stamped there,
          # Reference::SoundProgram#end_pass), or on the blank clock after as many wakes as marks.
          def console_entry_wakes(marks) = @timeline.timer? ? wakes_expected(marks + 1) : marks

          # A count of marks the console kept in two bytes, as a whole count: marks and wakes stay
          # within a few of each other.
          def marks_total(word) = SixteenBitCount.nearest(@wakes_done, word)

          # The console's count of its log's entries, kept in two bytes, as a whole count.
          def console_logged(word) = SixteenBitCount.nearest(@cpu_entries.size, word)

          def sound_program? = @places.runtime.key?(Runtime::SoundProgram::MARKS)

          # A word of the sound unit's memory.
          def spc_word(at, ram = @core.apu_ram) = ram.getbyte(at) | (ram.getbyte(at + 1) << 8)

          # What the cartridge's sound log held as one pass's wait ended (#read_pass_boundary): +logged+ is
          # the count of entries, the console's alone in a game on the sound program, and +marks+ how many
          # marks had gone, in a game on it.
          PassRead = Data.define(:logged, :marks)

          # The pass the run stopped in: +logged_before+ is how many entries the console had logged
          # as the last pass before it was read, +logged+ how many as the run ended, and +wakes+ how
          # many wakes the interpreter played.
          StoppedPass = Data.define(:logged_before, :logged, :wakes)

          # Reads the sound log's count and the marks sent where a pass's wait ends, which the emulator is
          # stopped at (Runtime::Sound's rt_sound_frame_done, #run_one_frame): after the pass's frame
          # boundary music is played and after the blank's mark is sent, the moment the interpreter's pass
          # holds. The pass is the one counted last. An interrupt taken on that instruction comes back to it,
          # so a pass is read once.
          def read_pass_boundary
            pass = passes
            return if @pass_reads.key?(pass)

            refuse_lost_plays!
            logged_word = half(runtime_place(Runtime::Sound::LOGGED))
            if sound_program?
              logged = console_logged(logged_word)
              marks_word = half(runtime_place(Runtime::SoundProgram::MARKS))
              wakes_done
              @pass_reads[pass] = PassRead.new(logged: logged, marks: marks_total(marks_word))
              read_sound_entries(logged)
              read_wake_after_frame if @wakes_watched
            else
              @pass_reads[pass] = PassRead.new(logged: logged_word, marks: nil)
              read_sound_entries(logged_word)
            end
          end

          # The entries of the merged log (#merged_sound_entries) as far as the console's +logged+ and
          # the program's wakes up to +wake+: of the console's, but for the plays and stops no wake
          # up to it had heard.
          def merged_count(logged, wake)
            logged - unheard_plays(logged, wake) + @spc_entries.count { |at, _| at <= wake }
          end

          # How many of the console's first +logged+ entries are plays or stops of recordings that
          # no wake up to +wake+ had heard. The merged log leaves them out.
          def unheard_plays(logged, wake)
            @play_turns.count { |number, (turn, _)| number < logged && !(@turn_wakes[turn]&.<= wake) }
          end

          # Whether the game plays and stops recordings of its own on the sound program.
          def plays? = @places.runtime.key?(Runtime::SoundProgram::PLAY_TURNS)

          # A play or a stop past what one pass can send (Runtime::SoundProgram::PLAY_TURNS_MOST)
          # was counted and not sent. This stops a run that finds one, so no sound is lost without a
          # word.
          def refuse_lost_plays!
            return unless plays?

            lost = half(runtime_place(Runtime::SoundProgram::PLAYS_LOST))
            return if lost.zero?

            raise LoweringError, "#{lost} `play` and `stop` call#{'s' if lost > 1} of one pass did not fit in what the console " \
                                 "sends the sound unit, and #{lost > 1 ? 'were' : 'was'} lost. To fix this, ask for fewer in one pass."
          end

          def sound? = @places.runtime.key?(Runtime::Sound::LOGGED)

          # Whether writes the log already counts are still queued for the sound unit, when its
          # registers cannot be held to the log yet.
          def sound_writes_waiting?
            sound = Runtime::Sound
            @places.runtime.key?(sound::QUEUE) && half(runtime_place(sound::QUEUE_HEAD)) != half(runtime_place(sound::QUEUE_TAIL))
          end

          # The number of the last command sent to the sound unit where it has not taken it yet,
          # else nil. The unit takes a command within a fraction of a millisecond, but the console
          # does not wait for that (Runtime::Sound, "Never losing a frame to sound"), so a look made
          # as the game is found waiting can fall between a write and its arrival.
          def unanswered_command
            sent = half(runtime_place(Runtime::Sound::SENT)) & 0xFF
            sent unless @core.apu_ram.getbyte(Runtime::Sound::LAST_ANSWERED) == sent
          end

          # The register the last command sent from the console's queue writes, or nil in a game
          # that queues none. A sent entry stays in the queue's table, in the place before its head.
          def register_last_sent
            sound = Runtime::Sound
            return unless @places.runtime.key?(sound::QUEUE)

            sent = (half(runtime_place(sound::QUEUE_HEAD)) - sound::ENTRY_BYTES) & sound::QUEUE_MASK
            byte(runtime_place(sound::QUEUE) + sent + sound::ENTRY_REGISTER)
          end

          # The command found on its way more than a whole frame after the look that first found it
          # there, which no working sound unit leaves it, or nil.
          attr_reader :late_command

          # +command+ (#unanswered_command, or nil) noted against the frames played.
          private def note_unanswered(command)
            return @unanswered = nil unless command

            @unanswered = [command, @frames_played] unless @unanswered&.first == command
            @late_command ||= command if @frames_played > @unanswered.last + 1
          end

          # The DSP's registers as the sound unit will leave them once it has done what its list holds, in a
          # game whose sound effects are struck inside the frame (Runtime::Strikes): commands the log already
          # counts can still be waiting there for their time.
          def dsp_registers_after_strikes
            registers = @core.dsp_registers
            return registers unless @places.runtime.key?(Runtime::Strikes::FROM_SENT)

            Runtime::Strikes.registers_after_list(registers, @core.apu_ram,
                                                  chip_envelopes: @places.runtime.key?(Runtime::Recordings::CHIP_ENVELOPES),
                                                  sides: @places.runtime.key?(Runtime::Recordings::SIDES))
          end

          # The recordings the cartridge's places held at the moment of +frame+, each [name, level], in
          # the order of their places: as the pass's wait ended (Runtime::Recordings::KEPT_BY_PASS and
          # LEVELS_BY_PASS), the interpreter's mix at that frame boundary, or as they are now for the
          # moment the run ended. None for a game that plays none.
          def recordings_at(frame)
            return @lanes_at_halt if frame == :end && @lanes_at_halt
            return lane_recordings_at(frame) if sound_program?

            recording_places_at(frame).reject { |number, _| number.zero? }
                                      .map { |number, level| [@places.recording_names.fetch(number - 1), level] }
          end

          # Each place's [recording number, level] at +frame+ as #recordings_at reads them, nought for a
          # place holding none and every place kept, so a place's index is its voice's
          # (SNES::Music.recording_voices). Empty for a game that plays no recording.
          def recording_places_at(frame)
            recordings = Runtime::Recordings
            return [] unless @places.runtime.key?(recordings::PLACES_STATE)

            if frame == :end
              places_at_run_end.map { |place| [place.recording, place.level] }
            else
              slot = (frame % Runtime::Frame::STEPS_KEPT) * recordings::PLACES
              names = runtime_place(recordings::KEPT_BY_PASS) + slot
              levels = runtime_place(recordings::LEVELS_BY_PASS) + slot
              Array.new(recordings::PLACES) { |place| [byte(names + place), byte(levels + place)] }
            end
          end

          # #owners_now in a game on the sound program: each held place's lane as the last wake ended
          # (Runtime::SoundProgram::OWNERS_KEPT, the lane one up), [:song, lane] or an effect's
          # (CompactSongs#effect_lanes), [effect, lane].
          def lane_owners_now
            program = Runtime::SoundProgram
            songs = compact_songs_played
            ram = @core.apu_ram
            owners = (0...songs.places).map { |place| ram.getbyte(program::OWNERS_KEPT + place) }
            owners.reject(&:zero?).map do |owner|
              next :game if owner == Runtime::SoundProgram::GAME_OWNER

              lane = owner - 1
              next [:song, lane] if lane < songs.most_lanes

              number = songs.effect_lanes.index { |first, count| (first...(first + count)).cover?(lane) }
              [songs.effects.effects.fetch(number).name, lane - songs.effect_lanes.fetch(number).first]
            end
          end

          # #recordings_at in a game on the sound program: the recordings its places held as the wake
          # at the blank ending pass +frame+ ended (Runtime::SoundProgram, "Recorded parts"), by that
          # wake's count. The moment the run ended on is read at the end of the pass after the last
          # one read, whose blanks the interpreter never plays (#sounds_at_end), so it is that last
          # pass's; or, where none was read, the places as they are now. Each sounds flat out, at
          # Audio::Envelope::FULL. None in a game whose songs and effects have no recorded part.
          def lane_recordings_at(frame)
            program = Runtime::SoundProgram
            places = compact_songs_played.places
            return [] if places.zero?

            # Where no pass was read, the places as they are now.
            pass = (frame == :end ? @last_pass_read : frame)
            # The row of the last wake before the pass's blank, which the blank's work writes again.
            wake = (wakes_expected(@pass_reads.fetch(pass).marks) if pass)
            return [] if wake&.zero? # no wake yet, so no row of the ring written

            at = wake ? program::PLACES_KEPT_AT + ((wake % program::PLACES_KEPT) * program::MOST_PLACES) : program::PLACES_HELD
            ram = @core.apu_ram
            held = (0...places).map { |place| ram.getbyte(at + place) }
            levels = wake ? program::LEVELS_KEPT_AT + ((wake % program::PLACES_KEPT) * program::MOST_PLACES) : nil
            held.each_with_index.reject { |number, _| number.zero? }.map do |number, place|
              level = levels && compact_songs_played.shaped? ? ram.getbyte(levels + place) : VBlank::Audio::Envelope::FULL
              [@places.recording_names.fetch(number - 1), level]
            end
          end

          # Whose each held place is now, in the interpreter's words (#sound_owners), from each place's
          # OWNER (Runtime::Recordings: nought, a song's part one up, or a sound effect's number one up
          # in the high byte over its part one up).
          def owners_now
            recordings = Runtime::Recordings
            return @lane_owners_at_halt || lane_owners_now if sound_program?
            return [] unless @places.runtime.key?(recordings::PLACES_STATE)

            places_at_run_end.reject { |place| place.recording.zero? }.map do |place|
              owner = place.owner
              if owner.zero? then :game
              elsif owner < recordings::EFFECT_OWNER then [:song, owner - 1]
              else [@places.sound_voicing.effects.fetch((owner >> 8) - 1), (owner & 0xFF) - 1]
              end
            end
          end

          # Each place as the run ends (RunEndPlaces).
          def places_at_run_end = merge_run_end_places(places_now, @places_at_halt)

          def places_now
            recordings = Runtime::Recordings
            state = runtime_place(recordings::PLACES_STATE)
            Array.new(recordings::PLACES) do |place|
              at = state + (place * recordings::PLACE_BYTES)
              PlaceState.new(recording: half(at + recordings::HELD), level: half(at + recordings::LEVEL),
                             owner: half(at + recordings::OWNER))
            end
          end

          # What sounds, and whose it is, as such a game is found halted, kept for the moment the
          # run ends on. In a game on the sound program only its songs and effects play recordings.
          def keep_recordings_at_halt
            if sound_program?
              @lanes_at_halt = lane_recordings_at(:end)
              @lane_owners_at_halt = lane_owners_now
            elsif @places.runtime.key?(Runtime::Recordings::PLACES_STATE)
              @places_at_halt = places_now
            end
          end

          # The cartridge's count of drops now (Runtime::Recordings::DROPS and DROPS_MUSIC); none for a
          # game that plays no recording.
          def drops_now
            recordings = Runtime::Recordings
            return lane_drops_now if sound_program?
            return [0, 0] unless @places.runtime.key?(recordings::DROPS)

            [half(runtime_place(recordings::DROPS)), half(runtime_place(recordings::DROPS_MUSIC))]
          end

          # #drops_now in a game on the sound program: the notes and plays that found every place
          # held and none to take (Runtime::SoundProgram::NOTES_DROPPED), and the plays the console
          # did not send, as far as a wake has heard their pass. Where songs and effects hold
          # places, every one was held by them.
          #
          # A pass is read about a frame after its wait ends, by when later wakes may have dropped
          # more, which the interpreter has not played. So both counts stop at the wake the last
          # pass read ends on.
          def lane_drops_now
            return [0, 0] if compact_songs_played.places.zero?

            last_wake = (@wakes_by_pass.fetch(@last_pass_read) if @last_pass_read)
            dropped = last_wake ? dropped_after(last_wake) : spc_word(Runtime::SoundProgram::NOTES_DROPPED)
            return [dropped + unsent_plays(last_wake), 0] if plays?

            [dropped, dropped.zero? ? 0 : Runtime::SoundProgram::MOST_PLACES]
          end

          private def dropped_after(wake)
            @stamps.take(@core)
            @stamps.dropped_after_wake(wake)
          end

          # The plays the console did not send whose pass a wake up to +last_wake+ heard, or any
          # wake where no pass was read.
          private def unsent_plays(last_wake)
            logged = @last_pass_read ? @pass_reads.fetch(@last_pass_read).logged : 0
            @play_turns.count do |number, (turn, lost)|
              heard = @turn_wakes[turn]
              lost && number < logged && heard && (!last_wake || heard <= last_wake)
            end
          end

          # Whether the pass's sound log has been read yet (#read_pass_boundary) and, in a game on the
          # sound program, its wakes are done. True for a game that makes no sound.
          def sounds_counted?(pass)
            return true unless sound?

            read = @pass_reads[pass] or return false
            !sound_program? || wakes_done >= wakes_expected(read.marks)
          end

          # The cartridge's sound log read into the interpreter's words as far as +logged+ entries.
          def read_sound_entries(logged)
            if logged - (sound_program? ? @cpu_entries : @logged_entries).size > Runtime::Sound::LOG_LENGTH
              raise CannotAnswer, "the Super Nintendo cartridge logged more than #{Runtime::Sound::LOG_LENGTH} sounds in " \
                                  "one pass, more than its sound log holds"
            end

            ring = runtime_place(Runtime::Sound::LOG)
            return read_program_entries(logged, ring) if sound_program?

            (@logged_entries.size...logged).each do |count|
              @logged_entries << @places.sound_entries.fetch(half(ring + ((count % Runtime::Sound::LOG_LENGTH) * 2)))
            end
          end

          # #read_sound_entries in a game whose songs play on the sound unit: the console's entries
          # each with how many marks had gone (Runtime::SoundProgram::LOG_MARKS), then the program's
          # own (#read_spc_entries), and the two merged.
          def read_program_entries(logged, ring)
            marks = runtime_place(Runtime::SoundProgram::LOG_MARKS)
            (@cpu_entries.size...logged).each do |count|
              at = (count % Runtime::Sound::LOG_LENGTH) * 2
              @cpu_marks << marks_total(half(marks + at))
              @cpu_entries << @places.sound_entries.fetch(half(ring + at))
              read_play_tag(count, at) if plays? && %i[sample stop_sample].include?(@cpu_entries.last.first)
            end
            read_spc_entries
            read_play_turns_heard if plays?
            @logged_entries = merged_sound_entries
          end

          # The tag of the console's entry number +number+, at +at+ in its log, a play's or a stop's
          # (Runtime::SoundProgram::PLAY_TAGS).
          def read_play_tag(number, at)
            program = Runtime::SoundProgram
            tag = half(runtime_place(program::PLAY_TAGS) + at)
            @turns_tagged += ((tag & program::PLAY_TURN_BITS) - @turns_tagged) & program::PLAY_TURN_BITS
            @play_turns[number] = [@turns_tagged, tag.anybits?(program::PLAY_DROPPED)]
          end

          # The wake that heard each turn of a play or a stop, read on from where it was last read
          # (Runtime::SoundProgram, "The game's own recordings").
          def read_play_turns_heard
            program = Runtime::SoundProgram
            ram = @core.apu_ram
            heard = SixteenBitCount.nearest(@turns_heard, spc_word(program::PLAY_TURNS_HEARD, ram))
            if heard - @turns_heard > program::HEARD_TURNS_KEPT
              raise CannotAnswer, "the Super Nintendo cartridge heard more plays and stops between two reads than the sound " \
                                  "program keeps the wakes of"
            end

            (@turns_heard...heard).each do |turn|
              at = program::HEARD_WAKES + ((turn % program::HEARD_TURNS_KEPT) * 2)
              @turn_wakes[turn + 1] = SixteenBitCount.nearest(wakes_done, spc_word(at, ram))
            end
            @turns_heard = heard
          end

          # The sound program's log read on from where it was last read, in the cartridge's words, each
          # with the wake that wrote it (Runtime::SoundProgram, "What is logged, for a reader"). The
          # counts are two bytes each, read as whole counts (SixteenBitCount): an entry's wake is the
          # one nearest the wakes finished, which it is at most one ahead of.
          def read_spc_entries
            program = Runtime::SoundProgram
            ram = @core.apu_ram
            wakes_done
            logged = SixteenBitCount.forward(@spc_read, spc_word(program::LOGGED, ram))
            if logged - @spc_read > program::LOG_ENTRIES
              raise CannotAnswer, "the Super Nintendo's sound program logged more than #{program::LOG_ENTRIES} sounds " \
                                  "between two reads, more than its log holds"
            end

            (@spc_read...logged).each do |count|
              at = program::LOG_AT + ((count % program::LOG_ENTRIES) * program::ENTRY_BYTES)
              wake = SixteenBitCount.nearest(@wakes_done, spc_word(at, ram))
              what, row, level, who = (2...program::ENTRY_BYTES).map { |plus| ram.getbyte(at + plus) }
              words = who.zero? ? spc_entry_words(what, row, level) : effect_entry_words(who - 1, what, row, level)
              @spc_entries.concat(words.map { |entry| [wake, entry] })
            end
            @spc_read = logged
          end

          # One entry of the program's log as the cartridge's sound log words it: a song taken up says
          # nothing, a song silenced is its [:stop_music, name], and a part's note or rest is the
          # interpreter's [:note ...] and [:voice ...] (Reference::Player#play_song_frame).
          #
          # A wave or noise part's note is logged after it as that voice's own entry, at the part's
          # volume (Reference::Player#log_wave_or_noise): the program's level there is the volume
          # register's, which the waveform or the generator's swing scales. In a game that sets the
          # music volume, each note's loudness at the level comes between (Reference::Player#log_loudness),
          # and a held note given a new level is its loudness alone.
          def spc_entry_words(what, row, level)
            program = Runtime::SoundProgram
            songs = IR::Tunes.declared_songs(@rom.built.source_program)
            case what
            when program::STARTED
              @spc_song = songs.fetch(row - 1)
              @spc_channels = compact_songs_played.channels(row)
              @spc_voice_parts = compact_songs_played.voice_part_indices(row)
              []
            when program::STOPPED then [[:stop_music, songs.fetch(row - 1).name]]
            when program::WOBBLED then [[:wobble, row + 1, level >= 0x80 ? level - 0x100 : level]]
            when program::SHAPED then [[:duty, row + 1, VBlank::Audio::Duty::NAMES.fetch(level)]]
            when program::SWELLED # Reference::Player#step_swells
              channel = DSPWrites::CHANNEL_VOICES.key(row)
              step = level >> 4
              [[:loudness, channel, level & 0x0F, *(VBlank::Audio::NoteFade.swelling(step) if step.positive?)]]
            else
              number = what & 0x1F
              if number >= program::LANE_LOGGED
                # At the music volume, the loudness a recorded part holds, its low byte the row and its high the
                # level (Reference::Player#log_loudness); else its note or rest (Reference::Player#play_recorded_note).
                return [[:loudness, [:mixer, number - program::LANE_LOGGED], row | (level << 8)]] if what.anybits?(program::RELEVELED)

                return [[:note, @spc_song.name, logged_frequency(what, row)]]
              end

              channel = @spc_channels.fetch(number)
              return [[:loudness, channel, level]] if what.anybits?(program::RELEVELED)

              frequency = logged_frequency(what, row)
              part = @spc_song.voices.fetch(@spc_voice_parts.fetch(number))
              kind = IR::Tunes.part_kind(part)
              levels = compact_songs_played.follows_level?
              written = levels ? level >> 4 : level / DSPWrites::VOLUME_STEP
              # In a game that sets the music volume the program logs a note's written volume.
              told = kind == :square || (levels && (what & program::RESTED).zero?)
              volume = told ? written : logged_volume(what, row, level: level, part: part)
              name = @spc_song.name
              heard = levels ? [[:loudness, channel, level & 0x0F]] : []
              [[:note, name, frequency], IR::Tunes.voice_entry(channel, name, frequency, volume, **logged_says(what, row)),
               *heard, *own_voice_words(what, row, part: part, frequency: frequency)]
            end
          end

          # The frequency of a note or rest the sound program logged as +what+ and +row+.
          def logged_frequency(what, row)
            program = Runtime::SoundProgram
            return 0 unless (what & program::RESTED).zero?

            logged_row(what, row)[2]
          end

          # The vibrato, shape, fade, slide and side of a note the sound program logged as +what+ and +row+
          # (CompactSongs, "Wobbles", "Fades", "Slides" and "Sides and volumes of the console's voices"), as
          # IR::Tunes.voice_entry takes them: none for a rest.
          def logged_says(what, row)
            return {} unless (what & Runtime::SoundProgram::RESTED).zero?

            logged = logged_row(what, row)
            _, _, _, vibrato, _, duty, fade, slide = logged
            { vibrato: vibrato, duty: duty, fade: fade, slide: slide, side: CompactSongs.row_field(logged, :side) }
          end

          # The volume a wave or noise note of +part+ the sound program logged as +what+, +row+ and +level+
          # names (CompactSongs, "Sides and volumes of the console's voices"): the one its row keeps, or the
          # one of its part's logged so (CompactSongs.volume_logged). A rest names its part's.
          def logged_volume(what, row, level:, part:)
            return part.volume unless (what & Runtime::SoundProgram::RESTED).zero?

            logged = logged_row(what, row)
            CompactSongs.row_field(logged, :named_volume) ||
              CompactSongs.volume_logged(part, source: CompactSongs.row_field(logged, :source), level: level,
                                               waves: @rom.built.sound_voicing.waves,
                                               wave: logged_wave(logged, part), metallic: logged_metallic?(logged))
          end

          # The waveform and the rattle of a note of +part+ whose pitch table row is +logged+
          # (CompactSongs, "A note's own waveform and rattle").
          def logged_wave(logged, part) = CompactSongs.row_field(logged, :named_wave) || part.wave
          def logged_metallic?(logged) = CompactSongs.row_field(logged, :source) == Samples::METALLIC

          # The pitch table's row a note the sound program logged as +what+ and +row+ names.
          def logged_row(what, row)
            high = (what & Runtime::SoundProgram::NOTE_HIGH_ROW).zero? ? 0 : 0x100
            compact_songs_played.rows.fetch(row | high)
          end

          # One entry of the program's log of the sound effect +number+ (in rank order, EffectPlan), as
          # Reference::Player#play_effect_frame and #finish_effect log it: its start; a voice given
          # back at its end (+row+ the voice), quiet, with that voice's own entry, or a recorded part's
          # place; a recorded part's note or rest; or its part's note
          # or rest, its [:voice ...] at its own volume (the volume register's +level+ on a square
          # voice, the part's on the wave or noise voice), and that voice's own entry.
          def effect_entry_words(number, what, row, level)
            program = Runtime::SoundProgram
            effect = compact_songs_played.effects.effects.fetch(number)
            name = effect.name
            case what
            when program::EFFECT_STARTED then [[:sound_effect, name]]
            when program::EFFECT_RELEASED
              return [[:note, name, 0]] if row == CompactSongs::EVENT_LANE # a recorded part's place

              channel = row + 1
              [[:note, name, 0], [:voice, channel, name, 0, 0], *([[:noise, nil]] if channel == Reference::Player::NOISE_CHANNEL),
               *([[:stop_wave]] if channel == Reference::Player::WAVE_CHANNEL)]
            else
              index = what & 0x1F
              return [[:note, name, logged_frequency(what, row)]] if index >= program::LANE_LOGGED

              channel = effect.channels.fetch(index)
              part = IR::Tunes.declared_songs(@rom.built.source_program).fetch(effect.song_number - 1).voices.fetch(index)
              kind = IR::Tunes.part_kind(part)
              frequency = logged_frequency(what, row)
              volume = kind == :square ? level / DSPWrites::VOLUME_STEP : logged_volume(what, row, level: level, part: part)
              [[:note, name, frequency], IR::Tunes.voice_entry(channel, name, frequency, volume, **logged_says(what, row)),
               *own_voice_words(what, row, part: part, frequency: frequency)]
            end
          end

          # The songs as the build laid them out for the sound program, read once a run.
          def compact_songs_played
            program = @rom.built.source_program
            @compact_songs_played ||= CompactSongs.of(program, waves: @rom.built.sound_voicing.waves,
                                                               recorded: CompactSongs.recorded_sounds_as_logged(program))
          end

          # The wave or noise voice's own entry for a note or rest of +part+ the program logged as
          # +what+ and +row+ (Reference::Player#log_wave_or_noise); none for a square's.
          def own_voice_words(what, row, part:, frequency:)
            case IR::Tunes.part_kind(part)
            when :wave
              return [[:stop_wave]] if frequency.zero?

              [[:wave, { shape: logged_wave(logged_row(what, row), part), frequency: frequency, volume: part.volume }]]
            when :noise
              return [[:noise, nil]] if frequency.zero?

              [[:noise, { pitch: frequency, decay: part.decay, volume: part.volume, metallic: logged_metallic?(logged_row(what, row)) }]]
            else []
            end
          end

          # The console's entries and the program's in the interpreter's order: an entry the console
          # logged with m marks gone comes after every wake up to the m-th, and before the rest.
          def merged_sound_entries
            merged = []
            wakes = []
            waiting = @spc_entries.dup
            take = lambda do
              wake, entry = waiting.shift
              wakes << wake
              merged << entry
            end
            console_entries_by_wake.each do |entry, marks|
              take.() while waiting.first && waiting.first.first <= marks
              wakes << nil
              merged << entry
            end
            take.() until waiting.empty?
            @logged_wakes = wakes
            merged
          end

          # The console's entries in the order they fall among the program's wakes, each with the
          # wake it comes after. A play or a stop of a recording is logged by the wake that hears
          # it, before that wake's notes, so it falls after the console's entries of every pass up
          # to then; one no wake has heard is left out.
          def console_entries_by_wake
            plain = []
            heard = []
            @cpu_entries.each_with_index do |entry, number|
              if (turn, = @play_turns[number])
                heard << [entry, @turn_wakes[turn] - 1] if @turn_wakes.key?(turn)
                next
              end
              # Worked out as the logs are merged: where the wake at a blank falls is known only
              # once the sound unit has read its counter (#move_wake_at_blank).
              marks = console_entry_wakes(@cpu_marks[number])
              marks = [marks, @stopped_pass.wakes].min if @stopped_pass && number >= @stopped_pass.logged_before
              plain << [entry, marks]
            end
            return plain if heard.empty?

            merged = plain.flat_map do |entry, marks|
              before = heard.take_while { |_, wake| wake < marks }
              heard = heard.drop(before.size)
              before << [entry, marks]
            end
            merged + heard
          end

          def in_interpreter_words(entries) = entries.map { |entry| Music.interpreter_entry(entry) }

          # The game halted: its picture shown once more (a painted screen's copied over several
          # blanks, Runtime::Paint); the moment is the end of the run.
          #
          # A game whose songs play on once it is over (IR::Tunes.plays_past_end?) goes on logging
          # sound, and the interpreter's run is over where the game is. So its sounds are counted as
          # it is found halted, and the frames after are played to their ends, since it goes on
          # reaching the places that stop the emulator part way through one (#watch_pass_ends).
          def finish_after_halt
            @halted = true
            plays_on = IR::Tunes.plays_past_end?(@rom.built.source_program)
            sounds = read_sounds if plays_on
            keep_recordings_at_halt if plays_on
            (1..passes).last(Runtime::Frame::STEPS_KEPT).each { |pass| note_frames_took(pass) unless @frames_took.key?(pass) }
            frames = 0
            until shown_pass == Runtime::Frame::END_SHOWN || frames > LONGEST_PASS_FRAMES
              play_frame
              frames += 1
            end
            play_frame
            play_frame while plays_on && stopped_mid_frame?
            @sprites = read_sprites
            record_moment(:end, read_variables, read_lists, picture_now(read_camera), plays_on ? sounds : read_sounds)
          end

          # Plays on until the frame ends or a pass has ended (#watch_pass_ends), reading each pass's sound log
          # as its wait ends (#read_pass_boundary) on the way. The next call goes on from where this one
          # stopped, within the same frame.
          def run_to_pass_or_frame_end
            loop do
              reached = @core.run_to_watch_or_frame_end
              @stopped_mid_frame = reached != :frame_ended
              return unless reached == 1

              read_pass_boundary
            end
          end

          def stopped_mid_frame? = @stopped_mid_frame

          # A pass that ended inside a blank is found where it ended, since no frame ends while the game
          # waits (#watch_pass_ends).
          def pass_found?(last_read) = stopped_mid_frame? ? passes > last_read : super

          def play_frame
            unless @stopped_mid_frame
              @frames_played += 1
              set_buttons(@pass_presses ? buttons_of_pass(2) : Array(@input_script.call(1))) if @frames_played == @frame_one_at
              decide_buttons
            end
            run_to_pass_or_frame_end
            note_console_frames
            return if @stopped_mid_frame

            note_sound_stamps
            read_wake_after_frame if @wakes_watched
            @loudest_each_frame << (@core.take_audio.map(&:abs).max || 0)
            return unless @watch_picture

            colors = @core.colors
            @black_each_frame << colors.none?(&:positive?)
            @picture_each_frame << RunComparison.picture_check(colors)
            @frame_watcher&.call(colors)
          end

          # The emulator's picture, each pixel the 15-bit colour the console holds, and where the
          # camera put the view, [x, y], as the pass left it. A game of big pixels is read a pixel
          # of its small picture at a time, the top left of each square the console shows it as, as
          # the interpreter plays it (Testing::Pictures#pixel_squares_of).
          def picture_now(camera)
            shown = @core.colors
            width = @core.width
            height = @core.height
            if @pixel_size > 1
              shown = (0...(height / @pixel_size)).flat_map do |y|
                (0...(width / @pixel_size)).map { |x| shown[(y * @pixel_size * width) + (x * @pixel_size)] }
              end
              width /= @pixel_size
              height /= @pixel_size
            end
            Picture.new(shown: shown, width: width, height: height, camera_x: camera[0], camera_y: camera[1])
          end

          # Where a painted screen's camera puts the view, as the game gave it (Runtime::Paint's
          # CAMERA); [0, 0] for a screen with no camera.
          def read_camera
            return [0, 0] unless @places.runtime.key?(Runtime::Paint::CAMERA)

            at = runtime_place(Runtime::Paint::CAMERA)
            [word(at + Runtime::Paint::CAMERA_X), word(at + Runtime::Paint::CAMERA_Y)]
          end

          # The sprites the game placed in its last pass, back to front, as the interpreter gives them
          # (Reference#sprites): the runtime keeps a row for each (Runtime::Picture::DRAWN) — whose,
          # which picture, where — and SpriteNames turns the numbers back into names.
          def read_sprites = @places.drawn_sprite_rows(@drawn_sprites) { |address| half(address) }

          # The sprites the cartridge's last drawing kept to their old poses (Runtime::PoseRooms),
          # noted by the drawing's number: each sprite's name and the picture it was shown with.
          def read_pose_waits
            rooms = @places.pose_rooms or return

            instead = runtime_place(Runtime::PoseRooms::INSTEAD)
            waits = rooms.sprites.each_with_index.filter_map do |name, room|
              number = half(instead + (room * 2))
              [name, number] unless number == Runtime::PoseRooms::NONE
            end
            @waits_noted[half(runtime_place(Runtime::PoseRooms::DRAWINGS))] = waits.to_h unless waits.empty?
          end

          # A pool's list read back where its layout placed its slots (Lowering#slot_places), any other
          # list a slot after another.
          def slot_place_of(name, width) = @places.slot_places.fetch(name) { super }

          def unsigned_list?(name) = @places.unsigned_lists.include?(name)

          # Each variable as the interpreter holds it: one kept in two bytes (HalfVariables) read with
          # its sign spread upward, since the bytes after it are another variable's.
          def read_variables
            @places.variables.to_h do |name, address|
              bytes = @places.variable_bytes(name)
              [name, bytes < 4 ? read_slot(address, bytes) : word(address)]
            end
          end

          # The game's memory, work RAM or the Super FX chip's, by the address its code uses
          # (Diagnostics::SNESMemory, which the finished-cartridge reader reads through too).
          def byte(address) = Diagnostics::SNESMemory.read8(@core, address)
          def half(address) = Diagnostics::SNESMemory.read16(@core, address)
          def read32(address) = Diagnostics::SNESMemory.read32(@core, address)
          def write32(address, value) = @core.wram_write32(Diagnostics::SNESMemory.work_ram_offset(address), value)

          def state = half(runtime_place(Runtime::Frame::STATE))
          def waiting? = half(runtime_place(Runtime::Frame::WAITING)) == 1

          # FAULT: what went wrong (a word), the list's place (three bytes and a spare), and two
          # numbers that show how (four bytes each).
          def read_fault
            at = runtime_place(Runtime::Frame::FAULT)
            [half(at), read32(at + Runtime::Frame::FAULT_LIST) & 0xFFFFFF, word(at + Runtime::Frame::FAULT_FIRST),
             word(at + Runtime::Frame::FAULT_SECOND)]
          end

          def console_fault_message(code, first, second)
            return super unless code == CartridgeFaults::CELLS_FULL

            raise RunComparison::CartridgeStopped, "the Super Nintendo cartridge stopped: the game changed more than " \
                                "#{Runtime::Picture::MOST_CELLS} cells of its backgrounds in one pass, more than its " \
                                "queue for the blank holds"
          end
        end
      end
    end
  end
end
