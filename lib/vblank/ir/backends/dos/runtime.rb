# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class DOS
        # THE RUNTIME every DOS program carries, written in the assembler (X86) and linked with the game's code:
        # the start, the wait for the screen, stopping, and the routines that do a number's work the way
        # IR::Int32 says (divide, remainder, shifts) or draw (a pixel, a cleared screen).
        #
        # THE START. DOS jumps to the program with DS and ES pointing at its PSP and the stack where the header
        # says. The runtime points DS and SS at the data segment (loaded as a relocated word, since DOS chose
        # where the program is), tells a reader of the running program where that is (Diagnostics::DOSMemory),
        # clears the segment, sets VGA mode 13h through the BIOS, programs the palette, leaves ES at the game's
        # own picture for the drawing routines (see THE PICTURE), and runs the game.
        #
        # THE FRAME. A frame is one vertical retrace, which bit 3 of port 3DAh says. A pass of the game loop ends
        # by waiting (rt_wait_vblank): it lets any retrace already going end, then waits for the next to
        # begin, which is the frame boundary.
        #
        # HOW MANY FRAMES A PASS TOOK. A program sees a retrace only while it looks at the card, so a pass
        # that works through one never knows. The timer chip does: the runtime sets it to interrupt
        # TICKS_A_FRAME times a frame (rt_timer counts them), and where a wait ends the ticks since the last
        # wait ended, rounded to whole frames, are the frames the pass took. Both ends are retraces, so the
        # ticks are a whole number of frames give or take one tick, and nothing adds up from pass to pass.
        # The BIOS counted the time of day by this interrupt at its own slower rate, so rt_timer calls the
        # BIOS's routine each time that much time has gone by, and the PC's clock keeps right.
        #
        # THE PICTURE. The card shows its memory as it is, at once, so a game that drew straight into it would
        # show each pass half drawn, and a sprite rubbed out and not yet drawn again. So the game draws into a
        # picture of its own in ordinary memory (a segment of 64K, ES while the game runs), and the wait at a
        # pass's end copies it to the card from the top as the retrace begins, while the beam is off the
        # picture, so the player sees whole passes. Only the rows a pass changed are copied (CHANGED_TOP to
        # CHANGED_BOTTOM, which each drawing routine widens), since the card's memory is the slowest in the
        # machine and a pass that moved one thing has no need to send the whole picture. A copy of every row
        # outlasts the retrace: the beam then follows the copy down the picture, and shows a whole pass for
        # as long as the copy keeps ahead of it, which a card too slow for that does not.
        #
        # A screen of more pixels than a segment holds (the 320 x 240 one) keeps its picture a row a segment
        # (Rows), and its card is sent the rows a plane at a time (ModeX). A plain screen's routines are the
        # same instructions they were before either was written.
        #
        # THE KEYBOARD. Each key going down or up interrupts the program (IRQ 1), and the routine the runtime
        # hands the processor for it (rt_keyboard) reads the key's scan code from port 60h and keeps two sets
        # of the game's buttons, a bit each in IR::Buttons's order: the ones down now, and the ones that went
        # down since the last pass ended. A key held down sends its code again and again, so only a key that
        # was up counts as going down. The wait at a pass's end hands both to the game (HELD and PRESSED) and
        # empties the second, so a tap that goes down and up inside one slow pass is still one press. The
        # BIOS's own routine is not called: it would fill its buffer of typed keys and beep when it is full.
        #
        # Not every byte the keyboard sends is a key. The arrows and the right-hand Ctrl and Alt send E0h
        # first; around an arrow a keyboard may send E0h and a Shift's code that nobody pressed; and Pause
        # sends E1h and two bytes that read as other keys. rt_keyboard keeps what it needs to tell (KEY_EXTENDED,
        # KEY_SKIP) and counts none of those as a button.
        #
        # A button down as the game starts is held through its first pass and is one press where that pass
        # ends, as on every console (Reference#read_buttons), whether or not it went down in the pass.
        #
        # What the run is doing is kept where a reader finds it (DOS::HeadlessRun), by the names every cartridge
        # console's runtime keeps: how many passes have ended, which pass the screen shows, whether the game is
        # waiting, and whether it stopped or went wrong.
        module Runtime
          module Frame
            RUNNING = 0
            HALTED = 1
            WENT_WRONG = 2

            include CartridgeFaults

            FAULT_LIST = 4
            FAULT_FIRST = 8
            FAULT_SECOND = 12
            FAULT_BYTES = 16

            STATE = "rt state"
            WAITING = "rt waiting" # 1 while the game waits for its next frame
            PASSES = "rt passes" # passes of the game loop ended
            SHOWN = "rt shown" # the pass whose picture the card shows
            HELD = "rt held"
            SEEN = "rt seen"
            PRESSED = "rt pressed"
            FAULT = "rt fault"
            # Set by whoever reads the run when it has the pass it wanted last: the game shows it and goes no further.
            HOLD = "rt hold"
            # Set when the reader has taken the last pass it compares one by one: no timer moves on after it.
            LAST_PASS_TAKEN = "rt last pass taken"
            # The number of the last pass the reader compares, written by the reader in a game whose tick handler
            # waits (LoweringPlan#keeps_last_pass_number?): two passes can end in one frame there, so the reader
            # cannot mark the last one as it takes it, and the runtime finds the boundary past it itself.
            LAST_PASS = "rt last pass"
            # A PASS IS HELD AT ITS END FOR A READER THAT ASKS (READER_HOLDS), until the reader has taken it
            # (PASS_TAKEN, the number of the last pass it took). A reader looks at the program once a frame, and a
            # pass that ends just before a retrace would otherwise be through its wait, and on into the next pass,
            # before the reader looked: that pass would never be read. The hold comes after the retrace has sent
            # the pass's picture, still WAITING, so a pass the reader took before the retrace, as nearly every one
            # is, waits for nothing, and the retrace is never missed for it; a pass taken late makes the next pass
            # begin late, which it counts as any slow pass. No program run without a reader is ever held.
            READER_HOLDS = "rt reader holds"
            PASS_TAKEN = "rt pass taken"
            FRAMES = "rt frames" # frames counted since the game began
            STEP_TAKEN = "rt step"
            FRAMES_TAKEN = "rt frames taken"
            # The frames the game's first pass took, which is the time setting up took: one more than the frames
            # before the first picture, as every console keeps it (CartridgeHeadlessRun#setting_up_counted).
            SETTING_UP = "rt setting up"
            # The rows of the picture drawn in since the card was last sent it: from the first, up to and not
            # the row after the last. None is from the screen's height to nought.
            CHANGED_TOP = "rt changed top"
            CHANGED_BOTTOM = "rt changed bottom"
            # The timer's ticks since the game began, and what they were where the last wait ended.
            TIMER_TICKS = "rt timer ticks"
            TICKS_MARK = "rt ticks mark"
            # The timer chip's counts since the BIOS's routine was last called, and that routine (offset, segment).
            BIOS_TIME = "rt bios time"
            BIOS_TIMER = "rt bios timer"
            # The buttons as the keyboard's interrupt keeps them: down now, and gone down since the last wait ended.
            KEY_HELD = "rt key held"
            KEY_PRESSED = "rt key pressed"
            # 1 when the byte before this one was E0h, and how many bytes of a Pause are still to come.
            KEY_EXTENDED = "rt key extended"
            KEY_SKIP = "rt key skip"
            # How many frames each of the last STEPS_KEPT passes took, a byte each.
            STEPS = "rt steps"
            STEPS_KEPT = 16

            # What SHOWN holds once a stopped game's last picture is on the screen.
            END_SHOWN = 0xFFFF_FFFF

            WORDS = [STATE, WAITING, PASSES, SHOWN, HELD, SEEN, PRESSED, HOLD, LAST_PASS_TAKEN, FRAMES, STEP_TAKEN,
                     FRAMES_TAKEN, SETTING_UP, CHANGED_TOP, CHANGED_BOTTOM, TIMER_TICKS, TICKS_MARK, BIOS_TIME, BIOS_TIMER, KEY_HELD, KEY_PRESSED,
                     KEY_EXTENDED, KEY_SKIP, READER_HOLDS, PASS_TAKEN].freeze
          end

          # The timer's interrupts in one frame, a power of two so the ticks are made frames by a shift, and
          # the number the timer chip counts down from to make them: a frame's worth of its clock, in parts.
          TICKS_A_FRAME = 8

          # THE AREA DRAWING IS HELD TO (`inside`), for a game that names one: its left, top, right and bottom
          # edges, a word each, the right and the bottom the first column and row outside it. It starts as the
          # whole screen, the lowering changes it where an `inside` opens and puts back what was there where it
          # shuts, and every drawing routine holds what it draws to it. A game with no `inside` keeps no area,
          # and its routines hold their drawing to the screen's own edges, written into them as numbers.
          AREA = "rt area"
          AREA_BYTES = 16

          # The edges a drawing routine holds its drawing to, each a number or a place in memory to compare with.
          Edges = Data.define(:left, :top, :right, :bottom)

          # The video memory's segment, and the card's ports.
          VIDEO = Console::DOSHardware::VIDEO_SEGMENT

          module_function

          # The number the timer chip counts down from for +screen+: a frame's worth of its clock, in
          # TICKS_A_FRAME parts.
          def timer_count(screen)
            (Console::DOSHardware::PIT_CLOCK * screen.cycles_a_frame / (screen.cycles_a_second * TICKS_A_FRAME.to_f)).round
          end

          # +saves+ is how many bytes of save memory the game has, or nil where it keeps nothing
          # there, +clock+ whether it reads or sets the clock, and +area+ whether it holds drawing
          # to an area: a game that does none has none of them.
          def reserve(memory, saves:, clock:, area:, sprites:, walks:, view: false, light: false, turned: false, stacked: false, overlaps: false,
                      sound: false, music: false, effects: 0, music_level: false, music_changes: Music::NO_CHANGES, samples: false, chip_logs: false,
                      real_call: false, extended_art: false, code_moved: false,
                      driver_timer: nil, channel_fades: false, sprites_in_front: false, reflected: nil)
            if real_call
              Flat.reserve(memory, extended_art: extended_art, code_moved: code_moved)
              reflected&.reserve(memory)
            end
            Overlap.reserve(memory) if overlaps
            Fades.reserve(memory, channel_fades: channel_fades) if walks
            View.reserve(memory) if view
            Light.reserve(memory) if light
            Sprites.reserve(memory, sprites, turned: turned, stacked: stacked, in_front: sprites_in_front) if sprites.positive?
            ModeX.reserve(memory) if memory.screen.mode == :mode_x
            Rows.reserve(memory)
            memory.reserve(AREA, AREA_BYTES) if area
            Frame::WORDS.each { |name| memory.reserve(name, 4) }
            memory.reserve(Frame::FAULT, Frame::FAULT_BYTES)
            memory.reserve(Frame::STEPS, Frame::STEPS_KEPT)
            Saving.reserve(memory, saves) if saves
            Clock.reserve(memory) if clock
            Sound.reserve(memory) if sound
            Samples.reserve(memory, chip_logs: chip_logs) if samples
            Music.reserve(memory, effects: effects, level: music_level, changes: music_changes, timer: driver_timer) if music
          end

          # Where each of the runtime's names is, for a reader.
          def places(memory, sprites: false, view: false, sound: false, samples: false)
            names = Frame::WORDS + [Frame::FAULT, Frame::STEPS] + (sprites ? Sprites.places(memory) : []) + (view ? View::PLACES : []) + (sound ? Sound::PLACES : []) + (samples ? Samples.places(memory).keys : []) +
                    (memory.reserved?(Frame::LAST_PASS) ? [Frame::LAST_PASS] : []) +
                    (memory.reserved?(Music::PLAYING) ? Music::WORDS : []) +
                    (memory.reserved?(Music::SLOTS) ? Music::TIMER_PLACES : [])
            names.to_h { |name| [name, memory[name]] }
          end

          # The 6-bit red, green and blue of a 15-bit colour (red in the low five bits): each five-bit channel
          # widened by repeating its top bit, which the card's `(value >> 1)` takes back to the five.
          def dac_of(color)
            [color & 31, (color >> 5) & 31, (color >> 10) & 31].map { |channel| (channel << 1) | (channel >> 4) }
          end

          # The start, then the routines. +palette+ is the 15-bit colours of palette entries
          # 0, 1, 2... as the game starts, and +scene_palettes+ those of each scene, in a game
          # that changes them (Lowering::ScenePalettes).
          # +starts+ is [offset, number] for places that begin on something other than nought.
          # +sprites+ and +view+ are whether the game has sprites over its picture and whether
          # it moves the view over it or shows it in blocks. +light+ is what its light leaves
          # outside it (:black or :backdrop, nil for none). +second+ is whether the player is
          # shown a second picture made from the game's (DOS.picture_shown_after_data).
          # +front_level+ is the level from which sprites are over the picture and not in the
          # view, or nil (Sprites.emit).
          def emit(asm, memory, palette:, starts:, pictures:, saves:, clock:, area:, sprites:, regions:, walks:, second:, view: false, light: nil,
                   channel_fades: false, scene_palettes: nil, front_level: nil,
                   columns: false, fractions: false, frame_begins: nil, bends: nil, lists: false, sorts: false, shown_sorts: false, packs: false, overlaps: false, scenery: nil, sound: false, music_table_at: nil, music_apart_notes: nil, effects: 0, driver_timer: nil, music_level: false, main_volume: nil, music_changes: Music::NO_CHANGES, samples: nil, extended_art: nil, real_call: !extended_art.nil?, reflected: nil,
                   level_art: nil)
            starts += whole_screen_area(memory) if area
            starts += [[memory[Frame::CHANGED_TOP], memory.screen.height]]
            starts += Sprites.starts(memory) if sprites
            starts += View.starts(memory) if view
            starts += Scenery.starts(memory) if scenery
            starts += Sound.starts(memory, main_volume: main_volume) if sound
            emit_start(asm, memory, palette, starts, saves, clock, second, samples: !samples.nil?, extended_art: extended_art, real_call: real_call)
            Saving.emit(asm, memory) if saves
            Clock.emit(asm, memory) if clock
            Sound.emit(asm, memory) if sound
            Samples.emit(asm, memory, samples) if samples
            Music.emit(asm, memory, table_at: music_table_at, apart_notes: music_apart_notes, effects: effects.positive?, timer: driver_timer, level: music_level, changes: music_changes) if music_table_at
            emit_frame(asm, memory, saves, second, walks, frame_begins, scenery: !scenery.nil?, bends: bends, sound: sound,
                                                                        music: !music_table_at.nil?, samples: !samples.nil?)
            palettes = [palette, *scene_palettes]
            Fades.emit(asm, memory, palettes, channel_fades: channel_fades) if walks
            lit = !light.nil?
            emit_picture_shown(asm, memory, sprites: sprites, view: view, light: lit, front_level: front_level) if second
            if light
              # Sprites drawn over the picture shown, whose rows the light fills too: all of them
              # in a game with no layers, and those in front of every background in one with.
              over_picture = sprites && (!Sprites.stacked?(memory) || !front_level.nil?)
              Light.emit(asm, memory, outside: light, sprites: over_picture)
            end
            emit_keyboard(asm, memory)
            emit_timer(asm, memory)
            reflected&.emit_handlers(asm, memory)
            # A build whose code moves above 1 MB has these already, low, before the game's
            # code (Flat.emit_low_code).
            unless extended_art && extended_art.code_moved?
              Flat.emit_exception_handler(asm, fault_address: real_call) if memory.screen.flat?
              Flat.emit_real_interrupt(asm, memory) if real_call
              Flat.emit_load_art(asm, memory, extended_art) if extended_art
            end
            if level_art
              LevelReading.emit(asm, memory, level_art, tiles_at: scenery.fetch(:tiles_at).to_i + level_art.tiles_after,
                                                        tail_bytes: extended_art.bytes,
                                                        sound: sound)
            end
            emit_number_routines(asm)
            emit_fraction_divide(asm) if fractions
            Lists.emit(asm, memory, sorts: sorts, shown_sorts: shown_sorts, packs: packs) if lists
            Overlap.emit(asm, memory) if overlaps
            Scenery.emit(asm, memory, **scenery) if scenery
            Turning.emit_matrix(asm) if (sprites && Sprites.turned?(memory)) || scenery&.fetch(:turned, nil)&.any?
            emit_drawing_routines(asm, memory, edges(memory, area))
            emit_blit_routine(asm, memory, edges(memory, area, seg: :ss)) if pictures
            emit_column_routine(asm, memory, edges(memory, area, seg: :ss)) if columns
            Regions.emit(asm, memory, edges(memory, area, seg: :ss)) if regions
            Rows.emit_row_selector(asm, memory)
          end

          # The area as the program starts: the whole screen, as [place, number] for the start to set.
          def whole_screen_area(memory)
            [0, 0, memory.screen.width, memory.screen.height].each_with_index.map { |edge, i| [memory[AREA] + (i * 4), edge] }
          end

          # The edges the drawing routines compare with: the area's, where the game keeps one, read through
          # +seg+ by a routine whose DS is not the data segment; or the screen's own.
          def edges(memory, area, seg: nil)
            return Edges.new(left: 0, top: 0, right: memory.screen.width, bottom: memory.screen.height) unless area

            Edges.new(*Array.new(4) { |i| X86.mem(nil, memory[AREA] + (i * 4), seg: seg, size: 32) })
          end

          # What a picture's pixel holds where nothing is drawn: a palette entry the build never gives a colour.
          TRANSPARENT = 255

          # Where in the PSP (the 256 bytes DOS puts before a program) the command tail's length is: the tail
          # itself follows it, a space and then what was typed after the program's name.
          PSP_TAIL_LENGTH = 0x80

          def emit_start(asm, memory, palette, starts, saves, clock, second, samples: false, extended_art: nil, real_call: false)
            return emit_start_in_protected_mode(asm, memory, palette, starts, clock, second, extended_art, samples, real_call, saves) if memory.screen.flat?

            ica = Diagnostics::DOSMemory
            asm.label("start")
            # ES is the program's PSP, whose command tail says whether a reader asked for the gate: " HOLD", its
            # length in the byte before it. A tail of no letters is not cleared, so its first letter is read only
            # when the length says there is one; BL is then that letter, or nought.
            asm.xor(:bl, :bl)
            asm.cmp(X86.mem(nil, PSP_TAIL_LENGTH, seg: :es, size: 8), 2)
            asm.jb("rt_no_tail")
            asm.mov(:bl, X86.mem(nil, PSP_TAIL_LENGTH + 2, seg: :es))
            asm.label("rt_no_tail")
            asm.mov(:bp, :es) # the PSP's segment, for the save file's name
            asm.mov_segment(:ax, :data)
            asm.mov(:ds, :ax)
            asm.mov(:ss, :ax)
            asm.mov(:sp, 0xFFFE)
            asm.cld
            asm.xor(:cx, :cx)
            asm.mov(:es, :cx)
            asm.mov(X86.mem(nil, ica::DATA_SEGMENT_AT, seg: :es), :ax)
            asm.mov(:es, :ax)
            asm.xor(:di, :di)
            asm.mov(:cx, memory.cleared_bytes / 4)
            asm.xor(:eax, :eax)
            asm.stos(32, rep: true)
            # The game's picture starts as the card's does once its mode is set: every pixel the first entry.
            ([:back] + (second ? [:shown] : [])).each do |picture|
              Rows.emit_picture_segment(asm, memory, picture)
              asm.xor(:eax, :eax)
              Rows.emit_fill_picture(asm, memory, "rt_start_#{picture}")
            end
            asm.push(:bx) # the letter, kept from whatever the BIOS does with BX, and from the save's start
            asm.call("rt_save_start") if saves
            asm.call("rt_clock_start") if clock
            asm.mov(:ax, Console::DOSHardware::MODE_13H)
            asm.int(0x10)
            asm.pop(:bx)
            asm.mov(:dx, Console::DOSHardware::DAC_WRITE_INDEX)
            asm.xor(:al, :al)
            asm.out_to_dx(:al)
            asm.inc(:dx)
            palette.each do |color|
              dac_of(color).each do |channel|
                asm.mov(:al, channel)
                asm.out_to_dx(:al)
              end
            end
            starts.each { |offset, number| asm.mov(X86.mem(nil, offset, size: 32), number & 0xFFFF_FFFF) }
            # The keyboard's interrupt is handed to rt_keyboard: its offset and this code's segment, written
            # with interrupts off so none comes while the two words are half changed.
            asm.xor(:cx, :cx)
            asm.mov(:es, :cx)
            asm.cli
            asm.mov_offset(:ax, "rt_keyboard")
            asm.mov(X86.mem(nil, Console::DOSHardware::KEYBOARD_VECTOR, seg: :es), :ax)
            asm.mov(X86.mem(nil, Console::DOSHardware::KEYBOARD_VECTOR + 2, seg: :es), :cs)
            emit_timer_start(asm, memory)
            asm.sti
            asm.call("rt_sample_start") if samples # before the gate: it takes the card's time
            # THE GATE, for a program a reader asked to hold: shut and waited at after everything that takes
            # DOSBox time (the mode, the palette), so a reader that finds it shut finds the program waiting
            # there, and the game starts at the moment the reader lets go.
            asm.cmp(:bl, "H".ord)
            asm.jne("rt_gate_open")
            asm.mov(X86.mem(nil, ica::START_GATE_AT, seg: :es, size: 8), 1)
            asm.label("rt_start_gate")
            asm.mov(:al, X86.mem(nil, ica::START_GATE_AT, seg: :es))
            asm.test(:al, :al)
            asm.jne("rt_start_gate")
            asm.label("rt_gate_open")
            # The buttons down as the game starts are held through its first pass. What went down before now
            # is forgotten: the first wait makes its presses from what is down then.
            asm.cli
            asm.mov(:eax, X86.mem(nil, memory[Frame::KEY_HELD], size: 32))
            asm.mov(X86.mem(nil, memory[Frame::HELD], size: 32), :eax)
            asm.mov(X86.mem(nil, memory[Frame::KEY_PRESSED], size: 32), 0)
            asm.sti
            # THE FIRST PASS BEGINS AS A RETRACE DOES. The program is started at any moment of a frame, and a
            # pass that began part way through one would end at a retrace nobody could name ahead of time:
            # the next, or the one after if the pass ran past it. Begun at a retrace, every pass that fits a
            # frame ends at the next one.
            if memory.reserved?(Music::NEXT_WAKE)
              asm.call("rt_sleep_and_mark_retrace")
            else
              asm.call("rt_sleep_until_retrace")
              asm.mov(:eax, X86.mem(nil, memory[Frame::TIMER_TICKS], size: 32))
              asm.mov(X86.mem(nil, memory[Frame::TICKS_MARK], size: 32), :eax)
            end
            Rows.emit_picture_segment(asm, memory, :back)
            asm.call("main")
            asm.jmp("rt_halt")
          end

          # THE START OF A FLAT BUILD, from where its real-mode start (Flat.emit_real_mode_start) jumped in with the
          # processor in 32-bit protected mode: the segment registers set to the program's descriptors, then what the
          # plain start does after setting DS and the mode, and then the interrupts the way protected mode has
          # them (Flat): the interrupt controller's IRQs moved off the vectors the processor keeps for faults, the
          # timer set, and the interrupts let in. BL is still the byte the command tail asked for the gate with.
          def emit_start_in_protected_mode(asm, memory, palette, starts, clock, second, extended_art = nil, samples = false, real_call = false, saves = false)
            asm.label("rt_protected")
            emit_protected_segments(asm)
            if extended_art && extended_art.code_moved?
              # rt_load_code did the clearing, kept what the start found and read the file:
              # this is the copy above 1 MB.
              asm.mov(X86.mem(nil, memory[Flat::CODE_IS_UP], size: 32), 1)
            else
              emit_numbers_cleared(asm, memory)
              Flat.emit_real_call_start(asm, memory) if real_call
              asm.call("rt_load_art") if extended_art
            end
            # The file's name and what it holds, read before the timer starts so DOS's own
            # timer serves the call.
            if saves
              asm.push(:ebx) # BL holds the held-run flag DOS gave at entry
              asm.call("rt_save_start")
              asm.pop(:ebx)
            end
            ([:back] + (second ? [:shown] : [])).each do |picture|
              Rows.emit_picture_segment(asm, memory, picture)
              asm.xor(:eax, :eax)
              Rows.emit_fill_picture(asm, memory, "rt_start_#{picture}")
            end
            emit_start_after_pictures(asm, memory, palette, starts: starts, clock: clock, samples: samples)
          end

          # What protected mode begins with: the non-maskable interrupt back on, and each
          # segment register given its descriptor, the stack at the top of the numbers'
          # segment.
          def emit_protected_segments(asm)
            asm.xor(:al, :al)
            asm.out_byte(Flat::CMOS_INDEX_PORT) # the non-maskable interrupt back on, now it has a table
            asm.mov_segment(:ax, :data)
            asm.mov(:ds, :ax)
            asm.mov(:ss, :ax)
            asm.mov(:esp, 0xFFFC) # a dword-aligned top: a push is four bytes here
            asm.mov(:es, :ax)
            asm.mov_segment(:ax, :flat0)
            asm.mov(:fs, :ax)
            asm.mov_segment(:ax, :art)
            asm.mov(:gs, :ax) # a real selector, so a stray read through GS cannot fault
            asm.cld
          end

          # The numbers the program keeps made nought. ES is the data segment. Changes EAX, ECX
          # and EDI.
          def emit_numbers_cleared(asm, memory)
            asm.xor(:di, :di)
            asm.mov(:cx, memory.cleared_bytes / 4)
            asm.xor(:eax, :eax)
            asm.stos(32, rep: true)
          end

          # The rest of the start in protected mode, from the clock on.
          def emit_start_after_pictures(asm, memory, palette, starts:, clock:, samples:)
            ica = Diagnostics::DOSMemory
            h = Console::DOSHardware
            if clock
              asm.push(:ebx) # BL holds the held-run flag DOS gave at entry, which the clock's start clobbers
              asm.call("rt_clock_start")
              asm.pop(:ebx)
            end
            asm.mov(:dx, h::DAC_WRITE_INDEX)
            asm.xor(:al, :al)
            asm.out_to_dx(:al)
            asm.inc(:dx)
            palette.each do |color|
              dac_of(color).each do |channel|
                asm.mov(:al, channel)
                asm.out_to_dx(:al)
              end
            end
            starts.each { |offset, number| asm.mov(X86.mem(nil, offset, size: 32), number & 0xFFFF_FFFF) }
            emit_interrupts_start(asm, memory)
            asm.call("rt_sample_start") if samples # after the controller is moved and masked: it lets the card's line through
            # THE GATE, as the plain start has it, in the 16 bytes at 0040:00F0 that a reader looks in.
            asm.mov_segment(:ax, :flat0)
            asm.mov(:es, :ax)
            asm.cmp(:bl, "H".ord)
            asm.jne("rt_gate_open")
            asm.mov(X86.mem(nil, ica::START_GATE_AT, seg: :es, size: 8), 1)
            asm.label("rt_start_gate")
            asm.mov(:al, X86.mem(nil, ica::START_GATE_AT, seg: :es))
            asm.test(:al, :al)
            asm.jne("rt_start_gate")
            asm.label("rt_gate_open")
            asm.cli
            asm.mov(:eax, X86.mem(nil, memory[Frame::KEY_HELD], size: 32))
            asm.mov(X86.mem(nil, memory[Frame::HELD], size: 32), :eax)
            asm.mov(X86.mem(nil, memory[Frame::KEY_PRESSED], size: 32), 0)
            asm.sti
            if memory.reserved?(Music::NEXT_WAKE)
              asm.call("rt_sleep_and_mark_retrace")
            else
              asm.call("rt_sleep_until_retrace")
              asm.mov(:eax, X86.mem(nil, memory[Frame::TIMER_TICKS], size: 32))
              asm.mov(X86.mem(nil, memory[Frame::TICKS_MARK], size: 32), :eax)
            end
            Rows.emit_picture_segment(asm, memory, :back)
            asm.call("main")
            asm.jmp("rt_halt")
          end

          # The interrupt controller's IRQs moved, once, to the vectors the interrupt table has handlers at
          # (Flat::INTERRUPT_BASE) with the same ones masked as were, the second controller's all masked (none of its IRQs is
          # used), then the timer chip set and the interrupts let in. A call back to DOS does not move them again
          # (Flat.emit_real_call): the controller stays here, and real mode has routines at these vectors.
          def emit_interrupts_start(asm, memory)
            h = Console::DOSHardware
            asm.cli
            asm.mov(:al, 0x11) # initialise, and a fourth control word follows
            asm.out_byte(h::INTERRUPT_CONTROLLER)
            asm.mov(:al, Flat::INTERRUPT_BASE)
            asm.out_byte(0x21)
            asm.mov(:al, 4) # the second controller is on IRQ 2
            asm.out_byte(0x21)
            asm.mov(:al, 1) # 8086 mode
            asm.out_byte(0x21)
            # Every line is masked but the timer's and the keyboard's, the two this build handles. The BIOS's mask
            # let others through (the floppy's, a printer's), which would have no handler here.
            asm.mov(:al, 0xFC)
            asm.out_byte(0x21)
            asm.mov(:al, 0xFF)
            asm.out_byte(0xA1)
            emit_timer_start(asm, memory)
            asm.sti
          end

          # rt_sleep_and_mark_retrace: the wait that begins a pass of a game on a sound driver's
          # timer, the retrace waited for and then marked (rt_music_mark_retrace, which reads the
          # timer's counter). A tick that came between the two would put the read late by the
          # whole of its handler, and the clock set from the read with it. So each look at the
          # card is made with interrupts off, and they stay off from the sight of the retrace to
          # the end of the mark. Between looks they are on for one instruction, which is enough
          # for a tick that waits to be taken. STI takes effect after the instruction that follows
          # it, so the jump back is that instruction.
          def emit_sleep_and_mark_retrace(asm)
            retrace = Console::DOSHardware::RETRACE_BIT
            asm.label("rt_sleep_and_mark_retrace")
            asm.mov(:dx, Console::DOSHardware::INPUT_STATUS)
            asm.label("rt_mark_retrace_ends")
            asm.in_from_dx(:al)
            asm.test(:al, retrace)
            asm.jne("rt_mark_retrace_ends")
            asm.label("rt_mark_retrace_begins")
            asm.cli
            asm.in_from_dx(:al)
            asm.test(:al, retrace)
            asm.jne("rt_retrace_seen")
            asm.sti
            asm.jmp("rt_mark_retrace_begins")
            asm.label("rt_retrace_seen") # the retrace has been seen (DOS::SoundClock)
            asm.call("rt_music_mark_retrace")
            asm.sti
            asm.ret
          end

          # The end of a pass, stopping, and the wait for a retrace they share.
          # +frame_begins+ is the game's routine run at each frame boundary (its timers, TimerSteps), or nil.
          # +scenery+ is whether the game shows a screen of tiles, whose view is built as each pass ends where it is owed.
          # +bends+ is the game's routine that works out each bent background's rows (Lowering::Scenery#emit_bend_routine).
          def emit_frame(asm, memory, saves, second, walks, frame_begins = nil, scenery: false, bends: nil, sound: false, music: false, samples: false)
            timer = music && memory.reserved?(Music::NEXT_WAKE)
            at = ->(name) { X86.mem(nil, memory[name], size: 32) }
            retrace = Console::DOSHardware::RETRACE_BIT

            # A frame boundary: the start of the card's next retrace. A program a reader plays waits here
            # too: the emulator's frame is one retrace (RubyDOSEmulator::Core#run_frame), so each frame it
            # plays holds exactly one boundary.
            asm.label("rt_sleep_until_retrace")
            asm.mov(:dx, Console::DOSHardware::INPUT_STATUS)
            asm.label("rt_retrace_ends")
            asm.in_from_dx(:al)
            asm.test(:al, retrace)
            asm.jne("rt_retrace_ends")
            asm.label("rt_retrace_begins")
            asm.in_from_dx(:al)
            asm.test(:al, retrace)
            asm.je("rt_retrace_begins")
            asm.label("rt_retrace_seen") unless timer # named once: see rt_sleep_and_mark_retrace
            asm.ret
            emit_sleep_and_mark_retrace(asm) if timer

            asm.label("rt_wait_vblank")
            asm.mov(:eax, at.call(Frame::PASSES))
            asm.inc(:eax)
            asm.mov(at.call(Frame::PASSES), :eax)
            # The bends first, as the interpreter works them out at a console that places its scroll
            # before the wait (Reference#advance_frame).
            asm.call(bends) if bends
            if frame_begins
              # What keeps time by the frame moves on, unless a reader has taken the last pass it compares,
              # after which the interpreter moves nothing on.
              asm.cmp(at.call(Frame::LAST_PASS_TAKEN), 0)
              asm.jne("rt_wait_timers_moved")
              # ...or the pass that just ended comes after the last one it compares (Frame::LAST_PASS).
              if memory.reserved?(Frame::LAST_PASS)
                asm.mov(:eax, at.call(Frame::LAST_PASS))
                asm.test(:eax, :eax)
                asm.je("rt_wait_timers_move")
                asm.cmp(:eax, at.call(Frame::PASSES))
                asm.jb("rt_wait_timers_moved")
                asm.label("rt_wait_timers_move")
              end
              asm.call(frame_begins)
              asm.label("rt_wait_timers_moved")
            end
            asm.call("rt_scenery_paint_owed") if scenery
            asm.call("rt_picture_shown") if second # before a reader is told the pass has ended
            emit_pass_frame_count(asm, at, memory)
            asm.mov(at.call(Frame::WAITING), 1)
            if music && !timer
              # The songs move on before the wait, so a reader sees them with the pass, unless the reader has taken
              # the last pass it compares, after which the interpreter moves nothing on.
              asm.cmp(at.call(Frame::LAST_PASS_TAKEN), 0)
              asm.jne("rt_music_pass_ended")
              # ...or the pass that just ended comes after the last one it compares (Frame::LAST_PASS), as the
              # timers' gate before the wait is written.
              if memory.reserved?(Frame::LAST_PASS)
                asm.mov(:eax, at.call(Frame::LAST_PASS))
                asm.test(:eax, :eax)
                asm.je("rt_music_pass_steps")
                asm.cmp(:eax, at.call(Frame::PASSES))
                asm.jb("rt_music_pass_ended")
                asm.label("rt_music_pass_steps")
              end
              asm.call("rt_music_pass_end")
              asm.label("rt_music_pass_ended")
            end
            if samples
              # The recordings' frames move on before the wait too, so a reader sees what they logged with the pass, and
              # not after the last pass it compares (as the songs'): ECX is the frames the pass takes.
              asm.cmp(at.call(Frame::LAST_PASS_TAKEN), 0)
              asm.jne("rt_wait_samples_moved")
              if memory.reserved?(Frame::LAST_PASS)
                asm.mov(:eax, at.call(Frame::LAST_PASS))
                asm.test(:eax, :eax)
                asm.je("rt_wait_samples_move")
                asm.cmp(:eax, at.call(Frame::PASSES))
                asm.jb("rt_wait_samples_moved")
                asm.label("rt_wait_samples_move")
              end
              asm.mov(:ecx, at.call(Frame::FRAMES_TAKEN))
              asm.call("rt_sample_frames")
              asm.label("rt_wait_samples_moved")
            end
            asm.call("rt_save_flush") if saves # what the pass saved, to the disk while there is only waiting to do
            asm.call("rt_walk_work") if walks
            # The pass's work is done. A reader notes here what the program has (DOS::PassWatch).
            asm.label("rt_pass_ends")
            # The next pass's frames are counted from this retrace, so the time the picture takes to send, which
            # can run past a retrace, is counted in the pass after it and no frame is lost.
            if timer
              asm.call("rt_sleep_and_mark_retrace")
            else
              asm.call("rt_sleep_until_retrace")
              asm.mov(:eax, at.call(Frame::TIMER_TICKS))
              asm.mov(at.call(Frame::TICKS_MARK), :eax)
            end
            # The buttons, taken from the keyboard's interrupt with interrupts off, so a key cannot go down
            # between the two halves and be lost. THEY ARE TAKEN AS THE RETRACE BEGINS, before anything is
            # sent to the card: a pass that changed the whole picture takes longer to send than the retrace
            # lasts, and a key that went down after the retrace ended would be read with this pass's buttons
            # rather than the next pass's.
            asm.cli
            asm.mov(:eax, at.call(Frame::KEY_PRESSED))
            # Where the first pass ends nothing was down before, so every button down now is a press.
            asm.cmp(at.call(Frame::PASSES), 1)
            asm.jne("rt_wait_not_first")
            asm.or(:eax, at.call(Frame::KEY_HELD))
            asm.label("rt_wait_not_first")
            asm.mov(at.call(Frame::PRESSED), :eax)
            asm.mov(at.call(Frame::KEY_PRESSED), 0)
            asm.mov(:eax, at.call(Frame::KEY_HELD))
            asm.mov(at.call(Frame::HELD), :eax)
            asm.sti
            # A game on a driver's timer has had its wakes played from the timer's interrupt, and
            # the retrace is where what its last frame still owes is played, and what the pass asked
            # for is heard (Music, "Wakes from the timer's interrupt").
            asm.call("rt_music_pass_close") if timer
            asm.call("rt_walk_send") if walks
            asm.call("rt_show_picture")
            # The frames the pass took, into ECX: counted once, before the wait began
            # (#emit_pass_frame_count).
            asm.mov(:ecx, at.call(Frame::FRAMES_TAKEN))
            asm.mov(:eax, at.call(Frame::PASSES))
            asm.mov(at.call(Frame::SHOWN), :eax)
            # Held for a reader until it has taken this pass, now shown (Frame::READER_HOLDS). A reader nearly
            # always took it before the retrace and nothing is held; the time held is the next pass's.
            asm.cmp(at.call(Frame::READER_HOLDS), 0)
            asm.je("rt_wait_not_held")
            if timer # the pass is read as it ended, so no wake plays until it is taken
              asm.mov(at.call(Music::WAKES_HELD), 1)
              asm.mov(at.call(Music::WAKES_LIVE), 0)
            end
            asm.label("rt_wait_held")
            asm.mov(:eax, at.call(Frame::PASSES))
            asm.cmp(:eax, at.call(Frame::PASS_TAKEN))
            asm.jbe("rt_wait_held_over")
            asm.hlt # until the timer's next tick
            asm.jmp("rt_wait_held")
            asm.label("rt_wait_held_over")
            if timer
              # Interrupts are kept out while the hold is let go: a tick between the two writes
              # would find the wakes neither held nor live, and would neither play nor count.
              asm.pushf
              asm.cli
              asm.mov(at.call(Music::WAKES_HELD), 0)
              asm.cmp(at.call(Music::WAKES_OFF), 0)
              asm.jne("rt_wait_wakes_stay_off")
              # The reader has taken the last pass it compares: the interpreter plays no wake after
              # it, and the ticks the hold counted owe none.
              asm.cmp(at.call(Frame::LAST_PASS_TAKEN), 0)
              asm.jne("rt_wait_wakes_stay_off")
              asm.cmp(at.call(Music::WAKES_COUNTED), 0)
              asm.je("rt_wait_wakes_stay_off")
              asm.mov(at.call(Music::WAKES_LIVE), 1)
              asm.label("rt_wait_wakes_stay_off")
              asm.popf
            end
            asm.label("rt_wait_not_held")
            asm.mov(:eax, at.call(Frame::HOLD))
            asm.test(:eax, :eax)
            asm.jne("rt_stopped")
            asm.mov(:eax, at.call(Frame::FRAMES))
            asm.add(:eax, :ecx)
            asm.mov(at.call(Frame::FRAMES), :eax)
            # Each frame the pass took moves the fades on: on a driver's timer, where the pass's
            # close plays its sound (Music.emit_pass_close).
            asm.call("rt_sound_frames") if sound && !timer
            # The same number for a reader, a byte for each of the last passes, and for the game, which
            # catches up by no more than IR::Frames::MOST.
            asm.mov(:eax, :ecx)
            asm.cmp(:eax, 255)
            asm.jbe("rt_wait_fits_byte")
            asm.mov(:eax, 255)
            asm.label("rt_wait_fits_byte")
            asm.mov(:bx, X86.mem(nil, memory[Frame::PASSES])) # the count's low half: only its low bits are wanted
            asm.and(:bx, Frame::STEPS_KEPT - 1)
            asm.mov(X86.mem(:bx, memory[Frame::STEPS], size: 8), :al)
            asm.cmp(:ecx, IR::Frames::MOST)
            asm.jbe("rt_wait_step")
            asm.mov(:ecx, IR::Frames::MOST)
            asm.label("rt_wait_step")
            asm.mov(at.call(Frame::STEP_TAKEN), :ecx)
            asm.mov(at.call(Frame::WAITING), 0)
            asm.ret

            # Stopping: the game is marked as halted, and the last picture is shown by the retrace after it.
            asm.label("rt_halt")
            asm.call("rt_save_flush") if saves
            asm.call("rt_scenery_paint_owed") if scenery
            asm.call("rt_picture_shown") if second
            asm.mov(at.call(Frame::STATE), Frame::HALTED)
            asm.mov(at.call(Music::WAKES_LIVE), 0) if timer
            asm.call("rt_walk_work") if walks
            asm.call("rt_sleep_until_retrace")
            asm.call("rt_walk_send") if walks
            asm.call("rt_show_picture")
            asm.mov(at.call(Frame::SHOWN), Frame::END_SHOWN)
            asm.label("rt_stopped")
            # A stopped game still lets a beep die away, a frame at a time: the chip would hold its note for ever.
            if sound
              asm.call("rt_sleep_until_retrace")
              asm.mov(:ecx, 1)
              asm.call("rt_sound_frames")
            end
            asm.jmp("rt_stopped")

            emit_show_picture(asm, memory, second ? :shown : :back)

            # Going wrong: what went wrong is already in FAULT, and the game goes no further.
            asm.label("rt_fault")
            asm.call("rt_save_flush") if saves
            asm.call("rt_scenery_paint_owed") if scenery
            asm.call("rt_picture_shown") if second
            asm.call("rt_walk_work") if walks
            asm.call("rt_sleep_until_retrace")
            asm.call("rt_walk_send") if walks
            asm.call("rt_show_picture") # what the pass drew before it went wrong
            asm.mov(at.call(Frame::STATE), Frame::WENT_WRONG)
            asm.mov(at.call(Music::WAKES_LIVE), 0) if timer
            asm.jmp("rt_stopped")
          end

          # The bytes that are not keys, with the byte just read in AL: a Pause's first byte and the two after
          # it are passed over, and so is E0h, which is remembered for the byte after it. Leaves BL 1 where the
          # byte before this one was E0h.
          def emit_keyboard_prefixes(asm, memory)
            h = Console::DOSHardware
            extended = X86.mem(nil, memory[Frame::KEY_EXTENDED], size: 8)
            skip = X86.mem(nil, memory[Frame::KEY_SKIP], size: 8)
            asm.cmp(:al, h::PAUSE_KEY)
            asm.jne("rt_keyboard_not_pause")
            asm.mov(skip, h::PAUSE_BYTES_AFTER)
            asm.jmp("rt_keyboard_done")
            asm.label("rt_keyboard_not_pause")
            asm.cmp(skip, 0)
            asm.je("rt_keyboard_not_skipped")
            asm.dec(skip)
            asm.jmp("rt_keyboard_done")
            asm.label("rt_keyboard_not_skipped")
            asm.cmp(:al, h::EXTENDED_KEY)
            asm.jne("rt_keyboard_not_extended")
            asm.mov(extended, 1)
            asm.jmp("rt_keyboard_done")
            asm.label("rt_keyboard_not_extended")
            asm.mov(:bl, extended)
            asm.mov(extended, 0)
          end

          # The timer chip set to its count for the screen (timer_count) and its interrupt handed to rt_timer,
          # the BIOS's routine kept to be called. ES is nought (the interrupt table's segment) and interrupts are off.
          def emit_timer_start(asm, memory)
            h = Console::DOSHardware
            unless memory.screen.flat? # a flat program's interrupt table already names its routines (Flat)
              bios = memory[Frame::BIOS_TIMER]
              asm.mov(:ax, X86.mem(nil, h::TIMER_VECTOR, seg: :es))
              asm.mov(X86.mem(nil, bios), :ax)
              asm.mov(:ax, X86.mem(nil, h::TIMER_VECTOR + 2, seg: :es))
              asm.mov(X86.mem(nil, bios + 2), :ax)
              asm.mov_offset(:ax, "rt_timer")
              asm.mov(X86.mem(nil, h::TIMER_VECTOR, seg: :es), :ax)
              asm.mov(X86.mem(nil, h::TIMER_VECTOR + 2, seg: :es), :cs)
            end
            # A game whose songs play from this interrupt reads where the counter is (Music), so it
            # counts as a rate generator.
            asm.mov(:al, memory.reserved?(Music::NEXT_WAKE) ? h::PIT_RATE_GENERATOR_COUNTER_0 : h::PIT_SET_COUNTER_0)
            asm.out_byte(h::PIT_COMMAND)
            asm.mov(:al, timer_count(memory.screen) & 0xFF)
            asm.out_byte(h::PIT_COUNTER_0)
            asm.mov(:al, timer_count(memory.screen) >> 8)
            asm.out_byte(h::PIT_COUNTER_0)
          end

          # rt_timer, the timer's interrupt: one more tick, and the BIOS's routine called as an interrupt calls
          # it (the flags pushed, then a far call) each time the chip has counted what the BIOS set it to.
          # That routine tells the interrupt controller the interrupt was served; when it is not called, this does.
          # The BIOS set the chip to count 65536, which is what a 16-bit sum of the counts carries at.
          def emit_timer(asm, memory)
            h = Console::DOSHardware
            asm.label("rt_timer")
            asm.push(:ax)
            asm.push(:ds)
            asm.mov_segment(:ax, :data)
            asm.mov(:ds, :ax)
            asm.inc(X86.mem(nil, memory[Frame::TIMER_TICKS], size: 32))
            asm.call("rt_chiplog_timer") if memory.reserved?(ChipLogs::VOICE_TABLE) # the AdLib logs' ticks (ChipLogs)
            if memory.screen.flat? # the BIOS's routine is not there to be called: see Flat, "Interrupts"
              asm.mov(:al, h::END_OF_INTERRUPT)
              asm.out_byte(h::INTERRUPT_CONTROLLER)
              asm.call("rt_music_timer_wake") if memory.reserved?(Music::NEXT_WAKE)
              asm.pop(:ds)
              asm.pop(:ax)
              return asm.iret
            end
            asm.add(X86.mem(nil, memory[Frame::BIOS_TIME], size: 16), timer_count(memory.screen))
            asm.jb("rt_timer_bios")
            asm.mov(:al, h::END_OF_INTERRUPT)
            asm.out_byte(h::INTERRUPT_CONTROLLER)
            asm.jmp("rt_timer_done")
            asm.label("rt_timer_bios")
            asm.pushf
            asm.call_far(X86.mem(nil, memory[Frame::BIOS_TIMER]))
            asm.label("rt_timer_done")
            # Interrupts are still off here, so no second tick comes in while a wake plays (Music).
            asm.call("rt_music_timer_wake") if memory.reserved?(Music::NEXT_WAKE)
            asm.pop(:ds)
            asm.pop(:ax)
            asm.iret
          end

          # rt_picture_shown: THE PICTURE SHOWN made from the game's as a pass ends, in a game that has one
          # (Sprites and View say why each wants it), and the routines it is made with. rt_picture_rows
          # brings the rows marked as changed over from the game's picture, as the view has them in a game
          # with a camera or blocks.
          def emit_picture_shown(asm, memory, sprites:, view:, light:, front_level: nil)
            asm.label("rt_picture_shown")
            asm.call("rt_light_mark") if light # the rows the light left or came to, made again
            asm.call("rt_view_rows") if view
            made = sprites ? "rt_sprites_over_picture" : "rt_picture_rows"
            if light
              asm.call(made)
              asm.jmp("rt_light_shade") # then filled outside the light
            else
              asm.jmp(made)
            end
            Sprites.emit(asm, memory, front: front_level) if sprites
            return View.emit(asm, memory) if view

            emit_copy_changed_rows(asm, memory, "rt_picture_rows", from: :back, to: :shown, forget: false)
          end

          # rt_show_picture: the rows that changed, copied to the card from the picture the player is shown
          # (+shown+, a segment's name: the game's own, or its picture with the sprites over it), and none
          # marked as changed after.
          # The frames the pass takes, counted once as the pass ends and kept in FRAMES_TAKEN: the retraces
          # that will have gone by when the wait is over, which is the timer's whole ticks since the last wait
          # ended, a frame at a time, and the retrace the wait is for. At least one, and at most what a byte
          # of the reader's record holds (Frame::STEPS). The songs, the beep's fade, the timers and the reader
          # all take this one number.
          def emit_pass_frame_count(asm, at, memory)
            if memory.reserved?(Music::NEXT_WAKE)
              emit_frames_since_retrace_from_counter(asm, at, memory)
            else
              asm.mov(:ecx, at.call(Frame::TIMER_TICKS))
              asm.sub(:ecx, at.call(Frame::TICKS_MARK))
              asm.shr(:ecx, TICKS_A_FRAME.bit_length - 1)
            end
            asm.inc(:ecx)
            # THE FIRST PASS TAKES ONE FRAME however long the game took to set up: the frames before its first
            # picture move no music, timer or fade (Reference#frames_setting_up), and only the count of frames
            # shown takes them (#emit_wait_vblank). That count is kept whole, a word wide, not cut to a byte.
            asm.cmp(at.call(Frame::PASSES), 1)
            asm.jne("rt_pass_frames_cut")
            asm.mov(at.call(Frame::SETTING_UP), :ecx)
            asm.mov(:ecx, 1)
            asm.jmp("rt_pass_frames_kept")
            asm.label("rt_pass_frames_cut")
            asm.cmp(:ecx, 255)
            asm.jbe("rt_pass_frames_kept")
            asm.mov(:ecx, 255)
            asm.label("rt_pass_frames_kept")
            asm.mov(at.call(Frame::FRAMES_TAKEN), :ecx)
          end

          # ECX = the whole frames gone by since the retrace was seen, for a game whose songs play
          # from the timer (Music, "Wakes from the timer's interrupt"). The interrupts are not
          # locked to the retrace, so the count of them says a frame has gone by for a part of a
          # tick before it has: it is the clocks since, read from the counter
          # (Music.emit_counter_now), that are divided by a frame's. Changes only ECX.
          def emit_frames_since_retrace_from_counter(asm, at, memory)
            period = timer_count(memory.screen)
            asm.pushf
            asm.cli
            asm.push(:eax)
            asm.push(:edx)
            Music.emit_counter_now(asm, period)
            asm.push(:eax)
            asm.mov(:eax, at.call(Frame::TIMER_TICKS))
            asm.sub(:eax, at.call(Frame::TICKS_MARK))
            asm.mov(:ecx, period)
            asm.mul(:ecx)
            asm.pop(:edx)
            asm.add(:eax, at.call(Music::MARK_COUNT))
            asm.sub(:eax, :edx)
            # Fewer than none is a reload whose interrupt DOSBox has held back
            # (Music.emit_frames_from_retraces): its period has gone by.
            asm.test(:eax, :eax)
            asm.jns("rt_frames_since_retrace_counted")
            asm.add(:eax, period)
            asm.label("rt_frames_since_retrace_counted")
            asm.xor(:edx, :edx)
            asm.mov(:ecx, period * TICKS_A_FRAME)
            asm.div(:ecx)
            asm.mov(:ecx, :eax)
            asm.pop(:edx)
            asm.pop(:eax)
            asm.popf
          end

          def emit_show_picture(asm, memory, shown)
            case memory.screen.mode
            when :mode_x then return ModeX.emit_show_picture(asm, memory, shown)
            when :mode_13h then nil
            else raise LoweringError, "no routine sends the card a picture in the mode #{memory.screen.mode.inspect}"
            end

            emit_copy_changed_rows(asm, memory, "rt_show_picture", from: shown, to: VIDEO, forget: true)
          end

          # A routine +label+ that copies the rows marked as changed from the segment +from+ to the segment
          # +to+, each a segment's name or its number, and with +forget+ leaves none marked. A row is 320
          # bytes, eighty moves of four. Changes AX, CX and DX.
          def emit_copy_changed_rows(asm, memory, label, from:, to:, forget:)
            return emit_copy_changed_rows_apart(asm, memory, label, from: from, to: to, forget: forget) if Rows.apart?(memory.screen)

            top = X86.mem(nil, memory[Frame::CHANGED_TOP], size: 16)
            bottom = X86.mem(nil, memory[Frame::CHANGED_BOTTOM], size: 16)
            width = memory.screen.width
            asm.label(label)
            asm.mov(:ax, bottom)
            asm.sub(:ax, top)
            asm.jbe("#{label}_done")
            asm.push(:ds)
            asm.push(:es)
            asm.push(:si)
            asm.push(:di)
            asm.mov(:cx, width / 4)
            asm.mul(:cx)
            asm.push(:ax) # how many moves of four
            asm.mov(:ax, top)
            asm.mov(:cx, width)
            asm.mul(:cx)
            asm.mov(:si, :ax)
            asm.mov(:di, :ax)
            if forget
              asm.mov(top, memory.screen.height)
              asm.mov(bottom, 0)
            end
            asm.pop(:cx)
            emit_segment_into(asm, :es, to)
            emit_segment_into(asm, :ds, from)
            asm.movs(32, rep: true)
            asm.pop(:di)
            asm.pop(:si)
            asm.pop(:es)
            asm.pop(:ds)
            asm.label("#{label}_done")
            asm.ret
          end

          # The same for a picture too big for a segment (Rows), from one such picture to another,
          # each a segment's name (the card's memory is no such picture: ModeX sends it). Such a
          # picture is a 32-bit program's, in one piece, so the rows are one move by 32-bit offsets.
          # Changes AX, CX and DX.
          def emit_copy_changed_rows_apart(asm, memory, label, from:, to:, forget:)
            top = X86.mem(nil, memory[Frame::CHANGED_TOP], size: 16)
            bottom = X86.mem(nil, memory[Frame::CHANGED_BOTTOM], size: 16)
            screen = memory.screen
            asm.label(label)
            asm.movzx(:eax, bottom)
            asm.movzx(:edx, top)
            asm.sub(:eax, :edx)
            asm.jbe("#{label}_done")
            asm.push(:ds)
            asm.push(:es)
            asm.push(:esi)
            asm.push(:edi)
            asm.mov(:ecx, screen.width / 4)
            asm.imul(:ecx, :eax) # how many moves of four
            asm.mov(:esi, screen.width)
            asm.imul(:esi, :edx)
            asm.mov(:edi, :esi)
            if forget
              asm.mov(top, screen.height)
              asm.mov(bottom, 0)
            end
            emit_segment_into(asm, :es, to)
            emit_segment_into(asm, :ds, from)
            asm.movs(32, rep: true, wide: true)
            asm.pop(:edi)
            asm.pop(:esi)
            asm.pop(:es)
            asm.pop(:ds)
            asm.label("#{label}_done")
            asm.ret
          end

          # A segment register pointed at +segment+: a segment of the program's by its name, or a number.
          def emit_segment_into(asm, register, segment)
            if segment.is_a?(Symbol) then asm.mov_segment(:ax, segment)
            elsif asm.code32? && segment == VIDEO then asm.mov_segment(:ax, :video) # the card's memory has a descriptor
            else asm.mov(:ax, segment)
            end
            asm.mov(register, :ax)
          end

          # Rows +top+ up to and not +bottom+ (16-bit registers) marked as changed, for rt_show_picture. +tag+
          # names the routine marking them, for its labels, and +seg+ is for one whose DS is not the data segment.
          def emit_mark_rows(asm, memory, top, bottom, tag, seg: nil)
            first = X86.mem(nil, memory[Frame::CHANGED_TOP], seg: seg, size: 16)
            past = X86.mem(nil, memory[Frame::CHANGED_BOTTOM], seg: seg, size: 16)
            asm.cmp(top, first)
            asm.jae("#{tag}_top_marked")
            asm.mov(first, top)
            asm.label("#{tag}_top_marked")
            asm.cmp(bottom, past)
            asm.jbe("#{tag}_bottom_marked")
            asm.mov(past, bottom)
            asm.label("#{tag}_bottom_marked")
          end

          # Every row marked as changed.
          def emit_mark_every_row(asm, memory)
            asm.mov(X86.mem(nil, memory[Frame::CHANGED_TOP], size: 16), 0)
            asm.mov(X86.mem(nil, memory[Frame::CHANGED_BOTTOM], size: 16), memory.screen.height)
          end

          # rt_keyboard, the keyboard's interrupt (see THE KEYBOARD above). It keeps every register it uses,
          # since it runs in the middle of whatever the game was doing. A scan code's low seven bits are the
          # key and its top bit says the key was let go; the arrows send a byte of E0h first, which is no
          # key of the game's and falls through. The buttons' bits fit the low word of each set.
          def emit_keyboard(asm, memory)
            h = Console::DOSHardware
            held = X86.mem(nil, memory[Frame::KEY_HELD], size: 16)
            pressed = X86.mem(nil, memory[Frame::KEY_PRESSED], size: 16)
            asm.label("rt_keyboard")
            asm.push(:ax)
            asm.push(:bx)
            asm.push(:ds)
            asm.mov_segment(:ax, :data)
            asm.mov(:ds, :ax)
            asm.in_byte(h::KEYBOARD_PORT)
            if asm.flat?
              # A routine of its own takes the byte, so that the keys kept during a call back to real mode can be given to it
              # (Flat.emit_real_interrupt); the interrupt's routine around it answers the controller.
              asm.call("rt_keyboard_byte")
              asm.mov(:al, h::END_OF_INTERRUPT)
              asm.out_byte(h::INTERRUPT_CONTROLLER)
              asm.pop(:ds)
              asm.pop(:bx)
              asm.pop(:ax)
              asm.iret
              asm.label("rt_keyboard_byte")
            end
            emit_keyboard_prefixes(asm, memory)
            asm.mov(:ah, :al)
            asm.and(:al, h::RELEASE_BIT - 1)
            # A Shift's code after E0h is one the keyboard made up.
            asm.test(:bl, :bl)
            asm.je("rt_keyboard_real")
            h::SHIFT_KEYS.each do |shift|
              asm.cmp(:al, shift)
              asm.je("rt_keyboard_done")
            end
            asm.label("rt_keyboard_real")
            Console::DOS.buttons.each do |button|
              asm.cmp(:al, h::SCAN_CODES.fetch(button))
              asm.jne("rt_keyboard_not_#{button}")
              asm.mov(:bx, Buttons.mask(button))
              asm.jmp("rt_keyboard_button")
              asm.label("rt_keyboard_not_#{button}")
            end
            asm.jmp("rt_keyboard_done")
            asm.label("rt_keyboard_button")
            asm.test(:ah, h::RELEASE_BIT)
            asm.jne("rt_keyboard_up")
            asm.mov(:ax, held)
            asm.test(:ax, :bx)
            asm.jne("rt_keyboard_done")
            asm.or(held, :bx)
            asm.or(pressed, :bx)
            asm.jmp("rt_keyboard_done")
            asm.label("rt_keyboard_up")
            asm.not(:bx)
            asm.and(held, :bx)
            asm.label("rt_keyboard_done")
            return asm.ret if asm.flat?

            asm.mov(:al, h::END_OF_INTERRUPT)
            asm.out_byte(h::INTERRUPT_CONTROLLER)
            asm.pop(:ds)
            asm.pop(:bx)
            asm.pop(:ax)
            asm.iret
          end

          # IR::Int32 for the operations the processor does differently. Each takes the left number in EAX and
          # the right in ECX, and leaves the answer in EAX.
          def emit_number_routines(asm)
            # Divide: by nought gives 1, or -1 for a negative number (Int32.quotient_by_zero). By -1 is a
            # negation, which wraps for the smallest number where IDIV would stop the program. Otherwise
            # IDIV, which truncates toward zero as Int32.div does.
            asm.label("rt_div32")
            asm.test(:ecx, :ecx)
            asm.jne("rt_div32_by_something")
            asm.mov(:ecx, 1)
            asm.test(:eax, :eax)
            asm.jns("rt_div32_positive")
            asm.mov(:ecx, -1)
            asm.label("rt_div32_positive")
            asm.mov(:eax, :ecx)
            asm.ret
            asm.label("rt_div32_by_something")
            asm.cmp(:ecx, -1)
            asm.jne("rt_div32_divides")
            asm.neg(:eax)
            asm.ret
            asm.label("rt_div32_divides")
            asm.cdq
            asm.idiv(:ecx)
            asm.ret

            # Remainder with Ruby's meaning: the sign of the divisor. IDIV leaves the sign of the dividend, so
            # a remainder that is not nought and has the other sign than the divisor has the divisor added.
            # By nought gives the number back (Int32.mod), and by -1 gives nought, where IDIV would stop.
            asm.label("rt_mod32")
            asm.test(:ecx, :ecx)
            asm.jne("rt_mod32_by_something")
            asm.ret
            asm.label("rt_mod32_by_something")
            asm.cmp(:ecx, -1)
            asm.jne("rt_mod32_divides")
            asm.xor(:eax, :eax)
            asm.ret
            asm.label("rt_mod32_divides")
            asm.cdq
            asm.idiv(:ecx)
            asm.mov(:eax, :edx)
            asm.test(:edx, :edx)
            asm.je("rt_mod32_done")
            asm.xor(:edx, :ecx)
            asm.jns("rt_mod32_done")
            asm.add(:eax, :ecx)
            asm.label("rt_mod32_done")
            asm.ret

            # Shifts: a count outside 0 to 31 empties the number (Int32.shift_left), or leaves its sign for a
            # shift right (Int32.shift_right). The processor would use the count's low five bits instead.
            # One unsigned compare is enough: a negative count is a huge unsigned one.
            asm.label("rt_shl32")
            asm.cmp(:ecx, 32)
            asm.jb("rt_shl32_in_range")
            asm.xor(:eax, :eax)
            asm.ret
            asm.label("rt_shl32_in_range")
            asm.shl(:eax, :cl)
            asm.ret

            asm.label("rt_shr32")
            asm.cmp(:ecx, 32)
            asm.jb("rt_shr32_in_range")
            asm.sar(:eax, 31)
            asm.ret
            asm.label("rt_shr32_in_range")
            asm.sar(:eax, :cl)
            asm.ret
          end

          # rt_div_fix (Int32.div_fix): EAX divided by ECX, both numbers that hold a fraction of BL bits (0 to
          # 32), giving one that holds the same. The numerator is widened by those bits first, into EDX and
          # EAX, which is why this is not rt_div32: 3.0 over 1.5 with sixteen bits is 196608 widened to 48 bits
          # over 98304. The two are divided as numbers with no sign and the sign put back, which rounds toward
          # nought; an answer too big for 32 bits is the biggest or smallest number there is, where DIV would
          # stop the program. By nought gives 1, or -1 for a numerator below nought.
          def emit_fraction_divide(asm)
            asm.label("rt_div_fix")
            asm.test(:ecx, :ecx)
            asm.jne("rt_div_fix_by_something")
            asm.mov(:ecx, 1)
            asm.test(:eax, :eax)
            asm.jns("rt_div_fix_by_nought")
            asm.mov(:ecx, -1)
            asm.label("rt_div_fix_by_nought")
            asm.mov(:eax, :ecx)
            asm.ret
            asm.label("rt_div_fix_by_something")
            asm.mov(:esi, :eax)
            asm.xor(:esi, :ecx) # its top bit: whether the answer is below nought
            asm.test(:eax, :eax)
            asm.jns("rt_div_fix_numerator")
            asm.neg(:eax)
            asm.label("rt_div_fix_numerator")
            asm.test(:ecx, :ecx)
            asm.jns("rt_div_fix_divisor")
            asm.neg(:ecx)
            asm.label("rt_div_fix_divisor")
            asm.mov(:edi, :ecx)
            asm.mov(:cl, :bl)
            asm.xor(:edx, :edx)
            asm.cmp(:cl, 32)
            asm.jb("rt_div_fix_widen")
            asm.mov(:edx, :eax)
            asm.xor(:eax, :eax)
            asm.jmp("rt_div_fix_widened")
            asm.label("rt_div_fix_widen")
            asm.shld(:edx, :eax, :cl)
            asm.shl(:eax, :cl)
            asm.label("rt_div_fix_widened")
            asm.cmp(:edx, :edi)
            asm.jae("rt_div_fix_too_big") # the answer would not fit 32 bits even with no sign
            asm.div(:edi)
            asm.test(:esi, :esi)
            asm.js("rt_div_fix_below_nought")
            asm.cmp(:eax, 0x7FFF_FFFF)
            asm.jbe("rt_div_fix_done")
            asm.mov(:eax, 0x7FFF_FFFF)
            asm.label("rt_div_fix_done")
            asm.ret
            asm.label("rt_div_fix_below_nought")
            asm.cmp(:eax, -0x8000_0000)
            asm.jbe("rt_div_fix_smallest_held")
            asm.mov(:eax, -0x8000_0000)
            asm.label("rt_div_fix_smallest_held")
            asm.neg(:eax)
            asm.ret
            asm.label("rt_div_fix_too_big")
            asm.mov(:eax, 0x7FFF_FFFF)
            asm.test(:esi, :esi)
            asm.jns("rt_div_fix_done")
            asm.mov(:eax, -0x8000_0000)
            asm.ret
          end

          # A rectangle: x in EAX, y in ECX, width in EDX, height in EBX, the palette entry in SI. It is the
          # pixels of the interpreter's `x.upto(x + width - 1)` loop that are on the screen, so each far edge is
          # x + width (saturating, so a sum past 32 bits is the far end it would be on a number line, not a
          # wrapped one), each edge is held to +edges+, and a rectangle with no width or height left draws
          # nothing. The rows are then one REP STOSB each.
          def emit_rectangle_routine(asm, memory, width, edges)
            asm.label("rt_fill_rect")
            [[:edx, :eax, "x", edges.left, edges.right], [:ebx, :ecx, "y", edges.top, edges.bottom]].each do |far, near, axis, low, high|
              asm.add(far, near)
              asm.jno("rt_fill_rect_#{axis}_sum")
              asm.mov(far, 0x7FFF_FFFF)
              asm.test(near, near)
              asm.jns("rt_fill_rect_#{axis}_sum")
              asm.mov(far, -0x8000_0000)
              asm.label("rt_fill_rect_#{axis}_sum")
              asm.cmp(near, low)
              asm.jge("rt_fill_rect_#{axis}_near")
              asm.mov(near, low)
              asm.label("rt_fill_rect_#{axis}_near")
              asm.cmp(far, high)
              asm.jle("rt_fill_rect_#{axis}_far")
              asm.mov(far, high)
              asm.label("rt_fill_rect_#{axis}_far")
              asm.cmp(near, far)
              asm.jge("rt_fill_rect_done")
            end
            emit_mark_rows(asm, memory, :cx, :bx, "rt_fill_rect")
            asm.sub(:edx, :eax)
            asm.sub(:ebx, :ecx)
            return emit_rectangle_rows_wide(asm, memory, width) if asm.flat?

            if Rows.apart?(memory.screen)
              asm.mov(:ebp, :eax)
              Rows.emit_row_start(asm, memory, :ecx)
              asm.mov(:di, :bp)
            else
              asm.mov(:ebp, width)
              asm.imul(:ecx, :ebp)
              asm.add(:ecx, :eax)
              asm.mov(:di, :cx)
              asm.mov(:ax, :si)
            end
            asm.label("rt_fill_rect_row")
            asm.mov(:ax, :si) if Rows.apart?(memory.screen) # the next row's start changes AX
            asm.mov(:cx, :dx)
            asm.push(:di)
            asm.stos(8, rep: true)
            asm.pop(:di)
            Rows.emit_next_row(asm, memory.screen)
            asm.dec(:ebx)
            asm.jne("rt_fill_rect_row")
            asm.label("rt_fill_rect_done")
            asm.ret
          end

          # The rest of rt_fill_rect in 32-bit code: EAX and ECX the top left, EDX the width, EBX
          # the rows and SI the colour. No instruction of a row carries a prefix.
          def emit_rectangle_rows_wide(asm, memory, width)
            Rows.emit_picture_start(asm, memory)
            asm.mov(:ebp, width)
            asm.imul(:ecx, :ebp)
            asm.add(:ecx, :eax)
            asm.mov(:edi, :ecx)
            asm.mov(:ax, :si)
            asm.label("rt_fill_rect_row")
            asm.mov(:ecx, :edx)
            asm.push(:edi)
            asm.stos(8, rep: true, wide: true)
            asm.pop(:edi)
            asm.add(:edi, width)
            asm.dec(:ebx)
            asm.jne("rt_fill_rect_row")
            asm.label("rt_fill_rect_done")
            asm.ret
          end

          # ONE COLUMN OF A PICTURE, STRETCHED (rt_draw_column, Reference#exec_draw_column_at, whose stepping is
          # the rule): x in EAX, the top in ECX, the height it is stretched to in EDX, which column of the
          # picture in EBX (held to the picture's), the picture's place in the art segment in SI, and how many
          # pixels across the strip is in EDI. It walks down the screen: the row that many rows below the top
          # shows the picture's row `(rows * step) >> 16`, the step being the picture's height in 65536ths of
          # the height asked for, and that one pixel is written across the strip, or nothing where the picture
          # is see-through. Only the rows inside +edges+ are walked, so a wall far taller than the screen
          # costs what the screen's rows cost.
          #
          # The sums have no sign and fit 32 bits: a row counted from the top is less than the height, so its
          # product with the step is less than the picture's height times 65536.
          #
          # What it keeps is on the stack (SS), since DS is the art segment while it reads pixels: BP+0 the
          # step, +4 the rows so far times the step, +8 the pixels across that are inside the edges, +10 the
          # rows left, +12 the x of the first of those pixels, +14 the picture's width, +16 the top.
          def emit_column_routine(asm, memory, edges)
            frame = ->(offset, size) { X86.mem(:bp, offset, size: size) }
            asm.label("rt_draw_column")
            asm.cmp(:edx, 0)
            asm.jle("rt_draw_column_none")
            asm.push(:ds)
            asm.sub(:sp, 20)
            asm.mov(:bp, :sp)
            asm.mov(frame.call(16, 32), :ecx)
            # Across: from x to x and the strip's width, held to the edges.
            asm.add(:edi, :eax)
            asm.jno("rt_draw_column_right")
            asm.mov(:edi, 0x7FFF_FFFF)
            asm.label("rt_draw_column_right")
            asm.cmp(:eax, edges.left)
            asm.jge("rt_draw_column_left_held")
            asm.mov(:eax, edges.left)
            asm.label("rt_draw_column_left_held")
            asm.cmp(:edi, edges.right)
            asm.jle("rt_draw_column_right_held")
            asm.mov(:edi, edges.right)
            asm.label("rt_draw_column_right_held")
            asm.cmp(:eax, :edi)
            asm.jge("rt_draw_column_done")
            asm.sub(:edi, :eax)
            asm.mov(frame.call(12, 16), :ax)
            asm.mov(frame.call(8, 16), :di)
            # Down: from the top to the top and the height, held to the edges. ECX is then the first row drawn.
            asm.mov(:eax, :ecx)
            asm.add(:eax, :edx)
            asm.jno("rt_draw_column_bottom")
            asm.mov(:eax, 0x7FFF_FFFF)
            asm.label("rt_draw_column_bottom")
            asm.cmp(:eax, edges.bottom)
            asm.jle("rt_draw_column_bottom_held")
            asm.mov(:eax, edges.bottom)
            asm.label("rt_draw_column_bottom_held")
            asm.cmp(:ecx, edges.top)
            asm.jge("rt_draw_column_top_held")
            asm.mov(:ecx, edges.top)
            asm.label("rt_draw_column_top_held")
            asm.cmp(:ecx, :eax)
            asm.jge("rt_draw_column_done")
            emit_mark_rows(asm, memory, :cx, :ax, "rt_draw_column", seg: :ss)
            asm.sub(:eax, :ecx)
            asm.mov(frame.call(10, 16), :ax)
            asm.push(:ecx)
            # The picture: its width, the column held to it, and the step from its height.
            asm.mov_segment(:ax, :art)
            asm.mov(:ds, :ax)
            picture = asm.flat? ? :esi : :si
            asm.xor(:eax, :eax)
            asm.mov(:ax, X86.mem(picture, 0))
            asm.mov(frame.call(14, 16), :ax)
            asm.dec(:eax)
            asm.cmp(:ebx, 0)
            asm.jge("rt_draw_column_slice_low")
            asm.xor(:ebx, :ebx)
            asm.label("rt_draw_column_slice_low")
            asm.cmp(:ebx, :eax)
            asm.jle("rt_draw_column_slice_high")
            asm.mov(:ebx, :eax)
            asm.label("rt_draw_column_slice_high")
            asm.xor(:eax, :eax)
            asm.mov(:ax, X86.mem(picture, 2))
            asm.shl(:eax, 16)
            asm.mov(:ecx, :edx)
            asm.xor(:edx, :edx)
            asm.div(:ecx)
            asm.mov(frame.call(0, 32), :eax)
            asm.add(picture, 4)
            asm.add(picture, asm.flat? ? :ebx : :bx) # the column's pixel in the picture's first row
            asm.pop(:ecx)
            # How far below the top the first row drawn is, times the step.
            asm.mov(:eax, :ecx)
            asm.sub(:eax, frame.call(16, 32))
            asm.mul(frame.call(0, 32))
            asm.mov(frame.call(4, 32), :eax)
            if Rows.apart?(memory.screen)
              Rows.emit_row_start(asm, memory, :ecx)
              asm.mov(:di, frame.call(12, 16))
            else
              asm.mov(:eax, memory.screen.width)
              asm.imul(:ecx, :eax)
              asm.mov(:di, :cx)
              asm.add(:di, frame.call(12, 16))
            end
            asm.label("rt_draw_column_row")
            asm.mov(:eax, frame.call(4, 32))
            asm.shr(:eax, 16)
            emit_column_pixel_read(asm, frame.call(14, 16))
            asm.cmp(:al, TRANSPARENT)
            asm.je("rt_draw_column_row_drawn")
            asm.mov(:cx, frame.call(8, 16))
            asm.push(:di)
            asm.stos(8, rep: true)
            asm.pop(:di)
            asm.label("rt_draw_column_row_drawn")
            asm.mov(:eax, frame.call(0, 32))
            asm.add(frame.call(4, 32), :eax)
            Rows.emit_next_row(asm, memory.screen)
            asm.dec(frame.call(10, 16))
            asm.jne("rt_draw_column_row")
            asm.label("rt_draw_column_done")
            asm.add(:sp, 20)
            asm.pop(:ds)
            asm.label("rt_draw_column_none")
            asm.ret
          end

          # AL from the column's pixel of the picture's row EAX, the column's pixel in the first row
          # being at SI (ESI), and +width+ the picture's width. A 16-bit program's picture is inside
          # one segment, so its sum is a word; a 32-bit one's can be anywhere, so it is a double
          # word.
          def emit_column_pixel_read(asm, width)
            if asm.flat?
              asm.movzx(:ebx, width)
              asm.imul(:eax, :ebx)
              return asm.mov(:al, X86.mem(:esi, 0, index: :eax, size: 8))
            end

            asm.mul(width)
            asm.mov(:bx, :ax)
            asm.add(:bx, :si)
            asm.mov(:al, X86.mem(:bx, 0, size: 8))
          end

          # Where the numbers a blit keeps on the stack are: how many bytes of it, and the place of
          # the rows left to draw, and of each row's columns before those drawn, drawn, and after.
          BlitFrame = Data.define(:bytes, :rows, :skip, :run, :tail)

          # A PICTURE, drawn at x in EAX and y in ECX from the picture at offset SI (ESI in a 32-bit
          # program) of the art segment: its width and its height (a word each), then a byte for
          # each pixel, a row at a time, each a palette entry or TRANSPARENT. Each pixel is held to
          # +edges+ by itself (Reference#blit_image sets pixels one at a time, and `set_pixel`
          # leaves out one that is outside them), so a picture half outside shows its half, and a
          # row outside is passed over by the width of its pixels.
          #
          # The picture is in the art segment, or with +from_art+ false in the data segment (a patch of the
          # picture kept there, Regions). +name+ is the routine's, and with +marks+ it marks the rows it draws in as changed: the game's
          # own drawing does, and a sprite's, drawn into the picture shown and not the game's, does not
          # (Sprites marks its rows itself).
          #
          # The numbers it keeps are on the stack, which is in the data segment (SS), since DS is the art
          # segment while it reads pixels: BP+0 the x of the picture's left edge (the first column
          # drawn, once clipped), +4 the y of the row to draw, +8 the picture's width, then the rows
          # left, and what of each row is clipped off before the columns drawn, how many columns are
          # drawn and how many are clipped off after them (BlitFrame).
          #
          # The columns are clipped once, before the first row, so the loop over a row's pixels asks
          # nothing about the edges. It takes four pixels at a time (#emit_blit_pixels).
          #
          # A row, and above all a row's pixels, is where the time goes, so a 32-bit program names
          # them by whole registers and addresses: its pixels by ESI and EDI, counted in ECX, and
          # the numbers on the stack by EBP, each a 32-bit word.
          def emit_blit_routine(asm, memory, edges, name: "rt_blit", marks: true, from_art: true)
            flat = asm.flat?
            edges = wide_edges(edges) if flat
            stack, base, source, rows = flat ? %i[esp ebp esi edx] : %i[sp bp si dx]
            frame = ->(offset) { X86.mem(base, offset) }
            kept = flat ? BlitFrame.new(bytes: 28, rows: 12, skip: 16, run: 20, tail: 24)
                        : BlitFrame.new(bytes: 18, rows: 10, skip: 12, run: 14, tail: 16)
            width = memory.screen.width
            asm.label(name)
            asm.push(:ds)
            asm.sub(stack, kept.bytes)
            flat ? asm.movzx(:ebp, :sp) : asm.mov(:bp, :sp)
            asm.mov(frame.call(0), :eax)
            asm.mov(frame.call(4), :ecx)
            if from_art
              asm.mov_segment(:bx, :art)
              asm.mov(:ds, :bx)
            end
            asm.movzx(:esi, :si) if flat && !from_art # a patch's place is a word: the loops read by all of ESI
            # The picture's width and height, each a word.
            { 8 => 0, kept.rows => 2 }.each do |kept_at, offset|
              flat ? asm.movzx(rows, X86.mem(source, offset, size: 16)) : asm.mov(rows, X86.mem(source, offset))
              asm.mov(frame.call(kept_at), rows)
            end
            asm.add(source, 4)
            Rows.emit_picture_start(asm, memory) if flat # the rows below are reached from it
            # The rows it can draw in, marked once: its own, held to the edges, if any are left. DX
            # still holds the height (EDX, widened already, in a 32-bit program).
            asm.mov(:eax, frame.call(4))
            asm.movzx(:edx, :dx) unless flat
            asm.add(:edx, :eax)
            asm.cmp(:eax, edges.top)
            asm.jge("#{name}_top_held")
            asm.mov(:eax, edges.top)
            asm.label("#{name}_top_held")
            asm.cmp(:edx, edges.bottom)
            asm.jle("#{name}_bottom_held")
            asm.mov(:edx, edges.bottom)
            asm.label("#{name}_bottom_held")
            asm.cmp(:eax, :edx)
            asm.jge("#{name}_clip")
            emit_mark_rows(asm, memory, :ax, :dx, name, seg: :ss) if marks
            asm.label("#{name}_clip")
            emit_blit_columns_clipped(asm, edges, kept, name: name)
            asm.label("#{name}_row")
            asm.mov(rows, frame.call(kept.rows))
            asm.test(rows, rows)
            asm.je("#{name}_done")
            asm.dec(rows)
            asm.mov(frame.call(kept.rows), rows)
            asm.mov(:eax, frame.call(4))
            asm.mov(:edi, :eax)
            asm.inc(:eax)
            asm.mov(frame.call(4), :eax)
            asm.cmp(:edi, edges.top)
            asm.jl("#{name}_skip_row")
            asm.cmp(:edi, edges.bottom)
            asm.jl("#{name}_draw_row")
            asm.label("#{name}_skip_row")
            asm.add(source, frame.call(8))
            asm.jmp("#{name}_row")
            asm.label("#{name}_draw_row")
            asm.add(source, frame.call(kept.skip))
            if Rows.apart?(memory.screen) && !flat
              Rows.emit_row_start(asm, memory, :edi) # DI nought: the pixel is then at its x
            else
              asm.mov(:eax, width)
              asm.imul(:edi, :eax)
            end
            emit_blit_pixels(asm, kept, name)
            asm.add(source, frame.call(kept.tail))
            asm.jmp("#{name}_row")
            emit_blit_mixed_four(asm, name)
            asm.label("#{name}_done")
            asm.add(stack, kept.bytes)
            asm.pop(:ds)
            asm.ret
          end

          # Each row's columns as the edges cut them, kept for the rows to come: the first column
          # drawn in place of the picture's x, how many of the row's pixels are before it, how many
          # are drawn and how many are after. An x as far as a number reaches is off the screen, and
          # its right edge either passes what a number holds, which is left of the screen, or is
          # still right of it. Changes EAX, EBX and ECX, and keeps EDX.
          def emit_blit_columns_clipped(asm, edges, kept, name:)
            flat = asm.flat?
            base = flat ? :ebp : :bp
            frame = ->(offset) { X86.mem(base, offset) }
            ax, cx = flat ? %i[eax ecx] : %i[ax cx]
            load_width = ->(to) { flat ? asm.mov(to, frame.call(8)) : asm.movzx(to, X86.mem(base, 8, size: 16)) }
            asm.mov(:ebx, frame.call(0))
            asm.mov(:eax, :ebx)
            asm.cmp(:eax, edges.left)
            asm.jge("#{name}_clip_left")
            asm.mov(:eax, edges.left)
            asm.label("#{name}_clip_left")
            load_width.call(:ecx)
            asm.add(:ecx, :ebx)
            asm.cmp(:ecx, edges.right)
            asm.jle("#{name}_clip_right")
            asm.mov(:ecx, edges.right)
            asm.label("#{name}_clip_right")
            asm.cmp(:ecx, :eax)
            asm.jle("#{name}_clip_away")
            asm.sub(:ecx, :eax) # the columns drawn
            asm.jmp("#{name}_clip_known")
            asm.label("#{name}_clip_away")
            asm.mov(:eax, :ebx)
            asm.xor(:ecx, :ecx)
            asm.label("#{name}_clip_known")
            asm.mov(frame.call(0), :eax)
            asm.sub(:eax, :ebx) # the columns before them
            asm.mov(frame.call(kept.skip), ax)
            asm.mov(frame.call(kept.run), cx)
            asm.add(:ecx, :eax)
            load_width.call(:eax)
            asm.sub(:eax, :ecx) # and the ones after them
            asm.mov(frame.call(kept.tail), ax)
          end

          # A row's columns from DS:SI to the picture, with ES:DI at the row's start (ESI and EDI in
          # a 32-bit program). Four pixels are read as one word, and stored as one where none of its
          # bytes is the see-through one: a byte of 255 is a byte of nought in the word turned over,
          # and a word holds one where taking one from each byte borrows into a top bit that was not
          # set (Anderson, "Bit Twiddling Hacks"). The pixels left over, up to three, go one at a
          # time. Changes EAX, EBX, ECX and EDX.
          def emit_blit_pixels(asm, kept, name)
            flat = asm.flat?
            base, count, over, target = flat ? %i[ebp ecx ebx edi] : %i[bp cx bx di]
            frame = ->(offset) { X86.mem(base, offset) }
            asm.add(target, frame.call(0))
            asm.mov(count, frame.call(kept.run))
            asm.mov(over, count)
            asm.and(over, 3)
            asm.shr(count, 2)
            asm.je("#{name}_one_left")
            asm.label("#{name}_pixel")
            asm.lods(32, wide: flat)
            asm.mov(:edx, :eax)
            asm.not(:edx)
            asm.sub(:edx, 0x0101_0101)
            asm.and(:edx, :eax)
            asm.and(:edx, 0x8080_8080)
            asm.jne("#{name}_mixed")
            asm.stos(32, wide: flat)
            asm.label("#{name}_next")
            asm.dec(count)
            asm.jne("#{name}_pixel")
            asm.label("#{name}_one_left")
            asm.test(over, over)
            asm.je("#{name}_row_done")
            asm.label("#{name}_one")
            asm.lods(8, wide: flat)
            asm.cmp(:al, TRANSPARENT)
            asm.je("#{name}_one_clear")
            asm.mov(X86.mem(target, 0, seg: :es, size: 8), :al)
            asm.label("#{name}_one_clear")
            asm.inc(target)
            asm.dec(over)
            asm.jne("#{name}_one")
            asm.label("#{name}_row_done")
          end

          # Four pixels in EAX with a see-through one among them: nothing where all four are, and
          # otherwise each of the others stored. Back to the loop of fours.
          def emit_blit_mixed_four(asm, name)
            target = asm.flat? ? :edi : :di
            asm.label("#{name}_mixed")
            asm.cmp(:eax, -1)
            asm.je("#{name}_mixed_done")
            4.times do |i|
              asm.cmp(:al, TRANSPARENT)
              asm.je("#{name}_mixed_#{i}")
              asm.mov(X86.mem(target, i, seg: :es, size: 8), :al)
              asm.label("#{name}_mixed_#{i}")
              asm.shr(:eax, 8) if i < 3
            end
            asm.label("#{name}_mixed_done")
            asm.add(target, 4)
            asm.jmp("#{name}_next")
          end

          # +edges+ as 32-bit code names them: an area's are numbers in memory, reached by a whole
          # address.
          def wide_edges(edges)
            edges.with(**edges.to_h.transform_values { |edge| edge.is_a?(X86::Mem) ? edge.with(wide: true) : edge })
          end

          # Drawing in the game's picture, with ES at its segment. For a picture with a selector for
          # each row, each of these leaves ES at a row of it (Rows).
          def emit_drawing_routines(asm, memory, edges)
            width = memory.screen.width

            # A pixel: x in EAX, y in ECX, the palette entry in DL. One outside the edges is left out
            # (Framebuffer#set_pixel).
            asm.label("rt_pixel")
            asm.cmp(:eax, edges.left)
            asm.jl("rt_pixel_done")
            asm.cmp(:eax, edges.right)
            asm.jge("rt_pixel_done")
            asm.cmp(:ecx, edges.top)
            asm.jl("rt_pixel_done")
            asm.cmp(:ecx, edges.bottom)
            asm.jge("rt_pixel_done")
            asm.mov(:bx, :cx)
            asm.inc(:bx)
            emit_mark_rows(asm, memory, :cx, :bx, "rt_pixel")
            if Rows.apart?(memory.screen)
              asm.mov(:ebx, :eax)
              Rows.emit_row_start(asm, memory, :ecx)
              asm.mov(:di, :bx)
            else
              asm.mov(:ebx, width)
              asm.imul(:ecx, :ebx)
              asm.add(:ecx, :eax)
              asm.mov(:di, :cx)
            end
            asm.mov(:al, :dl)
            asm.stos(8)
            asm.label("rt_pixel_done")
            asm.ret

            emit_rectangle_routine(asm, memory, width, edges)

            # The whole screen one colour: EAX is four pixels' worth of the palette entry. For a game that
            # holds no drawing to an area: one that does clears as a rectangle (Lowering#emit_clear_screen).
            asm.label("rt_clear_screen")
            emit_mark_every_row(asm, memory)
            Rows.emit_fill_picture(asm, memory, "rt_clear_screen")
            asm.ret
          end
        end
      end
    end
  end
end
