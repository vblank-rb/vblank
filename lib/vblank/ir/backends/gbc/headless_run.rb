# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class GBC
        # A Game Boy Color cartridge played in the emulator with nobody watching, driven and read back
        # through the calls a test makes on Backends::Reference (CartridgeHeadlessRun says how a pass
        # is read). What is the Color's own: its memory read over the bus, the sound log read off
        # the processor as it plays (GBC::SoundLog), the clock chip, the rumble motor, the frames
        # its screen was off for before the first, and the faults of picture groups not up.
        class HeadlessRun < CartridgeHeadlessRun
          # Give the cartridge's clock chip, which counts days and keeps no date, the time of day
          # +time+ gives and a count of nought days when the game first reads it, moved on a frame of
          # the console's each frame, as the interpreter's #clock_at does on a console whose chip is
          # of that kind; +set: false+ is a chip that stopped when its battery ran out. +days+ is a
          # chip that has counted that many already, and +counters+ one whose five registers hold
          # those bytes — what a real chip can hold once its battery has run out — neither of which
          # the interpreter has a word for. A run never told plays a cartridge with no chip at all.
          # Gives back self.
          def clock_at(time, set: true, days: 0, counters: nil)
            @clock_started = time
            @clock_set = set
            @clock_days = days
            @clock_counters = counters
            self
          end

          # How many frames the screen was off for before the first, as the runtime counted them
          # (Runtime::Frame::DARK_FRAMES), as the interpreter is told it (Reference#frames_setting_up):
          # none, for a game that does not count them.
          def dark_frames_counted = @dark_frames || 0

          # Whether the cartridge's motor runs on the frame the run's picture is (Reference#motor_on?).
          def motor_on? = @motor

          # The sound log up to the moment the run ended, or the one at the frame boundary an input
          # script or a watching block is asked at, in the interpreter's words (GBC::SoundLog). It is
          # the test's to clear as it watches, as the interpreter's is: what comes after is added to
          # what the test left. The run is compared by every entry whatever the test did to it.
          def audio
            @audio.concat(@sound_log.entries[@audio_handed...@sounds]) if @sounds > @audio_handed
            @audio_handed = [@audio_handed, @sounds].max
            @audio
          end

          # The sound log up to the moment the run ended, every entry, whatever a test did to #audio.
          def audio_played
            past = @own_sounds_past_log || []
            @sound_log.entries.take(@sounds - past.size) + past
          end

          # Every entry the cartridge played, past where the run ended too: the frames it is played
          # on after the last pass compared play the music on.
          def whole_audio = @sound_log.entries.dup

          # The recordings sounding at the moment the run is read, as the interpreter gives them
          # (Reference#active_samples): the one the cartridge plays, a Color playing one at a time,
          # by its count of frames (Runtime::Clips::SOUNDING).
          def active_samples = @active_samples || []

          # Every entry the cartridge made, each with the console's clock, in the processor's cycles
          # since power-on, as it made it (GBC::SoundLog#entry_cycles).
          def sound_entries_made = @sound_log.entries.zip(@sound_log.entry_cycles)

          # The console's clock as the cartridge took each vertical blank's interrupt
          # (GBC::SoundLog#blank_cycles).
          def blank_cycles = @sound_log.blank_cycles

          # Each [clock, on] of the display turned on or off (GBC::SoundLog#display_switches).
          def display_switches = @sound_log.display_switches

          # The console's clock as the game made each `now: true` call, in the order made
          # (GBC::SoundLog#call_cycles).
          def sound_calls_made = @sound_log.call_cycles

          # Each call a game on a driver's timer stamped (GBC::SoundLog#call_stamps).
          def sound_calls_stamped = @sound_log.call_stamps

          # The console's clock as the game played or stopped a recording, in the order made
          # (GBC::SoundLog#recording_cycles).
          def recordings_called = @sound_log.recording_cycles

          # Every place the cartridge's processor reached that the sound log reads, in order, for
          # the order a blank clock's wakes are held to (GBC::SoundLog#arrivals).
          def sound_arrivals = @sound_log.arrivals

          # Whether the timer is the samples' of a recording and not the sound program's wakes'
          # (GBC::SoundLog#timer_has_recording?).
          def sound_timer_has_recording? = @sound_log.timer_has_recording?

          # The console's clock as the timer raised each interrupt (GBC::SoundLog#raises).
          def sound_raises = @sound_log.raises

          # How many arrivals and raises the emulator had no room to keep,
          # which leaves the log short.
          def sound_records_missed = @sound_log.records_missed

          # The rest of what the interpreter answers, each refused by name.
          refuses :mixed_sound

          private

          def kit = Console.for(:gbc)

          # The song the color's player takes up at its next step (CartridgeHeadlessRun#next_song_number),
          # from its byte fields: a song the game named is taken up when START is set, and a stop
          # quiets the music where the game asks, so PLAYING already says it. A tune that played once
          # and has ended (Runtime::Music::ENDED) is none while it is the one the game names.
          def next_song_number
            playing = music_field(Runtime::Music::PLAYING, 1) or return nil
            taken_up = music_field(Runtime::Music::START, 1).zero? ? playing : music_field(Runtime::Music::NAMED, 1)
            ended = music_field(Runtime::Music::ENDED, 1)
            requests_on_list.each do |kind, named|
              case kind
              when Runtime::DriverTimer::SONG then taken_up = named
              when Runtime::DriverTimer::STOP then taken_up = ended = 0
              end
            end
            return 0 if ended&.nonzero? && taken_up == ended

            taken_up
          end

          # The song and stop requests the game has sent that no wake has taken up yet, oldest
          # first, each as its kind and what it names (Runtime::DriverTimer::LIST): a game whose
          # music plays from the request list has named its song there, where the player takes it up
          # at the next wake.
          def requests_on_list
            asked = music_field(Runtime::DriverTimer::ASKED, 1) or return []
            list = @places.runtime[Runtime::DriverTimer::LIST]
            Array.new(asked) do |n|
              @core.work_bank_bytes(Memory::SOUND_BANK, list + (n * Runtime::DriverTimer::REQUEST_BYTES), 2).bytes
            end
          end

          def start_run(program)
            @sound_log = SoundLog.new(@places, blank_of_wake: blank_of_wake(program))
            @sounds = 0
            @audio = []
            @audio_handed = 0
            @dark_frames = nil
            @motor = false
          end

          # For a game on its sound driver's timer, the number of the blank each wake is due exactly
          # on, or nil, by the wake's number (SoundLog#initialize). nil for any other game.
          def blank_of_wake(program)
            timeline = IR::SoundTimeline.of(program)
            return unless timeline.timer?

            lambda do |number|
              blank = Rational(timeline.timer_wake(number), timeline.blank(1))
              blank.to_i if blank.denominator == 1
            end
          end

          # A run of no frames ends as the first pass does, before anything is shown.
          def ends_before_first_picture?(frames) = frames.zero?

          # Only such a run asks when the screen came on (#screen_forced_off?).
          def play(frames)
            @watch_screen_switch = ends_before_first_picture?(frames)
            @screen_switched_on_at = nil
            super
          end

          # Whether the console shows its blank screen now. The display controller is off (its top
          # bit clear), or this is the first frame since it was switched on: the console keeps the
          # screen blank through that frame, whatever is drawn (Pan Docs, "LCD control"). The
          # emulator draws it, so its picture is not asked. A game's screen comes on in the first
          # wait (Runtime::Frame), so this is what a run of no frames ends on.
          def screen_forced_off?
            return true unless lcd_on?(byte(Console::GBCHardware::LCDC))

            !@screen_switched_on_at.nil? && @core.global_time - @screen_switched_on_at < first_screen_cycles
          end

          def lcd_on?(control) = control.anybits?(Console::GBCHardware::LCDC_ON)

          # How long after the screen is switched on its first frame can still be on it: a frame and
          # a half. The first frame's blank starts less than one frame after the switch, and the
          # next one's almost two after. A cycle is the processor's, two to a dot of the screen as
          # the cartridge runs it (Runtime::Boot).
          def first_screen_cycles = 2 * Console.described(:gbc).cycles_a_frame * 3 / 2

          # When the screen last came on, from the writes to the LCD control register in +changes+.
          def note_screen_switches(changes)
            changes.each do |write|
              next unless write[:address] == Console::GBCHardware::LCDC
              next if lcd_on?(write[:was]) || !lcd_on?(write[:now])

              @screen_switched_on_at = write[:cycle]
            end
          end

          def power_on
            start_clock if @rom.clock?
            set_buttons(@held)
            @core.record_arrivals(@sound_log.addresses) if @sound_log.any?
            @core.watch(Console::GBCHardware::LCDC, true) if @sound_log.any? || @watch_screen_switch
            @core.watch_raises if @sound_log.timer?
          end

          def set_buttons(buttons) = @core.set_keys(IR::Buttons.mask(buttons))

          def held_words = [byte(runtime_place(Runtime::Frame::HELD))]

          # The emulator gives every cartridge whose header declares it has a clock chip one that reads
          # the computer's clock, so a run never told a time has the chip taken away, and one told
          # has its chip's counters set: the seconds, minutes and hours +time+ gives, its days, and
          # the halt bit for a chip that stopped (Lowering::Clock). The moment is the date and the
          # hour the Time holds, as the interpreter takes it.
          def start_clock
            return @core.remove_clock unless @clock_started

            h = Console::GBCHardware
            said = IR::Clock.moved_on(@clock_started, 0)
            high = (@clock_days >> 8) & h::CLOCK_DAY_NINTH_BIT
            counters = @clock_counters ||
                       [said.sec, said.min, said.hour, @clock_days & 0xFF, @clock_set ? high : high | h::CLOCK_HALT]
            @core.use_counting_clock((said.to_r * 1000).to_i, counters.pack("C*"), !@clock_counters.nil?)
          end

          # Once the first pass has ended. The frames the screen was off for are read here, and again
          # as the first pass's moment is (#record_moment): the count goes on until the screen comes
          # on, after the first frame's copy, and a frame can end while that copy runs, the pass
          # already waiting.
          def first_pass_ended
            read_dark_frames
            hold_back_cells_shown_now
          end

          def read_dark_frames
            dark = @places.runtime[Runtime::Frame::DARK_FRAMES]
            @dark_frames = dark ? half(dark) : 0
          end

          # A pass's picture is read from the frame drawn after it, while the next pass runs, and the
          # interpreter's picture of a pass holds nothing of the pass after. A cell shown on the
          # frame being drawn would be seen a pass early, on whichever rows the display had not
          # reached, so here such a cell shows with the rest of its pass.
          def hold_back_cells_shown_now
            place = @places.runtime[Runtime::Picture::CELL_SHOWN_NOW]
            write32(place, Runtime::Picture::CELLS_SHOWN_WITH_THE_PASS) if place
          end

          # The recording sounding by the frames the last frame boundary left it (Runtime::Clips
          # SOUNDING), by its name, or none: read once the pass's picture shows, after that boundary
          # and before the next.
          def read_sounding
            sounding = @places.runtime[Runtime::Clips::SOUNDING]
            return [] unless sounding && half(sounding).positive?

            [@places.recordings.fetch(byte(@places.runtime.fetch(Runtime::Clips::SOUNDING_AS)))]
          end

          # How many entries the sound log held as the game was found waiting.
          def read_sounds = @sound_log.entries.size

          # The moment of +frame+ — a pass's number, or :end for the moment the run ended on, which
          # is no frame boundary and so is not shown to a block watching each one. A pass's sounds
          # are the log's entries as far as the frame boundary after it (#sounds_after_pass); the end
          # of the run has no boundary after it, so its moment counts the log as the game was found
          # waiting.
          def record_moment(frame, variables, lists, picture, sounds)
            read_dark_frames if frame == 1 # shown, so the count is done (Runtime::Frame)
            sounds = frame == :end ? sounds_at_end(sounds) : sounds_after_pass(frame)
            @vars = variables
            @lists = lists
            @screen = picture
            @sounds = sounds
            @motor = @core.motor_on? # as the frame the picture is was shown
            @active_samples = read_sounding
            @moments << Moment.new(frame: frame, variables: variables, picture: RunComparison.picture_check(picture.shown),
                                   sounds: sounds, sprites: @sprites, collections: game_state.except(:vars),
                                   sounding: @active_samples, motor: @motor)
            @on_vblank&.call(frame) unless frame == :end
          end

          # The game halted: its picture copied to the console once more, then shown; the moment is
          # the end of the run.
          def finish_after_halt
            sounds = @sound_log.entries.size
            # No pass comes after the last wait to read its frames at: read them here.
            (1..passes).last(Runtime::Frame::STEPS_KEPT).each { |pass| note_frames_took(pass) unless @frames_took.key?(pass) }
            frames = 0
            until shown_pass == Runtime::Frame::END_SHOWN || frames > 3
              play_frame
              frames += 1
            end
            play_frame
            @sprites = read_sprites
            record_moment(:end, read_variables, read_lists, picture_now(nil), sounds)
          end

          # How many sounds the moment the run is read at holds, where the log held +found+ entries
          # as the game was found waiting: those, and the game's own sounds of the pass the run
          # stops in (GBC::SoundLog#own_sounds_past).
          def sounds_at_end(found)
            @own_sounds_past_log = @sound_log.any? ? @sound_log.own_sounds_past(found, passes) : []
            found + @own_sounds_past_log.size
          end

          # The game's own sounds of the pass the run stops in (#sounds_at_end).
          def unended_own_sounds = @own_sounds_past_log || []

          # How many entries of the sound log are pass +pass+'s, the frame boundary after it included
          # (GBC::SoundLog).
          def sounds_after_pass(pass) = @sound_log.any? ? @sound_log.size_after_pass(pass) : 0

          # A pass's moment waits for its sounds to be counted, but for the moment the run ends on.
          # The first pass's picture can be shown before then: the screen comes on showing it, and
          # its first blank comes while the processor sleeps in the wait (Runtime::Frame).
          def moment_ready?(pass, frames) = pass > frames || !@sound_log.any? || @sound_log.counted?(pass)

          # One frame of the emulator, with its buttons decided, and what the cartridge played in it
          # into the sound log.
          def play_frame
            decide_buttons
            @core.run_frame
            changes = @core.take_changes if @sound_log.any? || @watch_screen_switch
            note_screen_switches(changes) if @watch_screen_switch
            return unless @sound_log.any?

            @sound_log.read(@core.take_arrivals)
            @sound_log.read_display_writes(changes)
            @sound_log.read_raises(@core.take_raises) if @sound_log.timer?
            @sound_log.count_missed(@core.arrivals_missed + @core.changes_missed + (@sound_log.timer? ? @core.raises_missed : 0))
          end

          # The emulator's picture, each pixel turned back into the 15-bit colour the console holds.
          # The view over a painted picture is read as the picture is, from the scroll the pass
          # shown asked for.
          def picture_now(_camera)
            width = @core.width
            height = @core.height
            shown = shown_colors(width, height)
            camera_x, camera_y = view_over_painting
            Picture.new(shown: shown, width: width, height: height, camera_x: camera_x, camera_y: camera_y)
          end

          # The emulator's picture as a list of 15-bit colours. The emulator writes it into one String this run
          # keeps (the one before it in another), and a picture of the same bytes as the last is the same
          # list again, so a screen that does not change makes nothing new. The list is never changed.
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

          # Where the view sits over a painted picture: the scroll the game last asked for
          # (Runtime::Picture::SCROLL), each a byte read as a whole number from -128, or nought on a
          # screen drawn from tiles.
          def view_over_painting
            return [0, 0] unless byte(runtime_place(Runtime::Paint::SCREEN_KIND)) == Runtime::Paint::PAINTED

            at = runtime_place(Runtime::Picture::SCROLL)
            [0, 1].map do |i|
              value = byte(at + i)
              value >= 0x80 ? value - 0x100 : value
            end
          end

          # The sprites the game placed in its last pass, back to front (GBC::Places#drawn_sprite_rows).
          def read_sprites = @places.drawn_sprite_rows(@drawn_sprites) { |address| work_byte(address) }

          # A byte of work memory at +address+: one in the switchable half is bank 1's, whichever
          # bank the console has in view.
          def work_byte(address)
            return @core.bus_read8(address) if address < Memory::HIGH_START

            @core.work_bank_bytes(1, address, 1).getbyte(0)
          end

          # A pool's list read back where its layout placed its slots (Lowering#place_pools), any other
          # list a slot after another.
          def slot_place_of(name, width) = @places.slot_places.fetch(name) { super }

          def unsigned_list?(name) = @places.unsigned_lists.include?(name)

          # The Color's memory, read and written over its bus.
          def byte(address) = @core.bus_read8(address)

          # Every variable as the interpreter holds it: one kept narrow (Lowering::KeptVariables) has
          # only its own bytes read, and is sign-extended as the game reads it.
          def read_variables
            @places.variables.to_h do |name, address|
              bytes = @places.variable_bytes(name)
              [name, bytes < 4 ? kept_number(address, bytes) : word(address)]
            end
          end

          def kept_number(address, bytes)
            number = (0...bytes).sum { |i| byte(address + i) << (8 * i) }
            number >= 1 << ((bytes * 8) - 1) ? number - (1 << (bytes * 8)) : number
          end
          def read32(address) = @core.bus_read32(address)
          def write32(address, value) = @core.bus_write32(address, value)

          def state = byte(runtime_place(Runtime::Frame::STATE))
          def waiting? = byte(runtime_place(Runtime::Frame::WAITING)) == 1

          # Fault: what went wrong (a byte), the list's place (two bytes), and two numbers that show
          # how (four bytes each).
          def read_fault
            at = runtime_place(Runtime::Frame::FAULT)
            [byte(at), half(at + 1), word(at + 3), word(at + 7)]
          end

          def console_fault_message(code, first, second)
            case code
            when CartridgeFaults::PICTURE_NOT_UP then picture_not_up_message(@places.picture_checks.fetch(first), second)
            when CartridgeFaults::GROUPS_NOT_TOGETHER then groups_not_together_message(@places.together_checks.fetch(first))
            when CartridgeFaults::TILE_LOADS_FULL then Faults.too_many_sprite_tile_loads(Nodes::LoadSpriteTiles::MOST_IN_A_PASS)
            else super
            end
          end

          # Reference#picture_not_up_message, from what the check that stopped the game asked, the
          # pose the sprite showed, and the numbers the game put in the set's slots as it stopped.
          def picture_not_up_message(check, pose)
            Faults.picture_not_up(sprite: check.sprite, picture: check.poses.fetch(pose), groups: check.groups,
                                  holding: check.holdings.fetch(pose), up: groups_said_up(check))
          end

          # Reference#groups_not_together_message, from the set the check asked of and the numbers
          # the game put in its slots as it stopped.
          def groups_not_together_message(check) = Faults.groups_not_together(groups: check.groups, up: groups_said_up(check))

          # Reference#up_numbers: the groups the game set as up in a set's slots, in slot order,
          # each once, and only the numbers that name a group.
          def groups_said_up(check)
            check.said_at.map { |at| word(at) }.select { |number| check.group_numbers.include?(number) }.uniq
          end
        end
      end
    end
  end
end
