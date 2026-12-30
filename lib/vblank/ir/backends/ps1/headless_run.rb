# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class PS1
        # A PlayStation program played in the emulator with nobody watching, driven and read back through
        # the calls a test makes on Backends::Reference (CartridgeHeadlessRun says how a pass is read).
        # What is the PlayStation's own: its RAM read by address, low byte first; its picture read from
        # video RAM where the graphics chip is told to show it; its pad's buttons by the shared names; and
        # a run of no frames ending before the picture is on.
        #
        # The program starts on the emulator's first frame. Beetle PSX runs OpenBIOS when no BIOS of Sony's
        # is in its system folder, and ruby-ps1-emulator's patch starts the program at power-on there, so
        # no frames go by in a BIOS first. The frames the runtime counts start as the picture comes on, at
        # the end of the first pass, as every cartridge console's do.
        class HeadlessRun < CartridgeHeadlessRun
          include UnendedPassSounds
          include RunEndPlaces

          # The buttons a game names, as the emulator names the PlayStation pad's (Runtime::Pads says
          # which is which).
          PAD_BUTTONS = Ractor.make_shareable({ a: :cross, b: :circle, x: :triangle, y: :square, l: :l1, r: :r1,
                                                l2: :l2, r2: :r2, select: :select, start: :start, up: :up, down: :down,
                                                left: :left, right: :right })

          # Each player's buttons among +held+ (names as a test holds them, :p2_left), as the emulator's
          # ports take them: the first player's on port 0, and the second, third and fourth's on ports 1 to
          # 3, the second port's pad or a Multitap's plugs. A button the pad lacks is not pressed.
          def self.pad_buttons_by_port(held)
            Buttons.by_controller(Buttons.held_names(held).map(&:to_sym), controllers: Console::PLAYSTATION.controllers)
                   .map { |buttons| buttons.filter_map { |button| PAD_BUTTONS[button] } }
          end

          # The pad the build reads has no motor, so it never runs (Reference#motor_on?).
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

          # What the sound chip's registers held each time the game was found waiting at a pass's
          # end, each with how many entries the sound log held then: [entries, registers by their
          # distance from 1F801C00h], oldest first, and once more as the run ended for a game on a
          # driver's timer (#read_end_of_timer_run). A checked run holds them to the interpreter's
          # sound log as far as those entries (SPUWrites.after). Empty for a game that makes no
          # sound.
          attr_reader :spu_reads

          # The game's own sounds a program that plays on made after its halt, and what the chip's
          # registers held once its end was shown; nil where it made none (#sounds_of_playing_on).
          EndChipRead = Data.define(:own, :registers)
          attr_reader :end_chip_read

          # For each of #spu_reads, how many frames of the player had run, for a checked run to know
          # how far a slide has got. Nil where that is not known.
          attr_reader :frames_at_spu_reads

          # What was heard: the loudest sample in each frame from power-on, left or right, as a number from 0
          # to 32768.
          attr_reader :loudest_each_frame

          # Where the program reached the routines that say when its sound was made, with the
          # console's
          # clock (SoundClock), for a game on its sound driver's timer; nil for any other.
          attr_reader :sound_clock

          # Every sample the console made in a run that asked for them (+keep_sound+), left and right in turn,
          # 44100 pairs a second.
          attr_reader :sound_made

          # +keep_sound+ keeps every sample the console makes, for a test of what they are.
          def initialize(save: SaveImage.new, keep_sound: false)
            super(save: save)
            @keep_sound = keep_sound
          end

          # The recordings sounding at the moment the run ended, or the one a watching block is asked at
          # (Reference#active_samples): the program's own count (Runtime::Recordings), place by place, as the
          # interpreter's mixer keeps them voice by voice.
          def active_samples = (@sounding || []).map(&:name)

          # How loud recording +name+ sounds by its shape, out of Audio::Envelope::FULL: its first place's
          # level, as the program keeps it (Reference#level_of); nil when it is not sounding.
          def level_of(name) = (@sounding || []).find { |held| held.name == name }&.level

          # How loud each recording sounding plays, out of the mix's full, place by place as the program keeps
          # them (Reference#loudness_by_voice).
          def loudness_by_voice = (@sounding || []).map(&:loudness)

          # The recordings sounding in +run+ (this run, or the interpreter it is checked against), a voice
          # each in the order of the voices: its name, its shape's level and its loudness. A pass's moment
          # holds them, so a recorded note at the wrong loudness is a moment the two disagree on.
          def self.sounding_voices(run)
            run.active_samples.zip(run.loudness_by_voice).map { |name, loudness| [name, run.level_of(name), loudness] }
          end

          # Whose each recording sounding is as the run ended (Reference#sound_owners): :game for the game's
          # own, [:song, part] for a song's recorded part, [effect, part] for a sound effect's.
          def sound_owners
            effects = @places.sound_voicing&.effects || []
            (@held_at_end || []).map do |held|
              owner = held.owner
              if owner.zero? then :game
              elsif owner < Runtime::Recordings::EFFECT_OWNER then [:song, owner - 1]
              else [effects.fetch((owner >> 8) - 1), (owner & 0xFF) - 1]
              end
            end
          end

          # The plays that found every place busy, and the most of them songs held at one of those moments
          # (Reference#sound_drops), as the program counted them.
          def sound_drops
            places = Console::PLAYSTATION.recordings_at_once
            dropped, music_held = @drops || [0, 0]
            Diagnostics::SoundDrops::Reading.new(dropped: dropped, music_held: music_held, voices: places)
          end

          # The Advance's mix, a stream of sound its processor makes from every recording (Reference#mixed_sound):
          # a PlayStation plays each recording on a voice of its own sound chip (Runtime::Recordings), and
          # makes no such stream. What its chip makes of them is what Beetle PSX hands over (#sound_made); the
          # desktop builds' model of it (runtime/rg_spu.c) is held to that within each voice's tolerance, not
          # to the interpreter's mix, so no number here stands for the mix.
          def mixed_sound
            refuse_question!("a PlayStation plays each recording on a voice of its own sound chip, so it has no " \
                             "mixed sound to read.")
          end

          # The rest of what the interpreter answers, each refused by name.
          refuses :clock_at

          # How many lines the screen had drawn since the last blank began when +pass+ went to sleep, by
          # the pass's number as #frames_took has it, read off the console's line timer
          # (Runtime::Frame::END_LINES). For a pass that took several frames a blank began while it ran,
          # so this is how many lines too late it went to sleep to take a frame fewer. Nothing the
          # interpreter can answer: it has no screen drawing a line at a time.
          def lines_after_blank(pass) = @lines_after_blank.fetch(pass)

          private

          # The frames a pass took are kept a half each here (Runtime::Frame::STEPS), not a byte.
          def note_frames_took(pass)
            @frames_took[pass] = half(runtime_place(Runtime::Frame::STEPS) + ((pass % Runtime::Frame::STEPS_KEPT) * 2))
            @lines_after_blank[pass] = half(runtime_place(Runtime::Frame::END_LINES) + ((pass % Runtime::Frame::STEPS_KEPT) * 2))
          end

          def kit = Console.for(:ps1)

          # The PlayStation's player keeps the interpreter's fields
          # (CartridgeHeadlessRun#song_taken_up), a word each, whose low half is the number; and
          # what the pass asked of it waits in the sound program's queue until the pass's end
          # (Runtime::SoundClock), so the queue is read over them.
          def next_song_number
            music = Runtime::Music
            playing = music_field(music::PLAYING, 2) or return nil
            named = music_field(music::NAMED, 2)
            stopped = music_field(music::STOPS, 2) != music_field(music::STOPS_SEEN, 2)
            queued_requests.each do |routine, first, second|
              case routine
              when "rt_music_play" then named = first
              when "rt_music_play_from_list" then named = song_in_list(first, second) || named
              when "rt_music_stop"
                named = 0
                stopped = true
              end
            end
            ended = music_field(music::ENDED, 2)
            return 0 if ended.positive? && ended == named && !stopped

            named != playing || stopped ? named : playing
          end

          # The requests waiting for the pass's end, each as [the routine's name, a0, a1].
          def queued_requests
            clock = Runtime::SoundClock
            names = clock::SENT.to_h { |routine| [@places.code[routine], routine] }
            # What waits in a driver's timer's queue is not heard at its pass's end but at a wake
            # after it, and until that wake the interpreter's player is on the song it was on.
            return [] if @places.runtime.key?(Runtime::DriverTimer::ON)

            queue = runtime_place(clock::QUEUE)
            Array.new(read32(runtime_place(clock::QUEUED))) do |i|
              place = queue + (i * clock::REQUEST_BYTES)
              [names[read32(place)], read32(place + 4), read32(place + 8)]
            end
          end

          # The number of the song at place +which+ of song list +list+, or nil for a place past its
          # end.
          def song_in_list(which, list)
            table = @places.code.fetch("music_data")
            at = table + half(table + half(table + PS1::Music::LISTS_AT) + (list * 2))
            half(at + 2 + (which * 2)) if which < half(at)
          end

          def in_interpreter_words(entries) = entries.map { |entry| SongTable.interpreter_entry(entry) }

          def playing_recordings? = @places.runtime.key?(Runtime::Recordings::PLACES_STATE)

          # The recordings the places held at the moment of +frame+, place by place: as the pass's wait ended
          # (Runtime::Recordings::KEPT_BY_PASS), the interpreter's mix at that frame boundary, or as they are
          # now for the moment the run ended. None for a game that plays none.
          def recordings_at(frame)
            return [] unless playing_recordings?

            r = Runtime::Recordings
            held = if frame == :end
                     places_at_run_end
                   else
                     kept = (frame % Runtime::Frame::STEPS_KEPT) * r::PLACES
                     Array.new(r::PLACES) do |place|
                       PlaceState.new(recording: byte(runtime_place(r::KEPT_BY_PASS) + kept + place),
                                      level: byte(runtime_place(r::LEVELS_BY_PASS) + kept + place),
                                      loudness: half(runtime_place(r::LOUDNESS_BY_PASS) + ((kept + place) * 2)), owner: nil)
                     end
                   end
            held.reject { |place| place.recording.zero? }.map do |place|
              HeldRecording.new(name: @places.recording_names.fetch(place.recording - 1), level: place.level,
                                loudness: place.loudness, owner: place.owner)
            end
          end

          # Each place as the run ends (RunEndPlaces).
          def places_at_run_end = merge_run_end_places(places_now, @places_at_halt)

          def places_now
            r = Runtime::Recordings
            Array.new(r::PLACES) do |place|
              at = runtime_place(r::PLACES_STATE) + (place * r::PLACE_BYTES)
              PlaceState.new(recording: read32(at + r::HELD), level: read32(at + r::LEVEL), loudness: read32(at + r::LOUD),
                             owner: read32(at + r::OWNER))
            end
          end

          # A place's recording as a run reads it: its name, its level, its loudness, and whose it is (nil
          # where not read).
          HeldRecording = Data.define(:name, :level, :loudness, :owner)

          # A game that reads the third or fourth player is played with a Multitap in the second port, as a
          # person playing it with four would have.
          # The frames a run plays on past its end for the game's writes to its memory card to
          #   finish:
          # more than a file made new takes, and than the wait before a `save_var` is written again.
          CARD_FINISH_FRAMES = 900

          # A run leaves the save memory the game has in main memory, which holds every save it
          # made, as a console left on until the card was written would.
          def play(frames)
            @save_memory_left = @card_difference = nil
            super
            @save.replace_with_sav(@save_memory_left, from: "The PlayStation's save memory") if @save_memory_left
          end

          def play_passes(frames)
            super
            finish_card_writes(@rom.built.save_file) if @rom.built.save_file
          end

          # Reads the save memory the run ended with, then plays on until the card has all of it,
          # and keeps what differs of the game's file on the card for the check (#card_difference).
          # The frames are not the run's: nothing of them is noted. A game that writes on every pass
          # has no moment with nothing left to write, and its card is not compared.
          def finish_card_writes(file)
            @save_memory_left = save_memory_now(file)
            CARD_FINISH_FRAMES.times do
              break if card_written?

              @core.run_frame
            end
            return unless card_written?

            want = save_memory_now(file)
            got = file.memory_in(@core.memory_card)
            return if got == want

            at = (0...want.bytesize).find { |index| want.getbyte(index) != got.getbyte(index) }
            @card_difference = format("the save on the memory card at 0x%<at>X: the card has 0x%<got>02X, the game 0x%<want>02X",
                                      at: at, got: got.getbyte(at), want: want.getbyte(at))
          end

          def save_memory_now(file) = Diagnostics::PS1Memory.bytes(@core, runtime_place(Runtime::Saving::IMAGE), file.bytes)

          def card_written?
            [Runtime::Saving::OPEN, Runtime::Saving::COUNT].all? { |name| read32(runtime_place(name)).zero? }
          end

          def power_on
            start_sound_clock
            @core.plug_in_multitap if Runtime::Pads.reads_multitap?(@rom.built.source_program)
            @held = on_pads_read(@held)
            set_buttons(@held)
          end

          # The pads are read in the blank's interrupt and land in a buffer, and a pass takes the reading
          # the blank before it began (Runtime::Pads), as the console's own games do: a press reaches the
          # game a frame after the pad saw it. So the emulator's pads are handed each frame's buttons a
          # frame early, and the game has them on the frame the interpreter does.
          def decide_buttons
            return unless @deciding
            return give_buttons_by_pass if @pass_presses

            frame = next_screen_frame + 1
            return if frame == @decided

            @decided = frame
            set_buttons(buttons_sent(frame))
          end

          # Frame 1's buttons are read before the first pass starts: the reading the blank before it
          # begins, which the second pass takes. So they go on the pads as soon as the boot has read the
          # buttons held from power-on, which are the first pass's (Runtime::Pads::READ_AT_POWER_ON).
          def hand_over_frame_one
            return if @deciding || @frame_one_handed
            return unless read32(runtime_place(Runtime::Pads::READ_AT_POWER_ON)) == 1

            @frame_one_handed = true
            set_buttons(@pass_presses ? buttons_of_pass(2) : buttons_sent(1))
          end

          # A pad read at a blank is decoded at the next (Runtime::Pads), so what is given here is
          # read past the next blank. While the game waits, that blank ends the wait, so the buttons
          # given are those of the pass after. A pass that has ended and is not shown yet is still
          # drawing, which takes it past the next blank, so those of the pass about to start are in
          # time.
          def pass_to_give = !waiting? && shown_pass < passes ? passes + 1 : passes + 2

          def buttons_of_pass(pass) = on_pads_read(super)

          # The first two players in one word, the third and fourth in another, a half a player
          # (Runtime::Pads).
          def held_words
            names = [Runtime::Frame::HELD, Runtime::Pads::TAP_HELD].take_while { |name| @places.runtime.key?(name) }
            names.flat_map { |name| read32(runtime_place(name)).then { |word| [word & 0xFFFF, word >> 16] } }
          end

          # The buttons for +frame+ the build reads: a player past the pads it reads (Runtime::Pads.pads_read)
          # is not plugged in, so is not held, here or on the interpreter it is checked against, which
          # would count them connected.
          def buttons_sent(frame) = on_pads_read(super)

          # +buttons+ less those of players past the pads the build reads. A part pull is held or not,
          # as the pad's buttons are (Buttons.held_names).
          def on_pads_read(buttons)
            pads = Runtime::Pads.pads_read(@rom.built.source_program)
            Buttons.held_names(buttons).select { |name| Buttons.player_of(name.to_sym) <= pads }
          end

          # The buttons a game names, on the pads' (HeadlessRun.pad_buttons_by_port).
          def set_buttons(buttons)
            HeadlessRun.pad_buttons_by_port(buttons).each_with_index { |held, port| @core.set_buttons(held, port: port) }
          end

          # A run of no frames ends as the first pass does, before anything is shown
          # (CartridgeHeadlessRun#end_before_first_picture): the runtime turns the display on as the
          # first pass is shown (Runtime::Frame::DISPLAY_ON).
          def ends_before_first_picture?(frames) = frames.zero?

          # The display switched off is the graphics chip's own (its display-off bit, set by GP1(03h)).
          # The picture alone cannot tell: video RAM keeps whatever was drawn into it while the
          # display was off, and the chip shows nothing of it.
          def screen_forced_off? = @core.gpu_state.fetch(:display_off) != 0

          # The count is written as the picture comes on for the first pass, which may be after the game was
          # found waiting at that pass's end, so it is read again at every moment.
          def read_setting_up
            @setting_up = read32(runtime_place(Runtime::Frame::SETTING_UP)) if @places.runtime.key?(Runtime::Frame::SETTING_UP)
          end

          def start_run(_program)
            @sound_clock = nil
            @frame_clock = nil
            @frames_at_spu_reads = []
            @stopped_pass_frames = nil
            @setting_up = nil
            @frames_played = 0
            @frame_one_handed = false
            @lines_after_blank = {}
            @logged_entries = []
            @chip_entries = nil
            @end_chip_read = nil
            @unheard_entries_dropped = 0
            @sounds = 0
            @audio = []
            @audio_handed = 0
            @halted = false
            @places_at_halt = nil
            @spu_reads = []
            @loudest_each_frame = []
            @sound_made = []
          end

          # A pass's moment waits for the count of its sounds (#sounds_counted?), but for the moment the run
          # ends on.
          def moment_ready?(pass, frames) = pass > frames || sounds_counted?(pass)

          # How many entries the program's sound log holds now, those read into the log in the interpreter's
          # words, and the chip's registers kept beside the count (#spu_reads); 0 for a game that makes no
          # sound.
          def read_sounds
            return 0 unless sound?

            logged = read32(runtime_place(Runtime::Sound::LOGGED))
            read_sound_entries(logged)
            @spu_reads << [logged, @core.spu_registers]
            @frames_at_spu_reads << frames_run
            logged
          end

          # Starts the emulator recording the sound's routines (SoundClock) in a game on a driver's
          # timer, and each blank's wake in a game with none: which entries of the log a wake made,
          # and how far a slide has got.
          def start_sound_clock
            return unless sound?
            return watch_frame_wakes unless @places.runtime.key?(Runtime::DriverTimer::ON)

            @sound_clock = SoundClock.new(@places.code, ->(name) { runtime_place(name) })
            @core.watch_arrivals(@sound_clock.watches)
            @core.take_raises # starts the log
            @core.take_spu_writes # starts the log
          end

          def watch_frame_wakes
            @frame_clock = SoundClock.new(@places.code, ->(name) { runtime_place(name) }, watched: SoundClock::FRAMES_WATCHED)
            @core.watch_arrivals(@frame_clock.watches)
          end

          # How many of the player's frames had been run before the one each entry of the sound log
          # was made for, in order, where a slide counts from: a note struck inside a frame's wake
          # has that frame's word of its slide read after it, one struck by a timer's wake only the
          # next frame's.
          def frames_before_entries
            clock = @sound_clock || @frame_clock or return []
            frames = 0
            inside = false
            clock.arrivals.each_with_object([]) do |arrival, before|
              case arrival.kind
              when :blank_wake
                frames += 1
                inside = true
              when :blank_wake_returns then inside = false
              when :entry then before << (inside ? frames - 1 : frames)
              end
            end
          end

          # The frames of the player run so far, or nil where one is part way through or none is
          # watched.
          def frames_run
            clock = @sound_clock || (@frame_clock if slides?) or return
            clock.count(:blank_wake) if clock.count(:blank_wake) == clock.count(:blank_wake_returns)
          end

          def slides? = @places.code.key?("rt_music_slides")

          def sound? = @places.runtime.key?(Runtime::Sound::LOGGED)

          # How many entries the sound log held as pass +pass+'s wait ended.
          def logged_by_pass(pass) = half(logged_slot(pass) + 2)

          # Whether the program has kept that count for +pass+ yet: its slot carries the pass's number. True
          # for a game that makes no sound.
          def sounds_counted?(pass) = !sound? || half(logged_slot(pass)) == (pass & 0xFFFF)

          def logged_slot(pass)
            runtime_place(Runtime::Sound::LOGGED_BY_PASS) + ((pass % Runtime::Frame::STEPS_KEPT) * Runtime::Sound::LOGGED_SLOT_BYTES)
          end

          # The program's sound log read into the interpreter's words as far as +logged+ entries.
          def read_sound_entries(logged)
            if logged - @logged_entries.size > Runtime::Sound::LOG_LENGTH
              raise CannotAnswer, "the PlayStation program logged more than #{Runtime::Sound::LOG_LENGTH} sounds in one pass, " \
                                  "more than its sound log holds"
            end

            ring = runtime_place(Runtime::Sound::LOG)
            (@logged_entries.size...logged).each do |count|
              @logged_entries << @places.sound_entries.fetch(half(ring + ((count % Runtime::Sound::LOG_LENGTH) * 2)))
            end
          end

          def next_screen_frame = screen_on? ? super : 1

          # A page of the screen in video RAM: its left column, its top line, and its pixels as they
          # were read.
          PageRead = Data.define(:left_column, :top_line, :colors)

          # The picture a pass drew is read as the game waits at its end, from the page it drew into
          # (Runtime::Paint::PASS_PAGE_Y). The graphics chip draws into video RAM the moment it is told
          # to, and on a screen of one page that is the page shown: by the time the reader finds the pass
          # on the screen, the game has gone on into the next pass and drawn some of it there.
          #
          # A screen shown from pages of its own (Runtime::Paint::PAGE_X) is the exception: the
          # pass's page is the copy the chip makes as it ends, which may still be being drawn as the
          # game is found waiting, and is whole before it is shown (Runtime::Paint's rt_paint_flip).
          # Nothing draws on it until the pass after next, the next pass's copy going into the other
          # page shown, so it is read once it is shown (#picture_of_pass). A camera's copy
          # (Runtime::Paint#emit_camera) and one in blocks (Runtime::PaintedBlocks) are such pages
          # too.
          def read_picture_drawn
            column = drawn_page_column
            top = read32(runtime_place(Runtime::Paint::PASS_PAGE_Y))
            PageRead.new(left_column: column, top_line: top, colors: column.zero? ? read_page_colors(column, top) : nil)
          end

          # Where the camera was as the game waited, which the pass's picture was copied from.
          def read_camera
            return [0, 0] unless @places.runtime.key?(Runtime::Paint::CAMERA_X)

            [word(runtime_place(Runtime::Paint::CAMERA_X)), word(runtime_place(Runtime::Paint::CAMERA_Y))]
          end

          # ...AND it counts only if it is the page shown. As the pass went on the screen the runtime kept
          # which page the chip was showing (Runtime::Paint::PASS_SHOWN_PAGE_Y); that has to be the page the
          # pass drew. And what the runtime keeps of the page it last told the chip to show
          # (Runtime::Paint::SHOWN_PAGE_Y) has to be what the chip's display start holds now, so a command the
          # chip never took is seen too. The page shown is read at the pass's moment and not now, since the
          # next pass may already have changed it, as a screen becoming tear-free does. Where either does not
          # hold — a tear-free screen whose pages did not trade places — the picture is the one the chip
          # showed or shows, which the interpreter never drew.
          def picture_of_pass(camera, drawn)
            state = @core.gpu_state
            told = read32(runtime_place(Runtime::Paint::SHOWN_PAGE_Y))
            return picture_now(camera) unless state.fetch(:display_x) == told_page_column && state.fetch(:display_y) == told

            column = passed_page_column
            top = read32(runtime_place(Runtime::Paint::PASS_SHOWN_PAGE_Y))
            colors = (drawn.colors if column == drawn.left_column && top == drawn.top_line) || read_page_colors(column, top)
            picture_of_colors(colors, camera)
          end

          # The sprites the pass placed, as the runtime keeps them (Runtime::Tiles::DRAWN): none on a painted
          # screen, which has no sprites of its own.
          def read_sprites = @places.drawn_sprite_rows(@drawn_sprites) { |address| read32(address) }

          # A pool's list read back where its layout placed its slots (Lowering#place_pools), any other
          # list a slot after another.
          def slot_place_of(name, width) = @places.slot_places.fetch(name) { super }

          # The moment of +frame+ — a pass's number, or :end for the moment the run ended on. +sounds+ is how
          # many entries the sound log held as the game was found waiting (#read_sounds). A pass's sounds
          # are counted as its wait ends, where the program keeps the count (Runtime::Sound::LOGGED_BY_PASS),
          # as the music of the frame boundary will be played there. The moment the run ended on has no
          # boundary after it: what the program logged past the last pass's count as it kept the
          # sound going through the pass it stops in is left out (UnendedPassSounds).
          def record_moment(frame, variables, lists, picture, sounds)
            read_setting_up
            sounds = read_end_of_timer_run if frame == :end && waited_on_timer?(frame)
            @vars = variables
            @lists = lists
            @screen = picture
            @sounds = sounds_at_moment(frame, sounds)
            read_sound_entries(@sounds) if sound?
            @sounds = read_queued_own_sounds if frame == :end && !@halted && sound?
            @music_playing = song_kept_on_timer(frame) if waited_on_timer?(frame)
            @sounding = recordings_at(frame)
            if playing_recordings? # read while the console is still there, for #sound_drops and #sound_owners
              @drops = [read32(runtime_place(Runtime::Recordings::DROPS)), read32(runtime_place(Runtime::Recordings::DROPS_MUSIC))]
              @held_at_end = recordings_at(:end) if frame == :end
            end
            @moments << Moment.new(frame: frame, variables: variables, picture: picture_check_of(picture.shown),
                                   sounds: @sounds, sprites: @sprites, collections: game_state.except(:vars),
                                   sounding: HeadlessRun.sounding_voices(self))
            @on_vblank&.call(frame) unless frame == :end
          end

          # The game's own sounds asked for in the last pass, added to the log as read, giving how
          # many it then holds. The program logs each where the pass's end is served, which a run
          # held at its last pass never reaches, while the interpreter logs each as it is asked for.
          # A game on a driver's timer has none to add (#queued_requests).
          def read_queued_own_sounds
            queued = queued_own_sounds
            return @sounds if queued.empty? # entries read past @sounds are kept, as a timer's wakes are

            # On a driver's timer the unended pass's wakes are in the log past the moment's count,
            # and the interpreter logs the pass's own sounds after them. The log itself is what the
            # program logged, which the wakes are checked against, so they are kept beside it.
            if waited_on_timer?(:end)
              @unended_own_sounds = queued
              @sounds
            else
              @logged_entries = @logged_entries.take(@sounds) + queued
              @logged_entries.size
            end
          end

          # The game's own sounds of the pass a run on a driver's timer stops in, past its log.
          def unended_own_sounds = @unended_own_sounds || []

          # The log entries of the game's own sounds that wait in the queue for their pass's end. A
          # driver's timer keeps its requests longer, and those without a moment yet are past the
          # ones it has published (Runtime::DriverTimer, rt_timer_publish).
          def queued_own_sounds
            clock = Runtime::SoundClock
            own = @places.code["rt_own_sound"] or return []

            timer = @places.runtime.key?(Runtime::DriverTimer::ON)
            first = timer ? read32(runtime_place(Runtime::DriverTimer::PUBLISHED)) : 0
            size = timer ? Runtime::DriverTimer::REQUEST_BYTES : clock::REQUEST_BYTES
            queue = runtime_place(clock::QUEUE)
            (first...read32(runtime_place(clock::QUEUED))).filter_map do |number|
              place = queue + (number * size)
              next unless read32(place) == own

              @places.sound_entries.fetch(half(@places.code.fetch("own_sounds") + read32(place + 4)))
            end
          end

          # The end of a run on a driver's timer, read at one moment: the game held at the end of
          # the pass the interpreter stops in, with that pass's wakes played. The log and the chip
          # are read again, since wakes have come since the game was found waiting, and the
          # recordings are read as they stand. Keeps how many blanks that pass took, by the
          # console's own count (Runtime::Frame::FRAMES since FRAMES_MARK), so the interpreter can
          # be played on to the same moment, and the count itself, which a checked run holds to
          # the blank interrupts the emulator saw. Gives how many entries the log holds, having
          # read them all.
          #
          # What a test reads (#audio) still ends where the interpreter's run does.
          def read_end_of_timer_run
            frame = Runtime::Frame
            @blanks_counted = read32(runtime_place(frame::FRAMES))
            @stopped_pass_frames = @blanks_counted - read32(runtime_place(frame::FRAMES_MARK))
            read_sounds
          end

          # How many entries the sound log holds at the moment of +frame+, where it held +sounds+
          # as it was read. A sound driver's timer wakes the program while the game waits, so a
          # run that ends with the game waiting ends at the last pass's count: the interpreter
          # has not played the wakes after that pass's blank.
          def sounds_at_moment(frame, sounds)
            return sounds unless sound?
            return logged_by_pass(frame) unless frame == :end
            return logged_by_pass(passes - 1) if waited_on_timer?(frame)
            return sounds if @halted || !sounds_counted?(passes - 1)

            # With no timer, what is past the last pass's count is what the blanks' wakes logged
            # and what the game's own code did, which the interpreter has too.
            sounds - drop_entries_of_unended_pass(wake_entry_numbers(logged_by_pass(passes - 1), sounds), passes - 1)
          end

          # The same of the pass the game halted in, on a driver's timer or not: what a wake logged
          # in it, since the last pass's count. How many there were.
          def drop_entries_of_halting_pass(sounds)
            return 0 unless sound? && sounds_counted?(passes)

            drop_entries_of_unended_pass(wake_entry_numbers(logged_by_pass(passes), sounds), passes)
          end

          # Leaves the entries numbered +indices+, made in the pass after the +passes_compared+ a
          # check compares, out of the log, and keeps how the program moved its sound on in that
          # pass (UnendedPassSounds#unended_pass). A step is a wake of the driver's timer in a game
          # on one, where a blank's wake only moves the recordings and fades, and a blank's wake
          # otherwise.
          def drop_entries_of_unended_pass(indices, passes_compared)
            clock = @sound_clock || @frame_clock or return drop_unheard_entries(indices)

            on_timer = @places.runtime.key?(Runtime::DriverTimer::ON)
            drop_unended_pass_entries(indices, clock.arrivals, passes_compared, kept_at: on_timer ? :pass_logged : :wait_over,
                                                                                begins: [on_timer ? :wake : :blank_wake],
                                                                                ends: [on_timer ? :wake_returns : :blank_wake_returns],
                                                                                blank: :blank_irq, unheld_calls: on_timer ? :none : :after_step)
          end

          # The entries from +from+ up to +to+ that a wake logged, a blank's or the timer's
          # (SoundClock).
          def wake_entry_numbers(from, to)
            clock = @sound_clock || @frame_clock or return []
            made = entry_numbers_made_between(clock.arrivals, begins: %i[blank_wake wake], ends: %i[blank_wake_returns wake_returns])
            made.select { |number| number >= from && number < to }
          end

          def waited_on_timer?(frame)
            !@halted && (frame != :end || passes > 1) && @places.runtime.key?(Runtime::DriverTimer::ON)
          end

          # The song the player was on as +frame+'s pass had its end served, by its name. Wakes come
          # on after that, before the game is read, so the player's own field is ahead of it.
          def song_kept_on_timer(frame)
            pass = frame == :end ? passes - 1 : frame
            place = runtime_place(Runtime::DriverTimer::SONG_BY_PASS) + ((pass % Runtime::Frame::STEPS_KEPT) * 2)
            number = half(place)
            IR::Tunes.song_numbered(@built_for, number) unless number.zero?
          end

          # The game halted: its last picture is shown by the blank that marks it, and the moment is the end
          # of the run.
          #
          # A game whose songs play on once it is over (IR::Tunes.plays_past_end?) goes on logging
          # sound, and the interpreter's run is over where the game is. So the state as it is found
          # halted is the end of the run (#read_at_halt), and its sounds are counted once the end is
          # shown, from what the program logged (#sounds_of_playing_on).
          def finish_after_halt
            plays_on = Lowering::Sound.plays_past_end?(@rom.built.source_program)
            read_at_halt if plays_on
            (1..passes).last(Runtime::Frame::STEPS_KEPT).each { |pass| note_frames_took(pass) unless @frames_took.key?(pass) }
            frames = 0
            until shown_pass == Runtime::Frame::END_SHOWN || frames > LONGEST_PASS_FRAMES
              play_frame
              frames += 1
            end
            # A game that halts shows the page it showed, not the page it was drawing into; and the sprites
            # its halting pass placed (Reference#place_pass_end_before_halt).
            @sprites = read_sprites
            @halted = true
            sounds = plays_on ? sounds_of_playing_on : sounds_of_halting_pass
            record_moment(:end, read_variables, read_lists, picture_now(nil), sounds)
          end

          # What is read as a game that plays on is found halted, before it goes on: its
          # recordings, and how many entries its sound log holds.
          def read_at_halt
            @places_at_halt = places_now if playing_recordings?
            read_sounds
          end

          # How many entries the sound log held as the game halted.
          def sounds_of_halting_pass
            sounds = read_sounds
            sounds - drop_entries_of_halting_pass(sounds)
          end

          # How many entries the log held as the game reached its halt, for a run with no clock.
          def logged_at_halt = read32(runtime_place(Runtime::Sound::LOGGED_AT_HALT))

          # How many entries of the log belong to the run of a game that plays on, once its end is
          # shown: those made before it reached its halt (the clock's record, or the count the
          # program kept there), and the game's own sounds of its last pass, which are queued
          # then and made as the program goes on. An entry is the program's own where it was made
          # outside every wake of the sound, so a queued sound the program never made is missing
          # from the count, and the interpreter has it. What the chip holds of those is kept too,
          # for a checked run to hold to the log (#end_chip_read).
          def sounds_of_playing_on
            return 0 unless sound?

            total = read32(runtime_place(Runtime::Sound::LOGGED))
            read_sound_entries(total)
            clock = @sound_clock || @frame_clock
            halted = clock ? clock.arrivals.take_while { |arrival| arrival.kind != :halt }.count { |arrival| arrival.kind == :entry } : logged_at_halt
            own = (halted...total).to_a - wake_entry_numbers(halted, total)
            @end_chip_read = EndChipRead.new(own: own.map { |number| @logged_entries[number] }, registers: @core.spu_registers) unless own.empty?
            drop_unheard_entries((halted...total).to_a - own)
            drop_entries_of_halting_pass(halted)
            @logged_entries.size
          end

          def play_frame
            @frames_played += 1
            unless @frames_played == 1
              hand_over_frame_one
              decide_buttons
            end
            @core.run_frame
            read_clocks
            sound = @core.take_audio
            @loudest_each_frame << (sound.map(&:abs).max || 0)
            @sound_made.concat(sound) if @keep_sound
          end

          # What the emulator noted of the program's sound in the frame just played.
          def read_clocks
            (@sound_clock || @frame_clock)&.read(*@core.take_arrivals)
            @sound_clock&.read_raises(*@core.take_raises)
            @sound_clock&.read_spu_writes(*@core.take_spu_writes(timed: true))
          end

          def screen_on? = read32(runtime_place(Runtime::Frame::DISPLAY_ON)) == 1

          # The picture the chip shows now, taken with the camera at +camera+, or where it is now
          # for nil.
          def picture_now(camera) = picture_of_colors(@core.colors, camera)

          # +colors+ as a Picture: each pixel the 15-bit colour video RAM holds, which is the library's own
          # layout (red in the low five bits).
          def picture_of_colors(colors, camera)
            x, y = camera || read_camera
            Picture.new(shown: colors, width: @core.width, height: @core.height, camera_x: x, camera_y: y)
          end

          # The screen's page whose left column is +column+ and top line +top+, read from video RAM:
          # the picture's size from the chip's display mode, the top bit of each pixel dropped as
          # the chip shows it.
          def read_page_colors(column, top) = @core.colors_at(column, top, @core.width, @core.height)

          # The column of the page the pass's picture is on (#read_picture_drawn), of the page the
          # chip was last told to show, and of the one it showed as the last pass went on the
          # screen. They are the left edge, or for a screen shown from pages of its own the column
          # those start at (Runtime::Paint::PAGE_X). A screen with a camera or blocks alone shows
          # either, and keeps each column.
          def drawn_page_column = either_pages? ? read32(runtime_place(Runtime::Paint::PASS_PAGE_X)) : own_pages_column

          def told_page_column = either_pages? ? read32(runtime_place(Runtime::Paint::SHOWN_PAGE_X)) : own_pages_column

          def passed_page_column = either_pages? ? read32(runtime_place(Runtime::Paint::PASS_SHOWN_PAGE_X)) : own_pages_column

          def own_pages_column
            @places.runtime.key?(Runtime::Paint::PAGE_X) ? read32(runtime_place(Runtime::Paint::PAGE_X)) : 0
          end

          def either_pages? = @places.runtime.key?(Runtime::Paint::SHOWN_PAGE_X)

          # The picture's check, worked out once for a picture shown frame after frame.
          def picture_check_of(shown)
            return @check_of_shown if shown == @shown_checked

            @shown_checked = shown
            @check_of_shown = RunComparison.picture_check(shown)
          end

          # The PlayStation's RAM and scratchpad, read and written by address.
          def byte(address) = Diagnostics::PS1Memory.read8(@core, address)
          def half(address) = Diagnostics::PS1Memory.read16(@core, address)
          def read32(address) = Diagnostics::PS1Memory.read32(@core, address)
          def write32(address, value) = Diagnostics::PS1Memory.write32(@core, address, value)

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
