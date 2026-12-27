# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class GBA
        # An Advance cartridge played in the emulator with nobody watching, driven and read back
        # through the calls a test makes on Backends::Reference (CartridgeHeadlessRun says how a
        # pass is read).
        #
        # ### The cartridge a player gets
        #
        # Nothing is added to the cartridge to say how it runs. The build notes where the game waits
        # for the screen at the end of a pass, where it wakes, and the loop a halted game stays in
        # (Emit#note_pass_wait), and the emulator says when the processor reaches the first two. A
        # pass has ended when the game reaches a wait it has not woken from, and the numbers in its
        # memory are then the pass's. The frames a pass took are the ones the cartridge counted
        # from one wake to the next.
        #
        # ### What the Advance does its own way
        #
        # The screen's interrupt counts each frame as it comes, in the middle of a long pass too,
        # where the interpreter counts them as the pass ends. So the count of frames is read as it
        # stood when the game last woke.
        #
        # A held button is read from the pad as the game asks, not once for the pass.
        #
        # A pass's picture is read as the pass ends, or once its page is shown
        # (#read_picture_drawn). The sprites are in that picture; which sprite is which is not read.
        #
        # ### What is not read yet
        #
        # The sound, and the list of sprites drawn. A question about them is refused by name, and a
        # checked run compares neither.
        class HeadlessRun < CartridgeHeadlessRun
          # What builds the cartridge played: the one a player gets, made by the lowering +backend+.
          PlayedBuild = Data.define(:backend) do
            def build(program, title:) = VBlank::Cartridge::AdvanceBuild.cartridge_for(program, title: title, backend: backend)
          end

          TIMER_KINDS = %i[timer_start timer_stop timer_ticks on_timer].freeze

          # The console's display mode with one page the game paints straight into, and the first of
          # the modes that keep two pages.
          PAINTED_MODE = 3
          FIRST_PAGED_MODE = 4

          # The control words of the four channels that copy memory without the processor.
          COPIER_CONTROLS = [Console::Hardware::REG_DMA0CNT, Console::Hardware::REG_DMA1CNT,
                             Console::Hardware::REG_DMA2CNT, Console::Hardware::REG_DMA3CNT].freeze

          # What the interpreter answers that this run does not read yet.
          refuses :sprites, :sprites_by_depth, :audio, :audio_played, :whole_audio, :active_samples,
                  :music_playing, :mixed_sound, :motor_on?, :clock_at

          # The picture of the last pass read for the test. Asked while a run goes on with none read
          # yet, the emulator's own.
          def screen = @screen || (@core && picture_now(nil))

          private

          def kit = Console.for(:gba)

          # The Advance is the interpreter's own run of the suite, so no skip names it.
          def refuse_unanswered!(name)
            refuse_question!("the #{kit.title} lowering cannot answer `#{name}` yet, which this test asks the " \
                             "interpreter.")
          end

          def cartridge_builder = PlayedBuild.new(backend: new_backend)

          # The lowering the cartridge played is made with.
          def new_backend = GBA.new

          def runtime = GBA::Runtime

          def start_run(program)
            refuse_clock!(program)
            refuse_timers!(program)
            refuse_shared_wait_addresses!
            @frame = 0
            @waits_begun = 0
            @waits_woken = 0
            @first_wait_frame = nil
            @count_at_wake = {}
            @halted = false
            @save_at_last_pass = nil
            @screen = nil
            @compared_names = IR::Reach.variables(program) | [IR::Frames::COUNT, IR::Frames::SEEN, IR::Frames::STEP]
          end

          def refuse_clock!(program)
            return if program.walk.none? { |node| %i[clock set_clock].include?(node.kind) }

            refuse_question!("an Advance cartridge's clock reads the computer's own, so a game that uses it " \
                             "cannot be checked")
          end

          # A timer is the console's own counter of the processor's time, and starts as the
          # cartridge sets up, where the interpreter's starts with the first frame.
          def refuse_timers!(program)
            return if program.walk.none? { |node| TIMER_KINDS.include?(node.kind) }

            refuse_question!("an Advance cartridge's timer counts the processor's own time, so a game that " \
                             "uses one cannot be checked")
          end

          def refuse_shared_wait_addresses!
            return unless @places.pass_waits.scene_set

            refuse_question!("this game waits for the screen in a routine that shares its place in the quick " \
                             "memory with another, so a check cannot tell when a pass ends")
          end

          def power_on
            set_buttons(@held)
            waits = @places.pass_waits
            @wait_kinds = waits.begun.to_h { |at| [at, :begun] }.merge(waits.woke.to_h { |at| [at, :woke] })
            @core.record_arrivals(@wait_kinds.keys) unless @wait_kinds.empty?
          end

          def set_buttons(buttons)
            @pad = buttons
            @core.set_keys(IR::Buttons.mask(buttons))
          end

          # The pad is read as the game asks, and no word of the cartridge keeps what a pass read,
          # so this gives back what the run had on the pad while the pass ran. So the check that
          # each pass got its buttons cannot fail on the Advance.
          def buttons_held_now
            @players_held = 1
            @pad
          end

          def play_frame
            decide_buttons
            @core.run_frame
            @frame += 1
            @core.take_arrivals.each { |address, _cycle| note_wait(@wait_kinds.fetch(address)) }
            refuse_question!("the game waited for the screen more often than a check can count") if @core.arrivals_missed.positive?
            @halted ||= @places.pass_waits.halted.include?(@core.registers[:pc])
          end

          # An interrupt that comes on the wait's own instruction runs it again once it is over.
          # That is the same wait: a game that waits twice wakes between.
          def note_wait(kind)
            return note_woken if kind == :woke
            return if waiting?

            @waits_begun += 1
            @first_wait_frame ||= @frame
          end

          # The game goes on from the end of a pass: from a wait it began, or from a page shown
          # late, which waits for nothing and so leaves no pass a check could read.
          def note_woken
            if @waits_woken == @waits_begun
              refuse_question!("a pass that runs late here shows its page at once and does not wait for the screen, " \
                               "so a check cannot read that pass")
            end
            @waits_woken += 1
          end

          def passes = @waits_begun
          def waiting? = @waits_begun > @waits_woken
          def shown_pass = @waits_begun
          def pass_on_screen?(pass) = @waits_woken >= pass

          def state
            fault = @places.runtime[Runtime::Frame::FAULT]
            return Runtime::Frame::WENT_WRONG if fault && !word(fault).zero?

            @halted ? Runtime::Frame::HALTED : Runtime::Frame::RUNNING
          end

          # The count of frames the game measures its first pass from, which the interpreter counts
          # as set up: the cartridge's mark as it stands at the first wait. A game loop sets it as
          # it starts, and a game with no loop leaves it at nought. The count itself may have gone
          # past it by then.
          def pass_taken(pass)
            return unless pass == 1

            @count_at_wake[0] = word(@rom.var_addresses.fetch(IR::Frames::SEEN))
            @setting_up = @count_at_wake[0] + 1
          end

          # Read once the game waits at the end of the pass after +pass+, when the cartridge's mark
          # still holds its count of frames as +pass+ ended. The frames between two waits would not
          # do: a pass that ends as the screen's interrupt arrives waits for the frame after.
          def note_frames_took(pass)
            @count_at_wake[pass] = word(@rom.var_addresses.fetch(IR::Frames::SEEN))
            @frames_took[pass] = @count_at_wake[pass] - @count_at_wake.fetch(pass - 1)
          end

          # The player's cartridge is not told where the run ends. It goes on into one more pass
          # while the last one's picture comes to the screen, and that pass can write save memory
          # again, so the save is read as it stood when the last pass was found.
          def write_last_pass(_frames) = nil
          def mark_last_pass_taken = nil
          def hold_at_last_pass = @save_at_last_pass = @save_as_it_stands&.call

          def play(frames)
            @frames_asked = frames
            super
            return unless @save_at_last_pass

            @save.replace_with_sav(@save_at_last_pass.to_sav, from: "The cartridge's save memory")
          end

          def pass_to_give = passes + 1
          def next_screen_frame = @frame - @first_wait_frame + 1

          def byte(address) = @core.bus_read8(address)
          def read32(address) = @core.bus_read32(address)
          def write32(address, value) = @core.bus_write32(address, value)

          def read_variables
            values = @rom.var_addresses.slice(*@compared_names).transform_values { |address| word(address) }
            counted_as_at_last_wake(values)
          end

          # The count of frames as the game's mark has it, taken where it last woke: the screen's
          # interrupt has counted on since, where the interpreter counts as a pass ends. Before the
          # first wake the interpreter has counted none, whatever the screen has.
          def counted_as_at_last_wake(values)
            return values unless values.key?(IR::Frames::COUNT)
            return values.merge(IR::Frames::COUNT => 0, IR::Frames::SEEN => 0) if @waits_woken.zero?

            values.merge(IR::Frames::COUNT => values.fetch(IR::Frames::SEEN))
          end

          def read_lists
            @places.lists.transform_values { |place| place.items { |address, count| number_at(address, count) } }
          end

          def read_fault
            at = @places.runtime.fetch(Runtime::Frame::FAULT)
            (0...4).map { |k| word(at + (k * 4)) }
          end

          def raise_cartridge_fault!
            code, place, first, second = read_fault
            list = @places.lists.find { |_, kept| kept.base == place }&.first
            raise ProgramError, fault_message(code, list, first, second)
          end

          # No sprites are read yet, so a moment holds none.
          def read_sprites = []

          # The picture is kept for a test to ask for, and not compared yet, so a moment holds none.
          def record_moment(frame, variables, lists, picture, _sounds)
            @vars = variables
            @lists = lists
            @screen = picture if picture
            @moments << Moment.new(frame: frame, variables: variables, picture: nil, sounds: 0, sprites: [],
                                   collections: game_state.except(:vars), sounding: [], motor: false)
            @on_vblank&.call(frame) unless frame == :end
          end

          # A game halts in the middle of a frame, part of which the screen has shown already.
          # Nothing runs after a halt, so the frame after the one under way shows all it drew.
          def finish_after_halt
            2.times { @core.run_frame }
            record_moment(:end, read_variables, read_lists, picture_now(nil), 0)
          end

          # A pass's picture, for a test to read, holding all of the pass and none of the next. Nil
          # where no test will read it: a test reads the picture of each frame as it starts, or the
          # last pass's once the run is over.
          #
          # A screen that draws out of sight and turns the page shows it after the wake. A tiled
          # screen is read as the emulator showed it in the frame the pass ended in. A painted
          # screen shows memory as the game paints it, while the screen is being drawn: that frame
          # can hold part of the pass before, and the next pass paints over memory once the game
          # wakes. So its picture is drawn again from memory as the pass ends
          # (#draw_painted_screen_again).
          DrawnPicture = Data.define(:picture) # nil where the screen turns a page

          def read_picture_drawn
            return unless @on_vblank || passes > @frames_asked

            mode = @core.bus_read16(Console::Hardware::REG_DISPCNT) & 7
            return DrawnPicture.new(picture: nil) if mode >= FIRST_PAGED_MODE

            draw_painted_screen_again if mode == PAINTED_MODE
            DrawnPicture.new(picture: picture_now(nil))
          end

          # The emulator's picture drawn again from video memory as it stands. It is what the pass
          # painted and not what a player saw: a frame shown half painted is hidden, and whatever
          # changes down the screen is lost, since every row is drawn with the settings as they
          # stand. So a game that changes them row by row keeps the frame as it was drawn.
          #
          # A comparison of pictures with the interpreter's must not let this hide a half painted
          # frame the console showed.
          def draw_painted_screen_again
            @core.redraw unless changes_rows_as_drawn?
          end

          # Whether an interrupt or a copy is set to come at the end of each row of the screen.
          def changes_rows_as_drawn?
            hardware = Console::Hardware
            return true unless (@core.bus_read16(hardware::REG_DISPSTAT) & hardware::DISPSTAT_HBLANK_IRQ).zero?

            timing = hardware::DMA_ENABLE | hardware::DMA_SPECIAL
            at_row_end = hardware::DMA_ENABLE | hardware::DMA_AT_HBLANK
            COPIER_CONTROLS.any? { |control| @core.bus_read32(control) & timing == at_row_end }
          end

          def picture_of_pass(_camera, drawn) = drawn && (drawn.picture || picture_now(nil))

          # A picture of a painted screen whose camera the game moves. Where the view sits is in
          # registers that are written and never read back, so that question is refused.
          class MovedViewPicture < CartridgeHeadlessRun::Picture
            def camera_x = refuse_view!(:camera_x)
            def camera_y = refuse_view!(:camera_y)

            private def refuse_view!(name)
              raise RunComparison::CannotAnswer, "the Game Boy Advance lowering cannot answer `#{name}` where a camera moves " \
                                  "a painted screen, which this test asks the interpreter. Say `skip_on_gba` " \
                                  "in this one test."
            end
          end

          def picture_now(_camera)
            width = @core.width
            height = @core.height
            kind = view_moved_over_painting? ? MovedViewPicture : Picture
            shown = shown_colors(width, height)
            view = { camera_x: 0, camera_y: 0 }
            kind.new(shown: shown, width: width, height: height, **view)
          end

          # A camera over tiles moves what is on the screen, and the view itself stays at nought.
          def view_moved_over_painting?
            (@core.bus_read16(Console::Hardware::REG_DISPCNT) & 7) >= PAINTED_MODE &&
              @built_for.walk.any? { |node| node.kind == :camera }
          end
        end
      end
    end
  end
end
