# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class DOS
        # A DOS program played in the emulator with nobody watching, driven and read back through the calls a
        # test makes on Backends::Reference (CartridgeHeadlessRun says how a pass is read). What is DOS's own:
        # its numbers read by offset into the data segment, low byte first; its picture read from the game's
        # own and the card's palette; its buttons as keys, by the shared names; and a run of no frames ending before
        # the picture is on.
        #
        # THE PICTURE A PASS DREW IS READ AS THE GAME WAITS AT ITS END. The program draws into a picture of its
        # own in memory and sends it to the card as the retrace begins, by when the next pass is drawing over
        # it. So the reader takes the game's own picture the moment the game is found waiting, and that is
        # the pass's picture; what the card shows a frame later is the same (test_dos_drawing.rb holds it to that).
        #
        # What a frame's end cannot tell is noted inside the pass (PassWatch). The reader looks once
        # a frame, and the program can then be part way through a pass's last work, or a pass
        # further on. So the sounds a pass had logged, the song it left on, the buttons it took and
        # the moment its palette went to the card are noted as the processor reaches them.
        #
        # THE PICTURE'S COLOURS. The card keeps a number a pixel and a palette of 256 colours of six bits a
        # channel. The reader gives each pixel the 15-bit colour the interpreter paints with: its palette
        # entry's six bits a channel, less the lowest bit (Runtime.dac_of widened each of the five to six).
        class HeadlessRun < CartridgeHeadlessRun
          # The picture a pass drew, a palette entry a pixel, and the pass that drew it.
          DrawnPicture = Data.define(:pass, :entries)

          # How many passes' palettes are kept: one is read no later than the send after it.
          PALETTES_KEPT = 3

          # The buttons a game names, as ruby-dos-emulator names the keys they are.
          KEYS = Console::DOSHardware::BUTTON_KEYS

          # A keyboard has no motor, so it never runs (Reference#motor_on?).
          def motor_on? = false

          # The sound log up to the moment the run ended, or the one at the frame boundary a watching block is
          # asked at, in the interpreter's words (the build's sound_entries, by the number the program's own
          # log keeps: Runtime::Sound). It is the test's to clear as it watches, as the interpreter's is: what
          # comes after is added to what the test left.
          def audio
            @audio.concat(in_interpreter_words(@logged_entries[@audio_handed...@sounds])) if @sounds > @audio_handed
            @audio_handed = [@audio_handed, @sounds].max
            @audio
          end

          # The sound log up to the moment the run ended, every entry, whatever a test did to #audio.
          def audio_played = in_interpreter_words(@logged_entries.take(@sounds))

          # The same, as the program logged it: a song's stop names the song, so the chip writes it meant can be
          # told (SongTable.stop_entry).
          def audio_as_logged = @logged_entries.take(@logged_total || @sounds)

          # The recordings sounding in the running program, by name (the emulator is gone when a run is over, so
          # each moment keeps what it read).
          private def read_active_samples
            return [] unless @places.runtime.key?(Runtime::Samples::VOICE_TABLE)

            table = runtime_place(Runtime::Samples::VOICE_TABLE)
            recordings = Array.new(Runtime::Samples::VOICES) do |voice|
              at = table + (voice * Runtime::Samples::VOICE_BYTES)
              half(at + Runtime::Samples::ON).zero? ? nil : @places.sound_entries.fetch(half(at + Runtime::Samples::NAME)).last
            end.compact
            recordings + read_active_chip_logs
          end

          # The logs of AdLib writes playing, by name, after the recordings (Runtime::ChipLogs).
          private def read_active_chip_logs
            return [] unless @places.runtime.key?(Runtime::ChipLogs::VOICE_TABLE)

            table = runtime_place(Runtime::ChipLogs::VOICE_TABLE)
            Array.new(Runtime::ChipLogs::VOICES) do |voice|
              at = table + (voice * Runtime::ChipLogs::VOICE_BYTES)
              half(at + Runtime::ChipLogs::ON).zero? ? nil : @places.sound_entries.fetch(half(at + Runtime::ChipLogs::NAME)).last
            end.compact
          end

          private def in_interpreter_words(entries) = entries.map { |entry| SongTable.interpreter_entry(entry) }

          # Every write the program made to the AdLib, as [frame, register, value], oldest first: what the
          # emulator's core logged (RubyDOSEmulator::Core#take_opl_writes), for a game that makes sound.
          attr_reader :opl_writes

          # Where the program reached its sound routines and what the machine's hardware did
          # meanwhile (SoundClock), for a game on a sound driver's timer; nil for any other.
          attr_reader :sound_clock

          # What was heard: the loudest sample in each frame from power-on, a number from 0 to 32768, for a
          # game that makes sound.
          attr_reader :loudest_each_frame

          # The pitch the card sounded in each frame, in hertz, found from the wave's own length (nil for
          # a frame with none, or no one pitch). A test listens with it where a log and a register could share a mistake.
          attr_reader :pitch_each_frame

          # The rest of what the interpreter answers, each refused by name.
          refuses :mixed_sound

          # The names of the recordings sounding now, one for each voice that sounds, in the order of the voices
          # (Reference#active_samples): what the program counts frame by frame (Runtime::Samples).
          def active_samples = @active_samples || []

          # Give the PC's clock chip the date and time +time+ shows as the program starts, from which the
          # program counts on by its frames, as the interpreter's #clock_at does. With +set: false+ the chip
          # says its battery did not keep the time. A PC always has a clock, so a run never told one has
          # NO_TIME_GIVEN, and never the time of the machine the test runs on.
          def clock_at(time, set: true)
            @clock_started = time
            @clock_set = set
            self
          end

          NO_TIME_GIVEN = IR::Clock::UNTOLD_START

          private

          # The time the clock chip is given, and whether it says its battery kept it: what the run was told,
          # to the whole second, since the chip holds no part of one. A checked run tells the interpreter
          # the same.
          def clock_given
            time = @clock_started || NO_TIME_GIVEN
            Time.utc(time.year, time.month, time.day, time.hour, time.min, time.sec)
          end

          def clock_given_set? = @clock_set != false

          def kit = Console.for(:dos)

          # The song the player is on. The runtime moves the songs on as a pass ends
          # (Runtime::Music.emit_pass_end), so that is the interpreter's at the boundary: a song
          # that has played to its end is on until the next step, as the interpreter's is
          # (Reference::Player). The game is marked as waiting before the step, not after it, so
          # that the reader can take the pass while the step runs: marked after, a step of the
          # heaviest music holds the next pass back a few frames. A look at a frame's end can then
          # find the song as it was before the step, so a pass's own song is read where the pass
          # ended (#song_at_pass_end).
          def next_song_number = music_field(Runtime::Music::PLAYING, 4)

          # The song the player was on as +pass+ ended, its step taken, by its name (PassWatch). A
          # look at a frame's end can fall part way through that step.
          def song_at_pass_end(pass)
            number = @pass_watch.end_of(pass).playing or return nil
            IR::Tunes.song_numbered(@built_for, number & 0xFFFF)
          end

          # The buttons each pass took are noted where it ended (#note_buttons_taken) and not as the
          # reader finds it (CartridgeHeadlessRun#note_buttons_held): by then the retrace can have
          # written the next pass's over them.
          def note_buttons_held(_pass) = nil
          def note_running_pass_buttons(_last_read) = nil

          def note_buttons_taken(pass, ended)
            @buttons_held[pass] ||= buttons_named([ended.held]) if @pass_presses
          end

          # A field of the player's, a word of the data segment, nil for a game with no player. Its low half
          # is read, which holds a song's number.
          def music_field(name, _bytes)
            return nil unless @places.runtime.key?(name)

            half(runtime_place(name))
          end

          # The size of the screen the program was built for: its variant's, or the plain one.
          def screen_size = [screen_built_for.width, screen_built_for.height]

          # The screen the program was built for (DOS::Screen), worked out once for each program played.
          def screen_built_for = (@screens ||= {}.compare_by_identity)[@places] ||= Screen.of(@places.source_program)

          # THE PROGRAM IS HELD AT ITS START (the kit opens it so, see Core::START_GATE_AT) and is let go with
          # the frame about to be played, so its first pass ends in the first frame the reader sees. Nothing
          # is played before but the frames the program takes to reach its gate: DOS's own start-up is in them.
          def power_on
            @core.clock_at(clock_given, kept: clock_given_set?)
            frames = 0
            until @core.gate_closed?
              run_setup_frame
              frames += 1
              refuse_stuck_game!(1) if frames > LONGEST_PASS_FRAMES
            end
            press_before_first_pass
            write32(runtime_place(Runtime::Frame::READER_HOLDS), 1) # each pass waits to be read (Frame::READER_HOLDS)
            start_sound_clock
            start_pass_watch
            @core.release_gate
            set_buttons(@pass_presses ? buttons_of_pass(2) : buttons_sent(1))
            @decided = 1
          end

          # A flat program that faulted is said to have faulted, and at which vector, not to be stuck in a pass
          # (Runtime::Flat::FAULT_MARK_AT). One whose A20 line stayed off is said to be that.
          def refuse_stuck_game!(pass)
            mark, vector = @core.peek(Runtime::Flat::FAULT_MARK_AT, 2).bytes
            if mark == Runtime::Flat::FAULT_MARK && vector == Runtime::Flat::A20_LOST_FAULT
              raise RunComparison::StuckPass,
                    "The DOS program ended, in or before pass #{pass}: the computer would " \
                    "not turn on its memory above 1 MB again after a call to DOS."
            end
            if mark == Runtime::Flat::FAULT_MARK
              raise RunComparison::StuckPass, "The DOS program stopped on a processor fault (vector #{vector}) " \
                                              "in 32-bit protected mode, in or before pass #{pass}."
            end

            super
          end

          # A KEY PRESSED BEFORE A FRAME IS PLAYED IS READ AT THE RETRACE AFTER THAT FRAME'S. A frame ends as
          # the card finishes the picture's last line, a few lines before the retrace at which the program
          # takes its buttons, and the emulator hands a key to its keyboard once that retrace has ended
          # (ruby-dos-emulator's probe patch says why), so it is read at the next: which is what a person's key
          # is too, down some time in one frame and read as the next begins.
          #
          # So the keys sent now are the buttons of the frame after the one about to begin. The runtime counts
          # frames only where a wait ends (FRAMES), and a pass may be part way through several, so the frame
          # about to begin is counted from the timer as the runtime counts it: the frames to the last wait's
          # end, and the timer's ticks since, rounded to frames. The first frame's keys are sent as the gate
          # opens (#power_on), after the program has taken the ones held from power-on for its first pass.
          def next_screen_frame
            frame = Runtime::Frame
            ticks = read32(runtime_place(frame::TIMER_TICKS)) - read32(runtime_place(frame::TICKS_MARK))
            since_last_wait = (ticks + (Runtime::TICKS_A_FRAME / 2)) / Runtime::TICKS_A_FRAME
            read32(runtime_place(frame::FRAMES)) + since_last_wait + 1
          end

          # The buttons held from power-on are down before the game's first pass begins, as a console's are:
          # the keys are pressed while the program waits at its gate, and frames are played there until the
          # program's keyboard interrupt has heard of every one.
          def press_before_first_pass
            return if @held.empty?

            set_buttons(@held)
            down = Buttons.mask(@held.map(&:to_sym) & KEYS.keys)
            frames = 0
            until read32(runtime_place(Runtime::Frame::KEY_HELD)) & down == down
              run_setup_frame
              frames += 1
              next unless frames > LONGEST_PASS_FRAMES

              raise CannotAnswer, "the DOS program never heard the keys held from power-on " \
                                  "(#{@held.join(', ')}): its keyboard interrupt did not take them."
            end
          end

          # The buttons a game names, as keys, and the PC keys a test names
          # (Buttons::KEYBOARD_NAMES), which are the core's own names. One the keyboard has no key
          # for is one no program for it can read, so it is not pressed.
          def set_buttons(buttons)
            names = buttons.map(&:to_sym)
            @buttons_down = names
            @core.press(names.filter_map { |button| KEYS[button] || (button if Buttons.key?(button)) })
          end

          # A RUN OF NO FRAMES ends as the first pass does, before anything is shown. The interpreter shows a
          # display switched off as a plain white picture (Reference::Framebuffer::HELD_OFF), so that is the
          # picture the run ends on, and the game goes no further.
          def ends_before_first_picture?(frames) = frames.zero?

          def end_before_first_picture(variables, lists, sprites, sounds, camera)
            hold_at_last_pass
            # The pass is found before its last work is done, which the moment is read from.
            frames = 0
            until @pass_watch.end_of(last_pass_found)
              play_frame
              frames += 1
              refuse_stuck_game!(last_pass_found) if frames > LONGEST_PASS_FRAMES
            end
            @sprites = sprites
            width, height = screen_size
            off = Array.new(width * height, Reference::Framebuffer::HELD_OFF)
            picture = Picture.new(shown: off, width: width, height: height, camera_x: camera[0], camera_y: camera[1])
            record_moment(:end, variables, lists, picture, sounds)
          end

          # The buttons are decided from the first frame on, not from the first pass's end as on a console
          # (CartridgeHeadlessRun#decide_buttons): the runtime counts the frames of its first pass by the
          # timer, as it counts every pass's, so a first pass of several frames reads each frame's keys.
          def start_run(_program)
            @logged_entries = []
            @logged_total = nil
            @sounds = 0
            @audio = []
            @audio_handed = 0
            @opl_writes = []
            @sound_clock = nil
            @loudest_each_frame = []
            @pitch_each_frame = []
            @left_before = nil
            @card_palettes = {}
            @pass_to_release = nil
            @buttons_down = []
            @frames_recorded = 0
            @frames_played = 0
            @picture_before = nil
            @stopped = false
            @deciding = true
          end

          # EVERY FRAME'S BUTTONS ARE SENT, OR THE RUN SAYS IT COULD NOT. The frame about to begin is counted
          # from the timer (#next_screen_frame), and where the count moves on by more than one between two
          # frames played, the frames between were played with the keys sent last still down. The interpreter
          # is handed those keys for them, which is what the program read; a script that gives other buttons
          # for such a frame cannot be played as it was written, and the run refuses it.
          def decide_buttons
            return unless @deciding
            return give_buttons_by_pass if @pass_presses

            frame = next_screen_frame
            return if frame == @decided

            (@decided + 1...frame).each { |skipped| send_skipped_frame(skipped) }
            @decided = frame
            set_buttons(buttons_sent(frame))
          end

          # A key sent before a frame is read at the retrace after that frame's. While the game
          # waits, the retrace that ends the wait is too near for it, so the keys sent are those of
          # the pass after. A pass that has ended and is not shown yet is still drawing, which takes
          # it past the next retrace, so the keys of the pass about to start are in time.
          def pass_to_give
            running = !waiting? && shown_pass < passes
            # Marked as waiting before the music's step: a pass not ended yet has its retrace to
            # come.
            still_ending = waiting? && @pass_watch.end_of(passes).nil?
            running || still_ending ? passes + 1 : passes + 2
          end

          def held_words = [read32(runtime_place(Runtime::Frame::HELD))]

          # The frame +frame+, over which the keys of the frame before it stayed down.
          def send_skipped_frame(frame)
            down = scripted_buttons(frame - 1).map(&:to_sym).sort
            asked = scripted_buttons(frame).map(&:to_sym).sort
            unless asked == down
              raise CannotAnswer, "the #{kit.title} run could not send the buttons for frame #{frame} " \
                                  "(#{asked.join(', ')}): the program counted that frame and the one after it " \
                                  "between two frames the run played, so the keys of frame #{frame - 1} stayed down"
            end

            buttons_sent(frame)
          end

          # The game's own picture as the game waits at the end of the pass: the picture the pass drew, a
          # palette entry a pixel. Its colours are the card's palette once the pass is shown (#picture_of_pass).
          def read_picture_drawn = DrawnPicture.new(pass: passes, entries: entries_drawn_now)

          # THE CARD IS HELD TO THE GAME'S PICTURE on every pass. What a pass drew is read from the game's own
          # picture, so a row the runtime never sent to the card would otherwise go unseen. By the time a pass
          # is found waiting, the retrace before it has sent the card the pass before: the card's memory must
          # be that pass's picture, byte for byte. A game that stopped has shown its last picture, and the
          # card must be that one.
          def refuse_card_not_showing!(picture)
            return if picture.nil? || card_pixels(picture.bytesize) == picture

            raise CardNotSent, "the #{kit.title} program's card does not show the picture the game drew: " \
                               "a row that changed was not sent to it"
          end

          # The card's first +count+ pixels, a palette entry each, however the screen's mode keeps them in its
          # four planes: Mode X as the emulator keeps them, the plain mode spread out (Core#chained_pixels).
          def card_pixels(count)
            return @core.vga_memory.byteslice(0, count) if screen_built_for.mode == :mode_x

            @core.chained_pixels(count)
          end

          # The card showing something other than what the game drew.
          class CardNotSent < StandardError; end

          # A pass's picture has the colours of the palette as the pass is shown. A fade or a tint
          # moves the palette and not the picture, and the program sends the moved palette to the
          # card as the retrace begins, with the picture. So the entries are taken as the game is
          # found waiting, and their colours at the first frame's end after the card was sent that
          # pass's, before the next retrace sends the next's (#read_arrivals): by the time the pass
          # is read, that retrace can have come.
          def picture_of_pass(camera, drawn)
            palette = @card_palettes.fetch(drawn.pass) do
              raise CardNotSent, "the #{kit.title} program's card does not show the picture the game drew: " \
                                 "pass #{drawn.pass}'s was never sent to it"
            end
            picture_of(drawn.entries, camera, palette: palette)
          end

          # A pass's picture is on the screen once the card shows it or a later one. The reader
          # looks once a frame, and a picture whose sending runs past the frame's end, into the
          # lines before the retrace (the whole screen sent as a scene comes up), is followed at
          # that retrace by the next pass's, sent before the program is held for the reader
          # (Runtime::Frame::READER_HOLDS holds a pass after its picture is sent): the reader finds
          # the next shown, never this. Its entries were taken at its end, and its colours as the
          # card was sent them. A stopped game's last picture is the halt's to read
          # (#finish_after_halt).
          def pass_on_screen?(pass)
            shown = shown_pass
            shown >= pass && shown != Runtime::Frame::END_SHOWN
          end

          # Where the view was over the game's picture when the picture shown was last made (Runtime::View);
          # [0, 0] for a game with neither a camera nor blocks, which has no such picture.
          def read_camera
            return [0, 0] unless @places.runtime.key?(Runtime::View::SHOWN_X)

            [Runtime::View::SHOWN_X, Runtime::View::SHOWN_Y].map { |name| [read32(runtime_place(name))].pack("V").unpack1("l<") }
          end

          # The sprites the pass placed, from the runtime's table (Runtime::Sprites), in the order they are drawn.
          def read_sprites
            sprites = Runtime::Sprites
            return [] unless @places.runtime.key?(sprites::PLACED)

            table = runtime_place(sprites::TABLE)
            row_bytes = @places.runtime.key?(sprites::TURNED) ? sprites::TURNED_ENTRY_BYTES : sprites::ENTRY_BYTES
            Array.new(half(runtime_place(sprites::PLACED))) do |i|
              name, picture, _, _, x, y = Diagnostics::DOSMemory.bytes(@core, table + (i * row_bytes), sprites::ENTRY_BYTES)
                                                               .unpack("s<2v2l<2")
              @drawn_sprites.row(name, picture, x, y)
            end
          end

          # The moment of +frame+ — a pass's number, or :end for the moment the run ended on.
          def record_moment(frame, variables, lists, picture, sounds)
            @setting_up = read32(runtime_place(Runtime::Frame::SETTING_UP))
            @logged_total = sounds if frame == :end
            sounds = sounds_at_moment(frame, sounds)
            sounds = log_queued_own_sounds(sounds) if frame == :end && !@stopped && on_timer?
            @music_playing = song_at_slot(frame) if on_timer? && frame != :end
            @music_playing = song_at_pass_end(pass_of(frame)) unless on_timer? || @stopped
            @sounds = sounds
            @active_samples = read_active_samples
            @vars = variables
            @lists = lists
            @screen = picture
            @moments << Moment.new(frame: frame, variables: variables, picture: picture_check_of(picture.shown),
                                   sounds: sounds, sprites: @sprites, collections: game_state.except(:vars), sounding: [])
            @on_vblank&.call(frame) unless frame == :end
          end

          # The game halted: its last picture is shown by the retrace that marks it, and the moment is the end
          # of the run. A halt places the sprites as the pass it ends would have, so they are read again.
          def finish_after_halt
            # The halting pass has no end of its own, and its buttons are still held.
            @buttons_held[passes + 1] ||= buttons_held_now if @pass_presses
            # No pass comes after the last wait to read its frames at: read them here.
            (1..passes).last(Runtime::Frame::STEPS_KEPT).each { |pass| note_frames_took(pass) unless @frames_took.key?(pass) }
            frames = 0
            until shown_pass == Runtime::Frame::END_SHOWN || frames > LONGEST_PASS_FRAMES
              play_frame
              frames += 1
            end
            @stopped = true
            @sprites = read_sprites
            play_frames_until_fade_ends if sound?
            record_moment(:end, read_variables, read_lists, picture_now(nil), read_sounds)
          end

          # THE FADE OF A BEEP GOES ON AFTER THE GAME STOPS (Runtime::Sound), so the frames it takes are played and
          # the card's writes for them are recorded: as many as the slowest fade lasts.
          def play_frames_until_fade_ends
            Runtime::Sound::FRAMES_A_FADE_TAKES.times { play_frame }
          end

          # One frame is one retrace of the card's, as the shipped program sees it.
          def play_frame
            @frames_played += 1
            decide_buttons unless @frames_played == 1
            @core.run_frame
            record_frame_sound if sound?
            read_arrivals
            release_read_pass
          end

          # Where the processor got to in the frame just played: the places inside each pass
          # (PassWatch) and the sound's routines (SoundClock). The card's palette is kept for the
          # latest pass it was sent, as first seen, which is before the next retrace can send
          # another.
          def read_arrivals
            dropped, records = @core.take_arrivals
            others = @pass_watch.read(dropped, records) { |pass, ended| note_buttons_taken(pass, ended) }
            @sound_clock&.read(dropped, others)
            @card_palettes[@pass_watch.sent_pass] ||= @core.palette
            @card_palettes.shift while @card_palettes.size > PALETTES_KEPT
          end

          # A frame played before the game's first pass is over: the program's start-up and the wait for held keys.
          def run_setup_frame
            @core.run_frame
            record_frame_sound if sound?
          end

          # What the card was written and what it sounded in the frame just played.
          def record_frame_sound
            written = @core.take_opl_writes(timed: true)
            @opl_writes.concat(written.map { |write| write.first(3) })
            @sound_clock&.read_opl_writes(written)
            @sound_clock&.read_raises(*@core.take_raises)
            heard = @core.take_audio
            @loudest_each_frame << (heard.flatten.map(&:abs).max || 0)
            @pitch_each_frame << pitch_heard(heard)
            @frames_recorded += 1
          end

          # The pitch of one frame's +heard+ samples (pairs, left then right) by Diagnostics::FramePitch, which reads
          # the left side beside the frame before's; nil for silence or a sound with no one pitch.
          def pitch_heard(heard)
            left = heard.map(&:first)
            pitch = left.map(&:abs).max.to_i < 100 ? nil : Diagnostics::FramePitch.hertz_of(left, rate: @core.sample_rate, before: @left_before || [])
            @left_before = left
            pitch
          end

          # Starts the emulator recording the sound's routines (SoundClock) in a game on a driver's
          # timer, as the program waits at its gate. The code is at the data segment less where the
          # build put it.
          def start_sound_clock
            return unless sound? && on_timer?

            data_at = Diagnostics::DOSMemory.linear(@core, 0)
            code_at = Diagnostics::DOSMemory.code_at(@core, @places)
            @sound_clock = SoundClock.new(code_at: code_at, labels: @places.labels,
                                          data_at: data_at,
                                          place: ->(name) { runtime_place(name) })
            @core.watch_arrivals(@sound_clock.watches)
            @sound_clock.read_raises(*@core.take_raises) # what the machine did before it was held at its gate
          end

          # Starts the emulator noting the places inside each pass (PassWatch), as the program waits
          # at its gate.
          def start_pass_watch
            @pass_watch = PassWatch.new(code_at: Diagnostics::DOSMemory.code_at(@core, @places), labels: @places.labels,
                                        data_at: Diagnostics::DOSMemory.linear(@core, 0), places: @places.runtime)
            @core.watch_arrivals(@pass_watch.watches)
          end

          # A GAME ON A DRIVER'S TIMER HAS WAKES PLAYING FROM THE TIMER'S INTERRUPT while a pass's
          # last frame goes by, so what the sound log holds when the pass is found waiting is not
          # what the interpreter has at the pass's end. The runtime keeps, as each pass's retrace
          # ends it, how long the log was and which song was playing (Runtime::Music::SLOTS), and a
          # pass's moment is read from that.
          def on_timer? = @places.runtime.key?(Runtime::Music::SLOTS)

          def slot_of(pass) = runtime_place(Runtime::Music::SLOTS) + ((pass % Runtime::Frame::STEPS_KEPT) * Runtime::Music::SLOT_BYTES)

          # Whether the runtime has kept the slot of +pass+ yet: its first word is the pass's
          # number.
          def slot_kept?(pass) = !on_timer? || read32(slot_of(pass)) == pass

          def moment_ready?(pass, frames) = pass > frames || slot_kept?(pass)

          # How many sounds the moment of +frame+ holds, given +found+, how many the log held as the
          # pass was found waiting: the count kept as the pass's retrace ended, and for the moment
          # the run ends on the count of the last pass that ended with wakes (the wakes after it are
          # the interpreter's no more).
          def sounds_at_moment(frame, found)
            return found unless sound?
            # A game that stopped has logged all it will.
            return found if @stopped && !on_timer?

            count = logged_by_end_of(frame)
            # The pass can be found before its close has logged what it asked for and the retrace's
            # wake, so the entries counted here may not have been read yet.
            read_sounds if count > @logged_entries.size
            count
          end

          # How many sounds the log had counted for the moment of +frame+: on a driver's timer the
          # count its retrace kept, and otherwise the count as the pass ended (PassWatch), since the
          # music's step logs after the program is marked as waiting.
          def logged_by_end_of(frame)
            return @pass_watch.end_of(pass_of(frame)).logged unless on_timer?

            read32(frame == :end ? runtime_place(Runtime::Music::LOGGED_CLOSED) : slot_of(frame) + Runtime::Music::SLOT_LOGGED)
          end

          # The pass whose moment +frame+ is: the last one read, for the moment the run ends on.
          def pass_of(frame) = frame == :end ? last_pass_found : frame

          # The song playing as pass +pass+'s retrace ended, by its name, or nil for none.
          def song_at_slot(pass) = IR::Tunes.song_numbered(@built_for, read32(slot_of(pass) + Runtime::Music::SLOT_PLAYING) & 0xFFFF)

          # Whether the program makes sound, and so keeps a log of it (Runtime::Sound).
          def sound? = @places.runtime.key?(Runtime::Sound::LOGGED)

          # How many sounds the program's log holds now, those read into the log in the interpreter's words;
          # 0 for a game that makes no sound.
          def read_sounds
            return 0 unless sound?

            logged = read32(runtime_place(Runtime::Sound::LOGGED))
            if logged - @logged_entries.size > Runtime::Sound::LOG_LENGTH
              raise CannotAnswer, "the #{kit.title} program logged more than #{Runtime::Sound::LOG_LENGTH} sounds in one pass, " \
                                  "more than its sound log holds"
            end

            ring = runtime_place(Runtime::Sound::LOG)
            (@logged_entries.size...logged).each do |count|
              @logged_entries << @places.sound_entries.fetch(half(ring + ((count % Runtime::Sound::LOG_LENGTH) * 2)))
            end
            logged
          end

          # On a driver's timer the game's own sounds wait in the queue for their pass's end, which
          # the pass a run stops in does not come to (Runtime::Music, rt_own_sound_request). The
          # interpreter logs them as its run ends, so they are read from the queue into the log
          # after the first +found+ entries, those of the moment the run is read at. Gives how many
          # entries that moment then holds.
          def log_queued_own_sounds(found)
            music = Runtime::Music
            queued = Array.new(read32(runtime_place(music::QUEUE_COUNT))) do |i|
              runtime_place(music::QUEUE) + (i * music::QUEUE_ENTRY_BYTES)
            end
            numbers = queued.select { |at| read32(at) == music::QUEUE_OWN_SOUND }
                            .flat_map { |at| @places.own_sound_entries.fetch(read32(at + 4)) }
            return found if numbers.empty?

            @logged_entries = @logged_entries.take(found) + numbers.map { |number| @places.sound_entries.fetch(number) }
            @logged_entries.size
          end

          # The picture the game has drawn now, in the colours the card's palette has now.
          def picture_now(camera) = picture_of(entries_drawn_now, camera || read_camera)

          # The picture the player is shown as the game has drawn it now, a palette entry a pixel, with the
          # card held to the one before it (#refuse_card_not_showing!).
          def entries_drawn_now
            width, height = screen_size
            second = @places.second_picture
            after_data = DOS.picture_shown_after_data(screen_built_for, second: second)
            drawn = Diagnostics::DOSMemory.picture(@core, width * height, after_data: after_data)
            # A pass taken after its retrace, held for the reader (Runtime::Frame::READER_HOLDS), is on the card already.
            late = !@stopped && shown_pass == passes
            refuse_card_not_showing!(@stopped || late ? drawn : @picture_before)
            @picture_before = drawn
          end

          # +entries+ as 15-bit colours, each through +palette+, the card's as it is now unless
          # another is given.
          def picture_of(entries, camera, palette: @core.palette)
            width, height = screen_size
            colors = palette.map { |red, green, blue| (red >> 1) | ((green >> 1) << 5) | ((blue >> 1) << 10) }
            Picture.new(shown: entries.bytes.map { |entry| colors.fetch(entry) }, width: width, height: height,
                        camera_x: camera[0], camera_y: camera[1])
          end

          # The picture's check, worked out once for a picture shown frame after frame.
          def picture_check_of(shown)
            return @check_of_shown if shown == @shown_checked

            @shown_checked = shown
            @check_of_shown = RunComparison.picture_check(shown)
          end

          # The program's data segment, read and written by offset.
          def byte(offset) = Diagnostics::DOSMemory.read8(@core, offset)
          def half(offset) = Diagnostics::DOSMemory.read16(@core, offset)
          def read32(offset) = Diagnostics::DOSMemory.read32(@core, offset)
          def write32(offset, value) = Diagnostics::DOSMemory.write32(@core, offset, value)

          # The pass the program holds at its end has been read, so it goes on
          # (Runtime::Frame::READER_HOLDS), now or after a later frame (#keys_in_time?).
          def pass_taken(pass)
            @pass_to_release = pass
            release_read_pass
          end

          def release_read_pass
            return unless @pass_to_release && keys_in_time?(@pass_to_release)

            write32(runtime_place(Runtime::Frame::PASS_TAKEN), @pass_to_release)
            @pass_to_release = nil
          end

          # Whether the keys of the passes after +pass+ still arrive in time if it goes on now. A
          # key sent now arrives only after the next retrace.
          #
          # - A pass read after its retrace goes on just before the next one, where a short pass takes
          #   its buttons. Those of the pass after it must be down already.
          # - A pass read before its music step ended still has its retrace to come, which takes the
          #   buttons of the next pass: the ones down now. Held, the program cannot be sent the ones
          #   after them until that retrace, so it goes on only where the two are the same.
          def keys_in_time?(pass)
            return true unless @pass_presses

            after_next = buttons_of_pass(pass + 2)
            return same_buttons?(after_next, @buttons_down) if @pass_watch.sent_pass >= pass

            !@pass_watch.end_of(pass).nil? || same_buttons?(after_next, buttons_of_pass(pass + 1))
          end

          def same_buttons?(one, other) = one.map(&:to_sym).sort == other.map(&:to_sym).sort

          def state = read32(runtime_place(Runtime::Frame::STATE))
          def waiting? = read32(runtime_place(Runtime::Frame::WAITING)) == 1

          # FAULT: what went wrong, the list's place, and two numbers that show how, a word each.
          def read_fault
            at = runtime_place(Runtime::Frame::FAULT)
            [read32(at), read32(at + Runtime::Frame::FAULT_LIST), word(at + Runtime::Frame::FAULT_FIRST),
             word(at + Runtime::Frame::FAULT_SECOND)]
          end
        end
      end
    end
  end
end
