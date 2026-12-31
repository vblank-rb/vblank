# frozen_string_literal: true

require_relative "gba/asm" # the ARM instructions themselves, which everything below emits
require_relative "gba/sprite" # what the build worked out about one sprite, for the draw to read
require_relative "gba/pose_cutter" # how a sprite's picture is cut into the rectangles the console draws
require_relative "gba/sprite_pictures" # one sprite's pictures, and the sets of them sprites share
require_relative "gba/object_art" # where the sprites' pictures go in sprite memory
require_relative "gba/grouped_pictures" # ...and what bringing each set's groups up takes
require_relative "gba/sprite_layout" # ...and one attempt at fitting them all into it
require_relative "gba/pose_sends" # ...and a pool's poses, sent the first time one is shown
require_relative "gba/placed_fade" # a fade that sits at a place in the stack, and the twins holding it off
require_relative "gba/pixelation" # which backgrounds are drawn in blocks when the game pixelates
require_relative "gba/stretched_columns" # the pictures a stretched column draws, and where each holds pixels
require_relative "gba/address_register" # what the address register still holds, as code goes past
require_relative "gba/number_table" # a routine's big numbers, read from a table beside it
require_relative "gba/emit"
require_relative "gba/attribution"
require_relative "gba/lowering"
require_relative "gba/memory"
require_relative "gba/loop_form" # which shape a repeat gets; the cost model asks it too
require_relative "gba/bend_form" # ...and which way a row-by-row bend is lowered, likewise
require_relative "gba/statements"
require_relative "gba/shown_sort"
require_relative "gba/lists"
require_relative "gba/functions"
require_relative "gba/blob_upload" # copying data out of the cartridge into video memory
require_relative "gba/screen_effects" # the camera, fades and tints: the whole picture, not what is in it
require_relative "gba/sprite_repeats" # which sprites are one sprite written out several times
require_relative "gba/sprite_drawing" # writing the rows of the console's sprite table
require_relative "gba/picture_group_copying" # ...and bringing a set of picture groups' groups up between frames
require_relative "gba/map_streaming" # a map bigger than the grid, brought into view a strip at a time
require_relative "gba/held_tiles" # a held background's cell changes, written together between frames
require_relative "gba/background_drawing" # putting background layers up, and changing them as the game runs
require_relative "gba/framebuffer"
require_relative "gba/scene_entry"
require_relative "gba/glyph_rows_stamp" # one letter of a font held in a table, a row of bits at a time
require_relative "gba/drawing"
require_relative "gba/blit_routines" # One copy routine that every `blit` calls
require_relative "gba/quick_memory_plan" # what goes in the quick memory, worked out from plain numbers
require_relative "gba/top_of_quick_memory" # what the build holds back at its top: the stack, the divide routines
require_relative "gba/interrupt_copies" # which code run from an interrupt can copy, so the game's copies are held
require_relative "gba/scene_quick_memory" # each scene its own share of the quick memory, swapped as it takes over
require_relative "gba/routine_pieces" # a routine too big for the quick memory, cut into pieces that fit
require_relative "gba/placement"
require_relative "gba/buffered"
require_relative "gba/faces" # a face of a place filled with its picture, on the tear-free screen
require_relative "gba/face_fog_shades" # ...and the shade of fog each takes, for a check
require_relative "gba/sound_registers"
require_relative "gba/main_volume" # the main volume a game names, as SOUNDCNT's three settings
require_relative "gba/effect_strikes" # sound effects on a timer, written to the chip as each tick comes
require_relative "gba/sound_requests" # what a game asks of its sound program, until it is picked up
require_relative "gba/own_sounds"     # the game's own sounds, held to the end of the pass
require_relative "gba/driver_timer"   # the clock of a sound program that wakes on a driver's timer
require_relative "gba/driver_line_clock" # ...and that clock where the game holds every timer
require_relative "gba/driver_blank_clock" # ...and where every wake falls on a blank, the blank's
require_relative "gba/sound_clock"      # what the driver did on the console's clock, read back from the emulator
require_relative "gba/wake_moments"     # each wake of the driver held to that clock
require_relative "gba/audio"
require_relative "gba/divide"
require_relative "gba/expressions"
require_relative "gba/primitives"
require_relative "gba/collision"
require_relative "gba/timers"
require_relative "gba/frame_boundary_calls" # A bend or tick calling a routine the game is inside
require_relative "gba/frames" # how many frames a pass of the game loop really took
require_relative "gba/pass_bookkeeping" # how the run stands, in a cartridge built to be checked
require_relative "gba/fault_stops" # where the game stops on a push onto a full list
require_relative "gba/clock_chip" # the cartridge's clock chip, read once a pass
require_relative "gba/rumble" # the cartridge's rumble motor, run a frame at a time
require_relative "gba/raster"
require_relative "gba/mixer"
require_relative "gba/save_chips"
require_relative "gba/save"
require_relative "gba/roomy"         # which collections go in the other, roomier memory
require_relative "gba/insisted_lists" # the lists marked `fast: true`, and their refusal
require_relative "gba/tile_vram"     # where the scenery's pictures and maps go, so they cannot collide
require_relative "gba/background_tiles" # ...and what those pictures are, each stored once
require_relative "gba/palette_banks" # sixteen colours to a picture, and the picture stored half the size
require_relative "gba/border_sprites" # a smaller screen shown in the middle of this one, with a border round it
require_relative "gba/palette_tint"
require_relative "gba/palette_shadow" # a copy of the colour memory, sent in the gap, so a late walk cannot tear
require_relative "gba/flip_registers"  # effect registers kept for a tear-free screen's page flip
require_relative "gba/layer_blend"
require_relative "gba/bios_compress"
require_relative "gba/screen_layout" # where every background and sprite goes, worked out before any code
require_relative "gba/headless_run"  # an Advance cartridge played and read back
require_relative "gba/checked_run"   # ...and held to the interpreter

module VBlank
  module IR
    module Backends
      # Lowers an IR program to a Game Boy Advance ROM.
      #
      # This is the GBA backend: it walks the IR tree and emits ARM7TDMI machine
      # code — the CPU the GBA runs — targeting the console's actual hardware: its
      # memory map (IWRAM for variables, VRAM for the screen), its memory-mapped
      # I/O registers (the display-control register, the DMA registers, the key
      # register), and its cartridge layout. The output is a ROM that boots on a
      # GBA (or an emulator); it would mean nothing to any other ARM device.
      #
      # How the "two passes" work. Emitting jumps is the hard part: a branch to a
      # block further down the program can't know its target address until that
      # block has been emitted (a *forward reference*). Rather than compute jump
      # distances by hand, we do it in two passes:
      #
      #   1. Walk the tree once, emitting real machine code into a buffer. Every
      #      point a jump might target gets a named *label* recorded at its byte
      #      position, and every jump is written as a 4-byte placeholder that
      #      remembers which label it wants.
      #   2. Resolve: now that every label's position is known, rewrite each
      #      placeholder as a real branch to its label.
      #
      # This works cleanly because only branches depend on addresses, and a branch
      # is always 4 bytes no matter how far it jumps — so emitting the placeholder
      # never changes any later position. Everything else (loading a number,
      # writing a pixel) has a fixed, value-determined size we emit immediately.
      #
      # Register conventions (no allocator yet — that's a later refinement). Between
      # statements the only live state lives in memory (variables in IWRAM, pixels
      # in VRAM); registers are all scratch, so each statement is free to reuse
      # them:
      #   * r0  — the value / expression accumulator
      #   * r1  — a temporary, and the address register for I/O writes
      #   * r2, r3 — scratch for computing a pixel's VRAM address at run time
      #   * r12 — where the VARIABLES' base waits between two variable accesses
      #   * r9  — where a COLLECTION's base waits between two touches of it
      #   * the CPU stack holds intermediate values inside a nested expression
      #
      # The last two are the exception to "registers are all scratch": each holds an
      # address across the statements between two accesses, for as long as nothing could
      # have written it. What may be believed about them is decided in one place, by
      # {AddressRegister}; being wrong does not fail, it sends a load somewhere else.
      # They are two registers rather than one because a collection and a variable are
      # touched alternately all through a pool walk, and sharing one would leave each
      # evicting the other every time.
      class GBA
        include VBlank::Console::Hardware
        include Placement
        include SceneQuickMemory

        # Raised when a program cannot be made into an Advance cartridge, said to the author in
        # plain words.
        class LoweringError < VBlank::BuildError; end

        # The variables grew into the collections in the quick memory: +bytes+ more than there
        # was room for. The measuring pass gives that room back by moving collections out
        # (Placement#measure_routines); a game sees it only when none is left to move.
        class QuickMemoryOverrun < LoweringError
          attr_reader :bytes

          def initialize(message, bytes:)
            super(message)
            @bytes = bytes
          end
        end

        # The sprites' colours do not fit the console's table however they are arranged. A
        # LoweringError like any other to the author; told apart so that when a layout giving
        # every list a group of its own fails this way, one that lends groups is tried (see
        # ScreenLayout#lay_out_object_colors).
        class SpriteColorsOverflow < LoweringError; end

        # A routine the author insisted on did not fit in the quick memory beside the rest — the
        # one refusal the build can still answer, by giving each scene a share of its own (see
        # SceneQuickMemory), before it lets the author see it.
        class QuickMemoryFull < LoweringError
          include WorkMemoryFull
        end

        # What the build keeps in the roomy memory did not fit.
        class RoomyMemoryFull < LoweringError
          include WorkMemoryFull
        end

        # The sprites' pictures do not fit the console's sprite memory. It carries the map of
        # where every scene's sprites were put on the last try (Diagnostics::VideoMemory::Area),
        # so the scene that does not fit can be read, and not only one that does.
        class SpriteMemoryFull < LoweringError
          attr_reader :sprite_memory

          def initialize(message, sprite_memory:)
            super(message)
            @sprite_memory = sprite_memory
          end
        end

        # Friendly screen-mode names → the display-control register value. Only
        # the direct-color bitmap mode is lowered here; other modes are their own
        # work. (This mirrors the DSL's names.)
        SCREEN_MODES = {
          bitmap: MODE_3 | BG2_ENABLE, # direct-color framebuffer
          tiled:  MODE_0 | BG0_ENABLE, # one regular tiled background layer
        }.freeze

        # Double-buffered (Mode 4) hardware layout. Mode 4 gives the program two
        # full screens — "pages" — in video memory, 0xA000 bytes apart. One is shown
        # on the TV while the program draws into the other, then a flip swaps them at
        # a frame boundary; because the TV never reads a half-drawn page, the picture
        # can't tear. DISPCNT bit 4 selects which page is shown.
        PAGE0 = VRAM_START            # The first framebuffer page (0x06000000)
        PAGE1 = VRAM_START + 0xA000   # The second (0x0600A000)
        PAGE_PAIR_SUM = PAGE0 + PAGE1 # Flip trick: the other page is (this sum − current)
        DISPCNT_FRAME_SELECT = 0x0010 # The DISPCNT bit that chooses which page shows

        # A reserved data-blob name for the color table Mode 4 uploads, and the two
        # hidden variables that track the double-buffer state at run time: the live
        # DISPCNT value (so a flip toggles a single bit) and the address of the page
        # currently being drawn into.
        PALETTE_BLOB = :__palette
        # What a picture's palette-number form is filed under, beside its colors. Where each
        # of its columns holds pixels is filed beside them too — see StretchedColumns.
        INDEXED_SUFFIX = "__indexed"
        # ...and the same palette numbers column by column, for a stretched column to walk (see
        # Framebuffer#column_blob).
        COLUMNS_SUFFIX = "__columns"
        DISPCNT_STATE = :__dispcnt
        BACKBUF = :__backbuf

        # When scenes use different screen modes, the framework switches the
        # hardware as each scene takes over. A hidden variable holds which mode is
        # live, so a scene only touches the display registers when the mode actually
        # changes (a transition), not every frame. Direct = single-buffered Mode 3,
        # Buffered = double-buffered Mode 4, Tiled = tile backgrounds + hardware
        # sprites (Mode 0), Affine = the rotate/scale background layer (Mode 2).
        MODE_STATE = :__mode
        MODE_DIRECT = 0
        MODE_BUFFERED = 1
        MODE_TILED = 2
        MODE_AFFINE = 3
        # Which of those each resolved screen mode (IR::Modes) keeps in MODE_STATE.
        MODE_MARKERS = { direct: MODE_DIRECT, buffered: MODE_BUFFERED, tiled: MODE_TILED, affine: MODE_AFFINE }.freeze

        # This backend's mapping of the shared button vocabulary (IR::Buttons) to
        # hardware: each name → its bit in the key register. The key register is
        # active-low, so a 0 bit means the button is down.
        BUTTON_BIT = {
          a: KEY_A, b: KEY_B, select: KEY_SELECT, start: KEY_START,
          right: KEY_RIGHT, left: KEY_LEFT, up: KEY_UP, down: KEY_DOWN,
          r: KEY_R, l: KEY_L,
        }.freeze

        # Hidden variables for edge-detected input, each a set of buttons stored active-high
        # (a 1 bit means the button). The screen's interrupt reads the pad on every frame it
        # shows: KEYS_SEEN is what was down at the last one, and KEYS_COLLECTED gathers every
        # button that went down since the game last looked. Each pass of the game takes the
        # collection into KEYS_PRESSED and starts it again, and `pressed` tests that — so a tap
        # shorter than a slow pass is still a press, and every check within a pass agrees.
        KEYS_SEEN = :__keys_seen
        KEYS_COLLECTED = :__keys_collected
        KEYS_PRESSED = :__keys_pressed
        KEY_MASK = 0x3FF # The ten button bits

        # The kinds that reach save memory, any one of which means the cartridge has a save
        # chip and has to carry the marker that tells an emulator so.
        SAVE_KINDS = %i[save_memory save_init save_write save_read save_sum save_erase save_load_list save_store_list].freeze

        ACC = 0   # Accumulator register
        TMP = 1   # Temporary / I/O address register
        ADDR = 12 # Variable address scratch
        LIST_ADDR = 9 # Where a collection's own base waits between two touches of it
        STACK = 13 # The stack pointer, for the rare value with nowhere else to wait

        # What this backend decided about an asset, as against what the asset is (that is
        # IR::Assets, shared with every backend). These are facts about the cartridge and
        # the console, so they mean nothing anywhere else and belong here.

        # A table, once packed into the cartridge: how many elements, how wide each is, and
        # whether the count is a power of two — which decides whether an out-of-range index
        # is wrapped (one instruction) or clamped against both ends.
        TableLayout = Data.define(:count, :elem_bytes, :signed, :pow2)

        # Two more scratch registers, live only inside one arithmetic expression and
        # never across a statement. A 64-bit multiply needs both of them, because its
        # answer does not fit in one register.
        SPARE = 2 # Somewhere to keep a value while the accumulator is busy
        HIGH = 3  # The top half of a 64-bit product

        # How many bits of fraction the walk down a stretched column keeps. The step is a
        # picture row per screen row and is almost never whole — a wall twice as tall as its
        # picture advances half a row at a time — so it is kept in 65536ths and added, because
        # adding is one instruction and dividing is a subroutine. Both screens walk a column
        # this way, which is what makes them land every pixel in the same place.
        COLUMN_FIXED = 16

        # The registers a stretched column works in, shared by both screens' lowerings so there
        # is one story about them. r4 the screen column, r5 the screen row, r6 how many rows are
        # left, r8 where we are in the picture, r9 how far that moves per screen row, r10 the
        # picture's column. The tear-free screen needs one more, r11, for the address of the
        # 16-bit unit the current row writes into. Before a stretch's rows are settled, r8 and
        # r11 are free on both screens, and hold the ends of the stretch being worked out (see
        # Framebuffer#emit_exact_stretch_ends).
        COLUMN_X = 4
        COLUMN_Y = 5
        COLUMN_ROWS = 6
        COLUMN_POS = 8
        COLUMN_STEP = 9
        COLUMN_SRC = 10
        COLUMN_DEST = 11
        # ...and r7 for where the picture's column holds pixels, when it ships that (see
        # StretchedColumns). The walk goes round once per stretch of them.
        COLUMN_RUNS = 7

        # Interrupt-driven frame timing. `wait_vblank` asks the BIOS to sleep the CPU
        # until the next VBlank rather than busy-poll the scanline counter — the BIOS
        # routine VBlankIntrWait (software-interrupt number 5). It only returns once a
        # VBlank interrupt has fired, which needs the interrupts set up at boot and a
        # small handler that acknowledges each one (see #emit_irq_setup / #emit_irq_handler).
        SWI_VBLANK_INTR_WAIT = 0x05
        IRQ_HANDLER_LABEL = :__irq_vblank # The interrupt routine, addressed by the vector

        # Comparison operator → the ARM condition that is true for it and the
        # condition under which it is false (used to skip setting the result to 1).
        COMPARISONS = Ractor.make_shareable({
          :>  => %i[gt le], :<  => %i[lt ge],
          :>= => %i[ge lt], :<= => %i[le gt],
          :== => %i[eq ne], :!= => %i[ne eq],
        })

        # The same of the two numbers read unsigned (Expressions#emit_branch_on_unsigned_compare).
        UNSIGNED_COMPARISONS = Ractor.make_shareable({ :> => %i[hi ls], :< => %i[lo hs], :>= => %i[hs lo], :<= => %i[ls hi] })

        attr_reader :lowering

        # What each node of the program turned into, once #lower has run. See {Attribution}.
        attr_reader :attribution

        # How many bytes of code the lowering has emitted so far. Public for the watcher in
        # tools/emitted_attribution.rb, which measures each statement by it.
        def code_size = @emit.pos

        # Each func's byte span in @code (for dump_func) — lives on @functions.
        def func_ranges = @functions.func_ranges

        # The part of a routine's span that is its number table, by routine name.
        def number_tables = @functions.number_tables

        # The routines this build made for its scenes, each with the scene it works for: the
        # one writing each scene's moving sprites, and the one telling the display how
        # see-through a layer is (see LayerBlend#amount_routines). Read by the placement,
        # which weighs them like routines somebody wrote and gives each its scene's `fast:`.
        # It keeps its own copy, read off the measuring pass, as Placement#scene_routines —
        # a different name because Placement is part of this class.
        def routines_for_scenes
          (@scene_sprites || []).to_h { |group| [SpriteDrawing.sprites_routine(group.scene), group.scene] }
                                .merge(@layer_blend.amount_routines)
                                .merge(scene_loop_routines)
        end

        # The routines that are the frame's own work, written once and called, by name: the ones
        # that bring a big map's view along (see #prepare_map_view_routines), the light's rows
        # (Raster::LIGHT_ROWS_ROUTINE) and the ones a `blit` calls (BlitRoutines). Read by the
        # placement, which keeps them beside the frame's own routine; its copy, read off the
        # measuring pass, is Placement#routines_placed_with_frame.
        def frame_helper_routines
          own = (@map_view_routines || []) + @blit_routines.routine_names
          @raster.light_rows_routine? ? own + [Raster::LIGHT_ROWS_ROUTINE] : own
        end

        # Where every background and sprite went, once #lower has planned it. The measuring pass
        # hands its plan back to the build it measured for (see Placement#measure_routines).
        def screen_layout = @screen

        # The emitted machine code / the label table / where each embedded blob landed
        # — read straight from @emit, which is where they actually live (see {Emit}).
        def code = @emit.code
        def labels = @emit.labels
        def data_positions = @emit.data_positions
        def palette_entries = @palette_tint.palette_entries
        # A test reads a voice's/the mix buffers' state back (see {Mixer}).
        def bitmaps = @bitmaps
        def blob_codecs = @blob_codecs
        # The game has written its sprite table and ends the gap's writes (SpriteDrawing, through
        # `placement: self`). Nothing for a game whose mix does not wait for them (see
        # #mix_waits_for_gap?).
        # The colour memory's copy at a wait (see PaletteShadow).
        def emit_palette_pass_ended
          turns_pages = @modes.any_buffered?
          @palette_shadow.emit_pass_ended(turns_pages: turns_pages) do
            @background_drawing.emit_held_layers_on
          end
        end

        def emit_palette_pass_begun = @palette_shadow.emit_pass_begun

        def emit_gap_writes_ended = (@mixer.emit_gap_writes_ended if mix_waits_for_gap?)
        # Where the game loop starts (see Frames#emit_reset_frame_mark), and only where the
        # screen's interrupt counts frames at all. The buttons start here too: a tap made while
        # the game was setting up, with the screen still off, is not one the game should act on.
        def emit_start_counting_frames
          emit_loop_begun
          return unless @uses_vblank

          @frames.emit_reset_frame_mark
          @expressions.emit_forget_presses if @uses_pressed
        end

        def emit_loop_begun = @audio.emit_loop_begun

        def mix_buf0 = @mixer.mix_buf0
        def mix_buf1 = @mixer.mix_buf1
        def voice_base = @mixer.voice_base
        def voice_table = @mixer.voice_table(@audio.instrument_names)
        def drop_table = @mixer.drop_table

        # Where the cartridge counts the sprites that found no lent group of colours, and whose
        # the lists are (Cartridge::BuildRecord::ColorsShort); nil for a game that lends none.
        # Each wearer is named as the game reads it: a sprite by the name it was declared with
        # (Program#sprite_readings, matched by where it keeps its place), a pool's thing by the
        # name the build made for it, which says its pool.
        def colors_short_record(program)
          lending = @screen.lending or return nil

          declared = (program.sprite_readings || []).grep(IR::SpriteReading).to_h { |reading| [reading.x, reading.name] }
          objects = @screen.picture.objects.to_h { |node| [node.name, node] }
          wearers = lending.wearers.transform_values do |names|
            names.map { |name| declared.fetch(objects[name]&.x&.then { |x| x.kind == :var_ref && x.name }, name) }.uniq
          end
          VBlank::Cartridge::BuildRecord::ColorsShort.new(
            count_at: var_addresses[SpriteDrawing::LENT_COLORS_MISSED],
            list_at: var_addresses[SpriteDrawing::LENT_COLORS_MISSED_LIST], wearers: wearers,
          )
        end

        # +fast_cartridge+ picks the cartridge timing this ROM asks for at boot. True
        # (the default) is the quick timing every real cartridge handles; false leaves
        # the console's cautious power-on timing alone, which is the escape hatch for a
        # cartridge that can't keep up (see #emit_waitcnt_setup).
        # +fast_code+ decides whether the build works out for itself which routines are
        # worth keeping in the console's quick memory (see {Placement}). True is the
        # default; false leaves every routine in the cartridge unless the author asked for
        # one by name with `func :thing, fast: true`.
        # +progress+ is what this pass says it is doing while it does it. Most of a build's
        # time is spent in here, so it names its own phases; the default says nothing.
        # +stack_room+ is the bytes the game asked for its stack, or nil for the build to decide
        # (see {TopOfQuickMemory}).
        #
        # +checked+ builds a cartridge that keeps how its run stands where a reader of it looks
        # (Runtime::Frame, PassBookkeeping), and stops on a list read past its end as the interpreter
        # does, for a run checked against the interpreter. A cartridge for a player is built without.
        def initialize(fast_cartridge: true, fast_code: true, progress: Messages::Progress.silent,
                       routine_profile: nil, stack_room: nil, checked: false)
          @made_with = { fast_cartridge: fast_cartridge, fast_code: fast_code, progress: progress,
                         routine_profile: routine_profile, stack_room: stack_room, checked: checked }
          @checked = checked
          @fast_cartridge = fast_cartridge
          @fast_code = fast_code
          @stack_room = stack_room
          @progress = progress
          # What a previous run of this game was measured to spend its frames on, when there is
          # such a measurement. It decides what goes in the quick memory; without it the choice
          # is made from the shape of the program instead (see Placement#ranked_by_frame_cost).
          @routine_profile = routine_profile
          @fast_funcs = Set.new  # routines that run from the quick memory
          @emitting_hot = false  # are we emitting into the block that gets copied there?
          @hot_base = nil        # where that block lands, once every variable has a home
          @hot_bytes = 0
          @emit = Emit.new       # the code buffer + two-pass label/fixup machinery
          # The IWRAM allocator. Its far end is set when the program is known, below what the
          # build holds back at the top for the stack and the divide routines (see #lower and
          # {TopOfQuickMemory}).
          @memory = Memory.new(start: IWRAM_START, ceiling: IWRAM_START + IWRAM_SIZE,
                               roomy: EWRAM_START, roomy_ceiling: EWRAM_START + EWRAM_SIZE)
          @primitives = Primitives.new(emitter: @emit, memory: @memory)
          @primitives.claim_first_address_for_fill_scratch # before anything else names a variable
          @palette_shadow = PaletteShadow.new(emitter: @emit, primitives: @primitives)
          @primitives.palette_shadow = @palette_shadow
          @primitives.flip_registers = FlipRegisters.new(emitter: @emit, primitives: @primitives)
          @divide = Divide.new(emitter: @emit, memory: @memory, primitives: @primitives)
          @frames = Frames.new(emitter: @emit, primitives: @primitives)
          @bookkeeping = (PassBookkeeping.new(emitter: @emit, primitives: @primitives, memory: @memory) if checked)
          @fault_stops = FaultStops.new(emitter: @emit, memory: @memory, bookkeeping: @bookkeeping, placement: self)
          @clock_chip = ClockChip.new(emitter: @emit, primitives: @primitives, placement: self)
          # The kind-keyed dispatch that replaces eval_value's case. Every statement in the
          # program goes through it, which also makes it the one place that can say how far
          # this pass has got — and the one place that can count what each part of the
          # program turned into.
          @attribution = Attribution.new(@emit)
          @lowering = Lowering.new(progress: progress, emitter: @emit, attribution: @attribution)
          @clock_chip.lowering = @lowering
          @rumble = Rumble.new(emitter: @emit, primitives: @primitives, lowering: @lowering)
          @save = Save.new(emitter: @emit, primitives: @primitives, lowering: @lowering, memory: @memory,
                           placement: self)
          @defined_sounds = {}   # name -> musical params (from define_sound)
          @songs = {}            # name -> :song node (from song)
          @blob_codecs = {}      # name -> :lz77/:rle/:none (how a VRAM blob was packed, if at all)
          @blob_raw_bytes = {}   # name -> its size before packing (for the build's savings line)
          @bitmaps = {}          # name -> { width:, height: } (a blob that has a shape)
          @tables = {}           # name -> { count:, elem_bytes:, signed:, pow2: } (a ROM lookup table)
          @screen = nil          # ScreenLayout: where every background and sprite goes — built in #lower
          @stretched_columns = nil # the pictures a stretched column draws — built in #lower, from the program
          @timers = Timers.new(emitter: @emit) # named timer -> which hardware timer(s) back it
          @collision = Collision.new(emitter: @emit, primitives: @primitives, lowering: @lowering,
                                     bitmaps: @bitmaps)
          @expressions = Expressions.new(emitter: @emit, primitives: @primitives, lowering: @lowering,
                                         divide: @divide, tables: @tables)
          @lists = Lists.new(memory: @memory, primitives: @primitives, emitter: @emit, lowering: @lowering,
                             placement: self, bookkeeping: @bookkeeping)
          @primitives.lists = @lists # a collection's counters go where it went
          @expressions.lists = @lists # a slot written in the program is one load, as a variable is
          @lists.expressions = @expressions # a draw order's sort branches on whether each thing shows
          @lists.fault_stops = @fault_stops # a push onto a full list stops the game
          # `placement: self` — Placement is not its own object yet (see its class
          # comment); its methods live directly on this instance, so handing self in is
          # what makes the dependency an explicit constructor argument instead of a bare
          # cross-file call. `drawing: self` below is the same shape, for the same
          # reason, until @drawing itself exists a few lines down — GBA forwards to it
          # once it does, so the call resolves fine the first time anything actually
          # emits (see the private forwarders).
          # Where each timer's on_tick body landed inside the interrupt dispatcher, filled in
          # as that routine is emitted (see #emit_irq_handler).
          @timer_handlers = {}
          @functions = Functions.new(emitter: @emit, lowering: @lowering, placement: self)
          @functions.fault_stops = @fault_stops # a routine's stops are written after it
          @statements = Statements.new(emitter: @emit, primitives: @primitives, lowering: @lowering,
                                       expressions: @expressions, placement: self, functions: @functions)
          @statements.fault_stops = @fault_stops # a full pool's stop, written out of line
          @framebuffer = Framebuffer.new(emitter: @emit, primitives: @primitives, lowering: @lowering,
                                         divide: @divide)
          @raster = Raster.new(emitter: @emit, primitives: @primitives, memory: @memory,
                               lowering: @lowering, framebuffer: @framebuffer, frames: @frames)
          @boundary_calls = FrameBoundaryCalls.new(emitter: @emit, primitives: @primitives, lowering: @lowering,
                                                   functions: @functions)
          @mixer = Mixer.new(emitter: @emit, memory: @memory, timers: @timers, primitives: @primitives)
          @audio = Audio.new(emitter: @emit, primitives: @primitives, lowering: @lowering, mixer: @mixer,
                             memory: @memory, sounds: @defined_sounds, songs: @songs,
                             frames: @frames, expressions: @expressions, raster: @raster, placement: self,
                             clock_chip: @clock_chip, mix_waits_for_gap: -> { mix_waits_for_gap? },
                             bookkeeping: @bookkeeping, boundary_calls: @boundary_calls,
                             uses_pressed: -> { @uses_pressed }, any_buffered: -> { @modes.any_buffered? },
                             holds_frame_count: -> { @holds_frame_count },
                             # an EEPROM's last block of the pass is written back before the console sleeps
                             end_of_pass: -> { @save.emit_chip_end_of_pass if @uses_save })
          @palette_tint = PaletteTint.new(emitter: @emit, primitives: @primitives, lowering: @lowering,
                                          raster: @raster)
          @layer_blend = LayerBlend.new(emitter: @emit, lowering: @lowering, primitives: @primitives,
                                        raster: @raster)
          @buffered = Buffered.new(emitter: @emit, primitives: @primitives, lowering: @lowering,
                                   framebuffer: @framebuffer, placement: self)
          @faces = Faces.new(emitter: @emit, primitives: @primitives, lowering: @lowering, divide: @divide,
                             framebuffer: @framebuffer,
                             pictures: lambda { |name|
                               [@bitmaps.fetch(name), @indexed_bitmaps[name]]
                             })
          @uploads = BlobUpload.new(emitter: @emit, primitives: @primitives,
                                    codecs: @blob_codecs, raw_bytes: @blob_raw_bytes)
          @effects = ScreenEffects.new(emitter: @emit, primitives: @primitives, lowering: @lowering,
                                       palette_tint: @palette_tint, layer_blend: @layer_blend)
          @sprite_drawing = SpriteDrawing.new(emitter: @emit, primitives: @primitives, lowering: @lowering,
                                              divide: @divide, framebuffer: @framebuffer,
                                              palette_tint: @palette_tint, uploads: @uploads,
                                              placement: self, raster: @raster)
          @background_drawing = BackgroundDrawing.new(emitter: @emit, primitives: @primitives, lowering: @lowering,
                                                      divide: @divide, raster: @raster,
                                                      palette_tint: @palette_tint, uploads: @uploads, lists: @lists,
                                                      placement: self, memory: @memory)
          @drawing = Drawing.new(emitter: @emit, primitives: @primitives, lowering: @lowering,
                                 divide: @divide, framebuffer: @framebuffer, raster: @raster,
                                 palette_tint: @palette_tint, layer_blend: @layer_blend, effects: @effects,
                                 buffered: @buffered,
                                 uploads: @uploads, sprite_drawing: @sprite_drawing,
                                 background_drawing: @background_drawing, lists: @lists,
                                 placement: self, frames: @frames)
          @blit_routines = BlitRoutines.new(emitter: @emit, primitives: @primitives, lowering: @lowering,
                                            framebuffer: @framebuffer, placement: self, functions: @functions,
                                            buffered: @buffered)
          @drawing.blit_routines = @blit_routines
          @audio.drawing = @drawing
          @palette_tint.uploads = @uploads
          @palette_tint.effects = @effects
          @palette_tint.scene_entry = @drawing.scene_entry
          @layer_blend.effects = @effects
          @picture_group_copying = PictureGroupCopying.new(emitter: @emit, primitives: @primitives, lowering: @lowering,
                                                           scene_entry: @drawing.scene_entry)
          @sprite_drawing.picture_group_copying = @picture_group_copying
          @sprite_drawing.scene_entry = @drawing.scene_entry
          @sprite_drawing.background_drawing = @background_drawing
          @statements.scene_entry = @drawing.scene_entry
          @functions.drawing = @drawing
          @drawing.picture_group_copying = @picture_group_copying
          # Every kind's writer, registered once in one place — see {Lowering}. A declaration is
          # collected during the definitions pass, earlier in #lower, and emits nothing where it is
          # written: every kind that is one (see Nodes.of_role) emits nothing here. So do a row bend and
          # a timer handler, armed from the definitions pass, and a light's shade worked out there. So
          # does loading a group of tables: the cartridge holds every table in reach the whole time.
          @lowering.values_written_by(@expressions, Expressions::VALUE_KINDS)
          @lowering.values_written_by(@collision, Collision::VALUE_KINDS)
          @lowering.values_written_by(@lists, Lists::VALUE_KINDS)
          @lowering.values_written_by(@save, Save::VALUE_KINDS)
          @lowering.values_written_by(@timers, Timers::VALUE_KINDS)
          @lowering.values_written_by(@clock_chip, ClockChip::VALUE_KINDS)
          @lowering.statements_written_by(Lowering::NothingEmitted,
                                          IR::Nodes.of_role(:declaration) + %i[scroll_rows shade_outside on_timer load_table_group])
          @lowering.statements_written_by(@rumble, Rumble::STATEMENT_KINDS)
          @lowering.statements_written_by(self, STATEMENT_KINDS)
          @lowering.statements_written_by(@statements, Statements::STATEMENT_KINDS)
          @lowering.statements_written_by(@save, Save::STATEMENT_KINDS)
          @lowering.statements_written_by(@lists, Lists::STATEMENT_KINDS)
          @lowering.statements_written_by(@functions, Functions::STATEMENT_KINDS)
          @lowering.statements_written_by(@audio, Audio::STATEMENT_KINDS)
          @lowering.statements_written_by(@drawing, Drawing::STATEMENT_KINDS)
          @lowering.keeps_off_tiles = @drawing
          @lowering.statements_written_by(@faces, Faces::STATEMENT_KINDS)
          @lowering.statements_written_by(@background_drawing, BackgroundDrawing::STATEMENT_KINDS)
          @lowering.statements_written_by(@raster, Raster::STATEMENT_KINDS)
          @lowering.statements_written_by(@effects, ScreenEffects::STATEMENT_KINDS)
          @lowering.statements_written_by(@layer_blend, LayerBlend::STATEMENT_KINDS)
          @lowering.statements_written_by(@sprite_drawing, SpriteDrawing::STATEMENT_KINDS)
          @lowering.statements_written_by(@picture_group_copying, PictureGroupCopying::STATEMENT_KINDS)
          @lowering.statements_written_by(@timers, Timers::STATEMENT_KINDS)
          @lowering.statements_written_by(@mixer, Mixer::STATEMENT_KINDS)
          @lowering.statements_written_by(@clock_chip, ClockChip::STATEMENT_KINDS)
          @layer_stack = []      # the layers the program declared, backmost first
          @uses_pressed = false  # whether the program reads edge-detected input
          @palette = nil         # the color table, built once when any scene is buffered
          @indexed_bitmaps = {}  # name -> the number meaning see-through, for pictures drawn indexed
          @modes = nil           # IR::Modes: which screen mode each scene resolves to
          @tiled = false         # does the program use tile mode (screen :tiled)?
          @has_objects = false   # does the program declare any composited objects (sprites)?
        end

        # Every blob laid down after the code (Cartridge::BuildRecord#data_assets). A blob that was
        # packed is told by its packed size; the unpacked size is what the build remembered.
        def data_assets
          @emit.data_blobs.map do |name, bytes|
            codec = @blob_codecs.fetch(name, :none)
            VBlank::Cartridge::BuildRecord::DataAsset.new(
              name: name, at: VBlank::Cartridge::ROM::ENTRY_OFFSET + @emit.data_positions.fetch(name), size: bytes.bytesize,
              codec: codec, unpacked_size: codec == :none ? bytes.bytesize : @blob_raw_bytes.fetch(name)
            )
          end
        end

        # A summary of the asset packing this build did (see BiosCompress::Report),
        # tallied from the blobs that packed and how small they got. Valid after
        # #lower. When nothing packed, the report's `any?` is false and there is no
        # savings line to show.
        def compression_report
          packed = @blob_codecs.select { |_name, codec| codec != :none }
          BiosCompress::Report.new(
            count: packed.size,
            raw_bytes: packed.sum { |name, _codec| @blob_raw_bytes[name] },
            packed_bytes: packed.sum { |name, _codec| @emit.data_blobs[name].bytesize },
            schemes: packed.values.uniq.sort,
          )
        end

        # A copy of +program+ in which each read of the frames since power-on reads the copy the
        # wait takes (Frames#emit_hold_count), so the number stands still through a pass, and each
        # read by the light a copy of its own (Frames::LIGHT_COUNT). The copy of the program is
        # marked written as +program+ is, or nothing asked of it would be cached (Node#cached).
        private def program_reading_held_count(program)
          held = program.copy
          in_light = held.walk.select { |node| node.kind == :shade_outside }.flat_map { |light| light.walk.to_a }.to_set.compare_by_identity
          reads = held.walk.select { |node| node.kind == :var_ref && node.name == IR::Frames::COUNT }
          reads.each do |read|
            next if read.parent.replace_operand(read, IR::Build.var_ref(in_light.include?(read) ? Frames::LIGHT_COUNT : Frames::HELD))

            raise LoweringError, "a read of the frames since power-on is where the build cannot change it"
          end
          program.written? ? held.mark_written! : held
        end

        # Which lists the program SHIFTS. Those are rings — a head that moves and a mask that
        # wraps it — where every other list is a plain row of slots, and the two are reached
        # differently (see Lists#emit_slot_address). A class method because the cost model asks
        # the same question to price a read: asked here, not restated there.
        def self.shifted_lists(program)
          program.walk.filter_map { |n| n.name if n.kind == :list_drop && n.from == :front }.to_set
        end

        # Whether the program asks anywhere whether a button has just gone DOWN. That one
        # question is what makes the frame boundary latch the buttons — this frame's become
        # last frame's, the console's are read afresh — so a program that never asks it pays
        # nothing for it and one that asks twenty times pays for it once. A class method for
        # the reason above: the cost model asks the same question to price a frame's boundary.
        def self.reads_button_edges?(program)
          program.walk.any? { |node| node.kind == :pressed }
        end

        # Everything this build worked out about the program it just lowered, in one piece,
        # for the cartridge to carry (see {VBlank::Cartridge::BuildRecord}). Valid after #lower —
        # every part of it is a decision the lowering made. Handing it over whole is what
        # lets a ROM be assembled in one call instead of being filled in field by field
        # afterwards.
        def build_record(program)
          VBlank::Cartridge::BuildRecord.new(source_program: program, placement: iwram_report,
                                   var_addresses: var_addresses, loop_shapes: loop_shapes,
                                   runtime: @bookkeeping ? @bookkeeping.places(var_addresses) : @fault_stops.places,
                                   data_assets: data_assets,
                                   func_spans: func_ranges.dup, number_tables: number_tables.dup,
                                   statement_spans: @attribution.statement_spans.dup,
                                   palette_entries: palette_entries,
                                   column_stretches: @stretched_columns&.to_h || {},
                                   compression: compression_report,
                                   emitted: @attribution.emitted,
                                   routines: routine_addresses,
                                   timer_handlers: timer_handler_addresses,
                                   sound_clock_places: sound_clock_addresses,
                                   video_copies: video_copy_addresses, late_pages: late_page_addresses,
                                   gap_ends: gap_end_addresses,
                                   pass_waits: pass_wait_addresses,
                                   unkept_variables: (@functions.unkept_variables | @lists.unkept_variables).to_a,
                                   lists: @lists.list_places,
                                   voices: voice_table,
                                   sound_drops: drop_table,
                                   sound_player: @audio.sound_player_record(var_addresses),
                                   colors_short: colors_short_record(program),
                                   video_memory: @screen.video_memory_report,
                                   roomy_memory: roomy_memory_report,
                                   sprite_slots: @screen.sprite_slots,
                                   sprite_offsets: @screen.sprite_offsets,
                                   sprite_pictures: @screen.shown_picture_names,
                                   sprite_pose_choices: @screen.sprite_pose_choices,
                                   streamed_sprite_pose_vars: streamed_sprite_pose_vars,
                                   sprite_runs: sprite_runs,
                                   sprite_turns: @screen.sprite_turns { |name| var_addresses[name] },
                                   held_sprites: @held_sprites &&
                                     VBlank::Cartridge::BuildRecord::HeldSprites.new(
                                       came_from: @held_sprites.came_from,
                                       left_out_at: var_addresses[SpriteDrawing::LEFT_OUT],
                                     ),
                                   scene_sets: scene_sets_record,
                                   missed_routine_parts: missed_routine_parts,
                                   routine_statements: routine_statements,
                                   build_options: { fast_cartridge: @fast_cartridge, fast_code: @fast_code,
                                                    stack_room: @stack_room })
        end

        # The runs of the sprite table drawn in an order the program works out, given the way a
        # reader of the finished cartridge needs them (see BuildRecord#sprite_runs).
        def sprite_runs
          (@draw_runs || []).map do |run|
            homes = @emit.data_blobs.fetch(run.table).unpack("C*").each_slice(2).map do |offset, pieces|
              [run.first_slot + offset, pieces]
            end
            VBlank::Cartridge::BuildRecord::SpriteRun.new(order: run.order, homes: homes)
          end
        end

        # Where a kept-to-one-frame sprite records which pose it is showing: the address of the
        # variable the cartridge writes as it copies a frame into the sprite's room. Keyed by
        # the place in the console's table, the same as ScreenLayout#sprite_offsets, and a slot in here is
        # what marks that the offsets for that slot are counted by pose rather than looked up by
        # what the row holds. Empty for a game whose sprites all keep every picture they can show.
        def streamed_sprite_pose_vars
          @screen.each_built_sprite.each_with_object({}) do |(_node, sprite), where|
            next unless sprite.frames

            address = @primitives.var_addr(sprite.resident_frame_var)
            sprite.pieces.times { |piece| where[sprite.slot + piece] = address }
          end
        end

        # Room in the roomy memory for +bytes+ of a record the sprite drawing keeps, which +what+
        # names; or the friendly error, when it is full.
        # The colour memory's copy goes in the roomy memory (see PaletteShadow).
        def use_palette_shadow
          @palette_shadow.use_at(alloc_sprite_record!(PaletteShadow::BYTES, "say what the colours are"))
        end

        def alloc_sprite_record!(bytes, what)
          @memory.alloc_roomy(bytes, Memory::Purpose.framework("what the sprite drawing keeps (#{what})")) or
            raise RoomyMemoryFull, "The console's roomy memory is full. So there is no room for the #{bytes} " \
                                   "bytes that say #{what}. To fix this, make an Array or a list smaller."
        end

        # What went in the other memory, and how much of it is left.
        #
        # The console has 256K of it, eight times the quick memory and about six times the
        # wait on a read, and it used to hold nothing but the audio mixer's two buffers.
        # What is worth reporting is what the framework put there without being asked —
        # because a collection landing there is a decision nobody wrote, and the only way
        # to see it is to be told.
        def roomy_memory_report
          placed = @lists.roomy_lists
          return nil if placed.empty? && @memory.roomy_used.zero?

          Roomy::Usage.new(used: @memory.roomy_used, free: @memory.roomy_free,
                           collections: placed, touches: @routine_profile&.touches_in_one_frame&.slice(*placed.keys))
        end

        # The collections this pass put in the quick memory that the framework may still move,
        # with the room each holds there. Read off the throwaway measuring pass.
        def movable_quick_lists = @lists.movable_quick_lists

        # The variables named inside the routines +names+ and nowhere else, read off the
        # throwaway measuring pass. What is written before the first routine runs once, at power-on.
        def variables_named_only_by(names)
          spans = names.filter_map { |name| @functions.func_ranges[name] }
          boot_end = @functions.func_ranges.values.map(&:begin).min || 0
          @primitives.variables_named_only_in(spans, boot_end: boot_end)
        end

        # The routines the pass emitted, by name.
        def routine_names = @functions.func_ranges.keys

        # What the roomy memory has left, in bytes.
        def roomy_free_bytes = @memory.roomy_free

        # The lists this pass kept beside the variables, and where. Read off the throwaway
        # measuring pass, whose layout the real build repeats.
        def near_list_places = @lists.near_list_places

        # How many bytes a slot of each list is, by name.
        def list_widths = @lists.list_widths

        # Where each routine ended up, as the span of addresses it really occupies while the
        # console runs. This is what turns a profile's raw addresses back into the author's own
        # names, and nothing can recover it from the finished bytes afterwards.
        #
        # A routine lives in one of two places and the answer differs for each. One left in the
        # cartridge runs where it was written, so its address is the cartridge's own base plus
        # the header we put in front of the code plus its offset among the other routines. One
        # the build kept in the console's quick memory was copied there at boot and runs from a
        # different address entirely — {Placement#fast_func_address} is the one that knows,
        # since it is the same answer a call to that routine had to be given.
        #
        # Either way the size is its span in the emitted code, because the copy is a copy.
        # Where each timer's handler starts, as a real runtime address, and the rate its
        # program asked for. What reads it counts how many times that one instruction ran and
        # holds it against the rate — see {TickRate}.
        #
        # The offsets were kept while the dispatcher was emitted (#emit_irq_handler); the base
        # is that routine's own runtime address, which already accounts for the build having
        # possibly copied it into the console's quick memory.
        def timer_handler_addresses
          irq = routine_addresses[Placement::IRQ_ROUTINE] or return {}

          @timer_handlers.to_h { |name, info| [name, { hz: info[:hz], at: irq.begin + info[:at] }] }
        end

        # Where the code at byte +offset+ of what was emitted runs from: in its routine where that
        # is one kept in the quick memory, and in the cartridge otherwise.
        def address_of_code(offset)
          name, span = func_ranges.find { |_, range| range.cover?(offset) }
          return ROM_START + VBlank::Cartridge::ROM::ENTRY_OFFSET + offset unless span

          runtime_base(name, span) + (offset - span.begin)
        end

        # Where the processor reaches each place the sound driver's clock is checked by
        # (Emit#mark), by name, as the address the console runs it from. Most sit inside the
        # interrupt routine, so each is its offset in that routine added to where the routine
        # runs, which already accounts for its being copied into the quick memory. A place in the
        # game's own code (the handlers that wait) is found by the routine that holds it.
        def sound_clock_addresses
          irq = routine_addresses[Placement::IRQ_ROUTINE]
          return nil unless irq && @audio.driver

          start = func_ranges.fetch(Placement::IRQ_ROUTINE).begin
          in_interrupt = func_ranges.fetch(Placement::IRQ_ROUTINE)
          marks = @emit.marks.transform_values do |offsets|
            offsets.map { |offset| in_interrupt.cover?(offset) ? irq.begin + (offset - start) : address_of_code(offset) }
          end
          VBlank::Cartridge::BuildRecord::SoundClockPlaces.new(marks: marks, enters: irq.begin, raise_kind: @audio.driver.raise_kind)
        end

        # Where each run-time copy into video memory starts, as the address the console really
        # runs it from, with what it is and how many bytes it moves (see Emit::VideoCopy). The
        # instruction's position in the emitted code is turned into an address the way a
        # routine's is: by the routine it sits in, which may have been copied into the quick
        # memory, or else where the cartridge holds it. One in a scene's own routine runs from
        # either, so it is given at both, the second saying which set has to be in (see
        # SceneQuickMemory).
        def video_copy_addresses
          @emit.video_copies.flat_map do |copy|
            runtime_sites(copy.at).map { |site| { source: copy.source, bytes: copy.bytes, **site } }
          end
        end

        # Where each page shown at once although it was late is shown from, the same way (see
        # Drawing#emit_skip_wait_for_late_page): the instruction there runs once for each, and
        # +tears+ marks whether it shows the page part way down the picture.
        def late_page_addresses
          @emit.late_pages_shown.flat_map do |shown|
            runtime_sites(shown.at).map { |site| { tears: shown.tears, **site } }
          end
        end

        # Where the gap after a game loop's wait ends, the same way (see Emit#note_gap_end): the
        # first instruction after it, which a pass reaches once.
        def gap_end_addresses
          @emit.gap_ends.flat_map { |at| runtime_sites(at) }
        end

        # Where the processor reaches each place a pass of the game ends at (Emit#note_pass_wait),
        # as the console runs them. +scene_set+ says whether one of them is in a routine that takes
        # turns in the quick memory with others (SceneQuickMemory), where one address is more than
        # one routine's and watching it would count the wrong instructions.
        def pass_wait_addresses
          sites = @emit.pass_waits.transform_values { |places| places.flat_map { |at| runtime_sites(at) } }
          VBlank::Cartridge::BuildRecord::PassWaits.new(**sites.transform_values { |found| found.map { |site| site[:at] } },
                                                        scene_set: sites.values.flatten.any? { |site| site.key?(:set) })
        end

        # The address an instruction at +at+ in the emitted code runs from: by the routine it sits
        # in, or else where the cartridge holds it — and, for one in a scene's own routine, also
        # where that routine runs while its set is in, with the set's number.
        def runtime_sites(at)
          name, span = @functions.func_ranges.find { |_, range| range.cover?(at) }
          address = span ? runtime_base(name, span) + (at - span.begin) : ROM_START + VBlank::Cartridge::ROM::ENTRY_OFFSET + at
          set = name && set_holding(name)
          return [{ at: address }] unless set

          [{ at: address }, { at: swapped_address(name) + (at - span.begin), set: set }]
        end

        # Where each statement of a routine that missed the quick memory is, by the routine: the
        # line of the game that wrote it and the addresses its code runs at, from the cartridge.
        # A measured run adds up the time inside each, to say which part of such a routine is
        # worth making a `func` of (see Diagnostics::SplitHints). Only the routines that missed:
        # the others are already as fast as they will be.
        def missed_routine_parts
          missed = (@passed_over || []).map(&:name).select { |name| region_of(name) == :cartridge }
          missed.to_h do |name|
            span = @functions.func_ranges[name]
            base = span && (runtime_base(name, span) - span.begin)
            [name, statements_within(span).map { |part| { source: part.source, at: (base + part.from)...(base + part.to) } }]
          end.reject { |_, parts| parts.empty? }
        end

        # Where each statement of every routine is, by the routine: the line of the game that wrote
        # it and the bytes its code takes, counted from the routine's first instruction. A measured
        # run adds up the time inside each, to say which lines of a routine its time went to (see
        # Diagnostics::RoutineLines). Counted from the routine's start rather than given as
        # addresses, because a routine runs from one of several places — the cartridge, the quick
        # memory, or the room a scene's own routines take turns at — and which one is known only
        # once the run is over. Nothing of this is in the cartridge: the build knows it already.
        def routine_statements
          @functions.func_ranges.each_with_object({}) do |(name, span), all|
            parts = statements_within(span)
            all[name] = parts.map { |part| { source: part.source, within: (part.from - span.begin)...(part.to - span.begin) } } unless parts.empty?
          end
        end

        # The statements lowered inside +span+ of the emitted code; none for no span.
        def statements_within(span)
          span ? @attribution.statements_within(span) : []
        end

        def routine_addresses
          written = @functions.func_ranges.to_h do |name, span|
            base = runtime_base(name, span)
            [name, base...(base + span.size)]
          end
          # The two that are copied into the quick memory go on last: they are also emitted in
          # the cartridge, so the generic pass above finds them there, and it is the copy that
          # actually runs.
          written.merge(lowered_routine_addresses)
                 .merge(@divide.divide_routine_addresses)
                 .merge(@faces.fill_face_routine_addresses)
                 .merge(@mixer.mix_routine_addresses)
                 .merge(setting_up_addresses)
        end

        # The setting up, and the loops in it that fill a list, as routines a profile can name.
        # Neither is a routine: the setting up is everything the console runs from power-on to the
        # top of the game loop, and runs once. But it can be most of the first frame, and a game
        # that declares more grows it until the first picture is a whole picture late, so a profile
        # of the first frames has to say whose it is rather than "code with no routine".
        #
        # A loop in the setting up that pushes into a list is named after the list, since it costs
        # in proportion to the list's capacity and the author can see that number. Each sits inside
        # the setting up's own span, and a profile gives an address to the narrowest span that
        # holds it. Always in the cartridge: none of it runs twice, so none of it is moved.
        def setting_up_addresses
          base = ROM_START + VBlank::Cartridge::ROM::ENTRY_OFFSET
          (@setting_up_spans || {}).transform_values { |span| (base + span.begin)...(base + span.end) }
        end

        # The program's own top level: what it sets up, then its game loop. Where each part of the
        # setting up lands is remembered for #setting_up_addresses. A loop is named after the
        # first list it pushes into, wherever in its body; a second loop filling the same list
        # keeps no span of its own, and counts as setting up.
        def emit_top_level(program)
          @setting_up_spans = {}
          setting_up = true
          program.children.each do |stmt|
            if setting_up && stmt.kind == :loop
              @setting_up_spans[Placement::SETUP_ROUTINE] = 0...@emit.pos
              setting_up = false
            end
            start = @emit.pos
            @lowering.in_mode(@modes.mode_of_statement(stmt)) do
              setting_up ? @drawing.emitting_setup { @lowering.statement(stmt) } : @lowering.statement(stmt)
            end
            push = setting_up && stmt.kind == :repeat && stmt.walk.find { |node| node.kind == :list_push }
            @setting_up_spans[VBlank::Messages::MadeNames.make(:setup_fill, list: push.name)] ||= start...@emit.pos if push
          end
          @setting_up_spans[Placement::SETUP_ROUTINE] ||= 0...@emit.pos
        end

        # A program that runs off its end is over, as after a `halt`: without one, the processor
        # goes on into the routines written after it and can come round to run the end of the game
        # again. A `loop` or a `halt` among the program's own statements never lets the program get
        # that far.
        def emit_halt_at_end(program)
          return if program.children.any? { |stmt| %i[loop halt].include?(stmt.kind) }

          emit_halt(program)
        end

        # Where one routine's first instruction really is. The moved block is copied whole and
        # in order, so a routine's place inside it is its place in the emitted code — which
        # func_ranges already gives, and which the routines nobody wrote have as much as the
        # ones somebody did. (Placement#fast_func_address answers the same question from the
        # label table, and cannot be used here: the routine the console interrupts into is
        # labelled for the vector that points at it rather than as a func.)
        def runtime_base(name, span)
          hot_start = @emit.labels[Placement::HOT_START]
          return hot_base + (span.begin - hot_start) if hot_base && hot_start && fast_funcs.include?(name)

          ROM_START + VBlank::Cartridge::ROM::ENTRY_OFFSET + span.begin
        end

        # Routines the lowering makes, which an author never wrote and cannot be found in
        # func_ranges — the shared glyph walker each font gets so that a run-time digit is
        # called rather than emitted again at every call site, and its tear-free twin.
        #
        # They are real work and can be a large part of a frame: measured on
        # examples/breakout.rb, whose HUD draws numbers, a fifth of the frame is in one of
        # these. Unnamed it reads as code nothing can account for, which is the least useful
        # thing a profile can say.
        #
        # Found by the convention the divide routine already used — a routine brackets itself
        # with a start label and the same name with _end — so a new one is picked up by
        # bracketing it, with nothing to add here.
        def lowered_routine_addresses
          @emit.labels.filter_map do |name, start|
            finish = @emit.labels[DerivedNames.routine_end(name)] or next
            next if @functions.func_ranges.key?(name) # a routine somebody wrote, already placed

            base = ROM_START + VBlank::Cartridge::ROM::ENTRY_OFFSET
            [name, (base + start)...(base + finish)]
          end.to_h
        end

        # Lower a program to finished GBA machine code: run the emit pass and
        # resolve the jumps, then return the raw code bytes. Packaging them into a
        # cartridge — header, entry branch, checksum, padding — is ROM.assemble's
        # job; this method knows only how to compile the IR, not how a ROM is laid
        # out.
        # +fast_funcs+ forces the placement decision instead of working it out. Only the
        # throwaway measuring pass inside {Placement}#choose_fast_funcs passes it, so that
        # pass cannot set off another one. +variables_first+ is that pass's too: variables
        # to give addresses to before the program names any, nearest the base first (see
        # {Placement}#variables_kept_routines_want_nearer). +lists_to_roomy+ is that pass's as
        # well: collections the plan gave the quick memory's room away from (see
        # {Placement}#choose_fast_funcs). +variables_to_roomy+ is too: variables nothing a frame
        # runs names, the plan gave the quick memory's room away from (see
        # {Placement}#cold_variables_freeing). +scene_blocks+ is too: whether the game loop's blocks
        # for one scene are made that scene's routines (see SceneQuickMemory#prepare_scene_loop_work).
        # +screen+ is the screen's layout when another pass already planned it for this program.
        def lower(program, fast_funcs: nil, variables_first: [], lists_to_roomy: Set.new, variables_to_roomy: Set.new,
                  scene_blocks: false, screen: nil)
          Backends.refuse_start_file_on_cartridge!(program, Console::ADVANCE, LoweringError)

          @planned_screen = screen
          plan_top_of_quick_memory(program)
          Faces.words.each { |name| @primitives.var_addr(name) } if @top.fill_face_at
          @variables_to_roomy = variables_to_roomy
          @primitives.roomy_variables = variables_to_roomy
          variables_first.each { |name| @primitives.var_addr(name) }
          @lists_to_roomy = lists_to_roomy
          @scene_blocks = scene_blocks
          @fast_funcs = fast_funcs || choose_fast_funcs(program)
          cut = lowered_program(program) # with its biggest routines cut, where the choosing cut them
          # A piece is one call deeper than the statement it was, so the stack is sized again for
          # the program lowered, as each measuring pass sized it.
          plan_top_of_quick_memory(cut) unless cut.equal?(program)
          program = cut
          @holds_frame_count = IR::Frames.counts_from_power_on?(program)
          program = program_reading_held_count(program) if @holds_frame_count
          @primitives.interrupts_copy = InterruptCopies.any?(program)
          allocate_where_words # where each scene's own routines are, side by side, before any other variable
          # The throwaway measuring pass keeps the phase its caller named, since from the
          # outside it is that phase — it is not lowering the program, it is finding out how
          # big the routines come out.
          # A build lowered again (the rescue below) is still in that phase, so it is named once.
          @progress.step("Compiling") if fast_funcs.nil? && lists_to_roomy.empty?
          # Nothing counted so far belongs to this pass. A backend lowered twice reports what
          # it emitted the second time, not the two runs added together.
          @attribution.reset
          # Which pictures a stretched column reads, which decides whether a see-through one
          # still needs its pixels in the cartridge. Wanted before the assets are registered.
          @stretched_columns = StretchedColumns.new(program, emitter: @emit)
          @framebuffer.stretched_columns = @stretched_columns
          @framebuffer.pixel_size = program.described_console.pixel_size
          @statements.unread_indexes = LoopForm.unread_indexes(program)
          @statements.lists = @lists
          @statements.program = program
          # Only a program that divides by something it works out as it runs carries the divide
          # routines, and every other division is settled at build time; the layout above kept
          # their places for the ones it needs.
          @divide.reserve_divide_routine(at: @top.divide_at) if @top.divide_at
          @divide.reserve_divide_fix_routine(at: @top.divide_fix_at) if @top.divide_fix_at
          @faces.reserve_fill_face_routine(at: @top.fill_face_at)
          # Must come before the definitions: what they read of the program asks each scene's screen mode.
          resolve_modes(program)
          collect_definitions(program)
          register_frame_routine(program) # the game loop's body counts as a routine once it moves
          @mixer.prepare_direct_sound(program) # embed the program's samples as ROM data
          @audio.prepare_music(program) # number its tunes, and keep the mixer voices they play on
          # ...and the mix looks for the sound effects' strikes between its voices, before it is sized
          @mixer.between_voices { @audio.strikes.emit_alarm_polled if @audio.striking? } if @audio.effects_on_timer?
          @uses_vblank = program.walk.any? { |node| node.kind == :wait_vblank }
          @lowering.gap_ends = IR::Frames.gap_ends(program) # where a measured run reads how late each gap ended
          @clock_chip.prepare(program) # whether anything reads the clock
          @rumble.prepare(program, clock_used: @clock_chip.used?) # whether anything runs the motor
          @clock_chip.motor_shared = @rumble.shares_port? # ...and shares the clock's port
          @fault_stops.prepare(program) # whether anything can stop on a full list
          @mixer.prepare_mixer(program) # the software mixer's rate, buffers, voice slots, timer
          @audio.register_audio_blobs # every tune as one score — after the mixer's rate, which sets each note's step
          refuse_samples_without_vblank!
          register_timers(program) # assign each named timer its hardware timer index(es)
          # ...and a spare one for the sound effects' strikes, in a game whose effects are on a timer
          @audio.prepare_effect_strikes(timers: @timers, line_free: -> { !mixes_at_first_line? })
          @audio.prepare_driver_clock(timers: @timers, mixes: -> { mixes_at_first_line? },
                                      splits_blank: -> { splits_blank_round_wake? })
          @audio.prepare_own_sounds(program, blanks: @uses_vblank)
          @audio.prepare_sleep_publishing(program)
          @boundary_calls.prepare(program) # Which handlers wait, and what bends and ticks save
          prepare_pixel_masks(program) # solid-pixel tables for any per-pixel collision test
          # `screen :rotozoom` is tile hardware too — a different pair of layers (BG2/BG3,
          # rotate/scale rather than plain scroll) from `screen :tiled`'s four, but it
          # needs the same shared palette/character-block upload and background lowering,
          # so it counts here alongside :tiled.
          @tiled = Modes.draws_with_tiles?(program)
          # Where every background and sprite goes, and the cartridge data that records it.
          #
          # Planned once a build. The plan is worked out from the program's pictures and screens
          # alone, so it comes out the same however many times the routines are measured and
          # whichever of them go to the quick memory. It is also most of the build's work on
          # pictures, so the measuring passes and the build itself all read the first one's.
          @screen = @planned_screen ||= ScreenLayout.plan(program, bitmaps: @bitmaps, modes: @modes)
          @emit.data_blobs.merge!(@screen.blobs)
          @blob_codecs.merge!(@screen.codecs)
          @layer_blend.screen = @screen # built here, not at construction — see LayerBlend's class comment
          @raster.register_row_bends(program) # which layers bend row by row (armed at boot, run per line)
          @raster.prepare_row_bends(program, layers: @screen.hardware_layers, scene_entry: @drawing.scene_entry,
                                             scene_scenery: @screen.picture.scenery.select { |bg| @screen.handover.on_arrival?(bg) })
          @has_objects = program.walk.any? { |node| node.kind == :object }
          # A game laid out for a smaller screen, shown in the middle of this one with a border of
          # sprites round it (see BorderSprites); nil for a game on the whole screen.
          @border = BorderSprites.for(program, emitter: @emit, primitives: @primitives, uploads: @uploads)
          @emit.data_blobs.merge!(@border.blobs) if @border
          @layer_blend.prepare_layer_blend(program) # ...and which layer, if any, you can see through
          @layer_blend.amount_routines.each_key do |name|
            @functions.define_generated_func(name) { @layer_blend.emit_amounts_routine(name) }
          end
          prepare_map_view_routines(program)
          if @raster.light_rows_routine?
            @functions.define_generated_func(Raster::LIGHT_ROWS_ROUTINE) { @raster.emit_light_rows_routine }
          end
          prepare_scene_loop_work(program, outline: @scene_blocks) # the loop's work for one scene, as that scene's routine
          @scene_blend = @tiled ? @layer_blend.blend_control_by_scene(@modes) : {}
          # ...which is what decides whether a fade may use the display's blend at all, or
          # has to walk the color table instead to leave that layer alone (see IR::Fading).
          @fading = IR::Fading.resolve(program)
          @layer_blend.note_display_fades(@fading, @scene_blend)
          prepare_still_objects(program) if @has_objects
          # Each set of picture groups brings its groups up with a routine of its own, so a profile
          # can say what that cost (see PictureGroupCopying).
          @picture_group_copying.plans = @screen.picture_group_plans
          @screen.picture_group_plans.each_value do |plan|
            @functions.define_generated_func(plan.routine) { @picture_group_copying.emit_routine(plan) }
          end
          # The runs of the sprite table drawn in an order the program works out, each given a
          # copy in work memory (see SpriteDrawing::DrawRun). A run sorted with what shows keeps its
          # entries not showing at its front, and its copy stops at them (see ShownSort).
          shown_sorts = ShownSort.plan(program, memory: @memory) { |node| Primitives.const_int(node) }
          @lists.shown_sorts = shown_sorts
          @draw_runs = if @has_objects
                         SpriteDrawing.plan_draw_runs(program, objects: @screen.objects, memory: @memory,
                                                               blobs: @emit.data_blobs, lists: @lists, shown_sorts: shown_sorts)
                       else
                         []
                       end
          # More rows than the console's table holds are kept in a bigger copy of it, in the roomy
          # memory: it is written and read once a row a frame (see SpriteDrawing::HeldTable).
          @held_sprites = SpriteDrawing.plan_held_table(@screen.sprite_table_rows,
                                                        allocator: self, moved: !@border.nil?)
          # A byte a pose for each pool whose poses are sent as they are first shown, saying
          # which are in sprite memory (see PoseSends). In the roomy memory: it is read once a
          # thing, where the quick memory is worth more to the code a frame runs.
          @pose_sent_bytes = @screen.pools_sending_poses.transform_values do |pool|
            alloc_sprite_record!(pool.count, "which pictures of a pool are in sprite memory")
          end
          # The record of each set of shared rooms: which pose each room holds, how many sprites
          # draw from it, and which room each sprite holds (see SpriteLayout::SharedRooms). In the
          # roomy memory too: it is read once a sprite, and written only when a pose changes.
          @room_tables = @screen.shared_rooms.to_h do |rooms|
            [rooms, alloc_sprite_record!(rooms.table_bytes, "which pose each sprite shows from a shared room")]
          end
          # Save data reaches the chip too, so it needs the marker that maps it as much as a
          # saved number does.
          @uses_save = program.walk.any? { |node| SAVE_KINDS.include?(node.kind) }
          @save.use_memory(IR::SaveLayout.memory_of(program))
          prepare_palette(program) if @modes.any_buffered?
          @primitives.flip_registers.prepare(program, modes: @modes, fading: @fading)
          @faces.prepare_shadings(program, palette: @palette)
          # The colour tables a tint walks: the tear-free screen's, and the ones the layout
          # made for the scenery and the sprites (see PaletteTint's class comment).
          @palette_tint.layout = PaletteTint::Layout.new(palette: @palette, screen: @screen, blob_codecs: @blob_codecs)
          @palette_tint.prepare_palette_tint(program, fading: @fading)
          use_palette_shadow if @palette_tint.moves_colors_while_playing? && @uses_vblank
          if @palette_tint.recolored_banks_routine?
            @functions.define_generated_func(PaletteTint::RECOLORED_BANKS_ROUTINE) { @palette_tint.emit_recolored_banks_routine }
          end
          held_runs = program.walk.select { |node| node.kind == :tile_run && node.held_in }
          @lists.held_tile_lists = held_runs.to_h { |run| [run.list, ScreenLayout::PaintedRun.held_var(run.name)] }
          @uses_pressed = self.class.reads_button_edges?(program)
          # Everything the prepare passes above decided that Drawing/Buffered read, bundled
          # into one record rather than twenty keyword arguments (see Drawing's class
          # comment) — settled now, so handed over right before the first thing that emits.
          layout = Drawing::Layout.new(
            screen: @screen, bitmaps: @bitmaps, palette: @palette, indexed_bitmaps: @indexed_bitmaps,
            blob_codecs: @blob_codecs, blob_raw_bytes: @blob_raw_bytes,
            modes: @modes, fading: @fading, tiled: @tiled, has_objects: @has_objects || !@border.nil?,
            scene_blend: @scene_blend || {}, movement: @movement || IR::Movement::EVERYTHING_MOVES,
            scene_sprites: @scene_sprites || [], gated_sprites: @gated_sprites || [],
            waits_for_frames: @uses_vblank,
            draw_runs: @draw_runs, pose_sent_bytes: @pose_sent_bytes, room_tables: @room_tables,
            late_pages: IR::LatePages.of(program), held_sprites: @held_sprites, border: @border,
            pixel_size: program.described_console.pixel_size,
            camera_at_flip: @modes.any_buffered? && program.walk.any? { |node| node.kind == :camera },
            put_ups: PaintedPutUps.of(program),
          )
          @drawing.layout = layout
          @buffered.layout = layout
          @effects.layout = layout
          @blit_routines.layout = layout
          @blit_routines.prepare(program, modes: @modes, each_stamp: ->(node) { @drawing.background_stamps(node) })
          @sprite_drawing.layout = layout
          @sprite_drawing.hides_sprites = program.walk.any? { |node| node.kind == :hide_sprites }
          counts_from_power_on = @uses_vblank && (@holds_frame_count || program.walk.any? do |node|
            node.kind == :var_ref && node.name == IR::Frames::COUNT
          end)
          @background_drawing.layout = layout
          keep_routines_of_insisted_scenes # known only now, and wanted before any call to them is emitted
          # Fast ROM + prefetch, first, unless it's all raw or the caller asked to keep
          # the console's cautious power-on timing.
          emit_waitcnt_setup if @fast_cartridge && !raw_escape_hatch?(program)
          # The game's stack, before anything is pushed on it, where a timer's handler or a bend
          # worked out a line at a time calls routines, and so needs room under the interrupt
          # stack (see TopOfQuickMemory).
          @emit.emit(ASM.load_immediate(STACK, @top.stack_starts_at)) if @top.stack_moved?
          # A game that reads frames since power-on has them counted from here, before the setting
          # up below, which can take longer than the first frame (see #emit_arm_frame_counting).
          if counts_from_power_on
            @frames.emit_clear_frame_count
            @frames.emit_clear_held_count if @holds_frame_count
            @bookkeeping&.emit_at_power_on # it clears the count too, so it goes first
            emit_arm_frame_counting
          end
          # A flash chip is told so before anything else touches save memory (see Save).
          @save.emit_wake_chip if @uses_save
          emit_copy_divide_routines_to_iwram # a no-op when neither routine was reserved
          @faces.emit_copy_fill_face_routine # ...and the routine that fills a face, for a game that draws a place
          @framebuffer.emit_clear_remembered_column_step # no stretched column has worked out a step yet
          @drawing.emit_late_pages_at_power_on # what the game's own screen does with a late page
          @picture_group_copying.emit_clear_groups_at_power_on # no picture group wanted or up yet
          @lists.emit_clear_saved_flags # nothing saved to put back yet
          @sprite_drawing.emit_sprites_shown_at_power_on # no frame without sprites asked for yet
          @sprite_drawing.emit_held_table_at_power_on # no sprite left out of a full table yet
          @sprite_drawing.emit_no_scene_colors_sent # no scene's sprite colours sent yet
          @background_drawing.emit_held_tiles_at_power_on(program) # no cell change waiting yet
          @background_drawing.emit_no_layers_switched_off # no background hidden yet
          @mixer.emit_no_gap_writes_running if mix_waits_for_gap? # so the first line mixes
          emit_copy_hot_code_to_iwram unless @fast_funcs.empty?
          emit_call_power_on_swap # the scenes' own routines that fit side by side, the ones the game loop runs first
          # The mixer is brought up before the interrupts are armed, and the order is load-bearing
          # rather than tidy. The screen's interrupt builds the next slice of sound (see
          # #emit_irq_handler), and it does that by jumping into a routine that boot copies into
          # the console's quick memory. Armed first, the very first frame can arrive while that
          # copy has not happened — and the jump lands in whatever the memory held at power-on,
          # which never comes back. It bit exactly as a race does: the boot code between the two
          # is where the sound buffers are silenced, so how long it takes depends on the sample
          # rate, and the machine hung above one rate and ran below it with nothing else changed.
          emit_mixer_boot if @mixer.plays_samples? # start the sound DMA + clock; voices added by `play`
          # A checked build's own counts, the frames' among them: here, where they always were, in a
          # game that does not read the count, so its cartridge is the bytes it was; at the top of
          # setting up in one that does (above).
          @bookkeeping&.emit_at_power_on unless counts_from_power_on
          @fault_stops.emit_at_power_on # nothing gone wrong yet
          @rumble.emit_at_power_on # the motor's pin an output, and the motor still, before the interrupt steps it
          @palette_shadow.emit_boot_copy # the copy of the colour memory, before any colour is written
          @audio.emit_request_setup # nothing asked of the sound program yet, before the interrupt looks
          emit_boot_row_feeds if @raster.row_bend_tables? # the tables of rows, before the interrupt reads them
          emit_irq_setup if uses_irq? # arm the interrupts the program needs (VBlank and/or timers)
          emit_input_init if @uses_pressed
          @clock_chip.emit_call_at_power_on # whether the cartridge has a clock, and its first reading
          @palette_tint.emit_changed_lists_at_power_on # before the screen is set up, which may read them
          @sprite_drawing.emit_lent_colors_at_power_on # ...and so may the groups lent to lists
          @palette_tint.emit_clear_remembered_tint if @palette_tint.tint_crosses_screens? # ...as setting it up reads this
          @drawing.emit_up_notes_cleared # no background put up yet, in a game that notes them
          @drawing.emit_boot_screen if @modes.switched_per_scene? # set the boot mode (+ palette for buffered)
          # Upload the tiled assets once at boot only when the program stays in tiled
          # mode. When it crosses the bitmap/tiled boundary, a bitmap scene overwrites
          # the video memory the tiles live in, so the assets are (re)uploaded on each
          # entry into a tiled scene instead (enter_tiled_mode) — always current, and
          # only paid on the actual switch.
          unless @modes.switched_per_scene?
            @background_drawing.emit_boot_backgrounds if @tiled && !@screen.backgrounds.empty? # shared BG palette + tiles
            @sprite_drawing.emit_boot_objects if @has_objects || @border # sprite tiles/colors + clear the sprite table
            @drawing.emit_clear_used_scene_markers # no scene's scenery or sprite pictures are up yet
            @layer_blend.emit_boot_layer_blend if @layer_blend.see_through? # ...and which layer you can see through
          end
          # What a game whose rows are fed to the display needs once its screen is set up: the
          # light's window, and the scroll notes. Set up wherever the program starts out, since
          # a bend is fed a table rather than a picture — there is nothing here for a bitmap
          # scene to overwrite.
          emit_boot_row_bends if @raster.row_bend_tables?
          @effects.emit_whole_screen_window # a game that holds a fade to a rectangle starts with none
          @border&.emit_at_power_on # ...and a game in a border has its window, and its painted screen's corner
          emit_tint_state_init if @palette_tint.moves_color_table? # the tables start as they were drawn
          @lowering.in_mode(@modes.default_mode) do
            @drawing.emit_default_screen(program) # a game with no `screen` line is on a bitmap one
            emit_top_level(program)
            emit_halt_at_end(program)
          end
          emit_top_level_stops
          emit_functions
          emit_hot_functions # the routines worth running from the quick memory, as one block
          emit_mix_routine # the mixer's inner loop, placed in ROM and copied to IWRAM at boot
          emit_divide_routine # likewise the divide routine, for a divisor worked out at run time
          emit_divide_fix_routine # and the one for dividing numbers that hold a fraction
          # Where a checked build's game halts or goes wrong; the game's sprite rows a sending hid in a
          # border are copied in once the picture it ran into is drawn.
          stopping = lambda do
            @palette_shadow.emit_pass_ended_for_stop
            @drawing.emit_flip_writes_at_stop
          end
          @bookkeeping&.emit_stopping(frames: @uses_vblank, pass_over: stopping) do
            @sprite_drawing.emit_game_rows_back_at_stop(wait: false)
          end
          # Where a push onto a full list stops the game, from any memory.
          @fault_stops.emit_fault_routine(before: -> { @audio.emit_own_sounds_pass_ended }, mutes: IR::Tunes.sounds?(program)) do
            @palette_shadow.emit_pass_ended_for_stop
            @rumble.emit_stop
            @drawing.emit_flip_writes_at_stop
            @sprite_drawing.emit_game_rows_back_at_stop(wait: @uses_vblank)
          end
          # The interrupt dispatcher itself, reached only via the vector. When it was worth
          # keeping in the quick memory it has already been emitted inside the moved block.
          while_emitting_interrupt { emit_irq_handler } if uses_irq? && !irq_runs_fast?
          # The handler that counts the frames until the game's own is armed, always in the cartridge.
          while_emitting_interrupt { emit_frame_counting_handler } if counts_from_power_on
          # What the interrupt's effects player hands an effect with something to do this frame,
          # always in the cartridge (see Audio#emit_sound_effect_step_routine).
          @audio.emit_sound_effect_step_routine if uses_irq? && @audio.plays_sound_effects?
          # What the game's code calls to ask something of its sound program, and the interrupt to
          # pick it up (Audio::SoundRequests), kept in the cartridge.
          @audio.emit_request_routines
          # After every body that can draw a number: a hot func's body is only ever lowered
          # inside emit_hot_functions, and a timer's tick inside the interrupt dispatcher, so a
          # digit routine one of them alone reaches would still be unregistered any earlier.
          @drawing.emit_digit_routines  # the shared glyph loop each font's draw_number/draw_digit calls
          @buffered.emit_digit_routines # ...and its tear-free counterpart
          @drawing.emit_text_points_routine # the loop a long line of big letters calls
          @buffered.emit_text_points_routine # ...and its tear-free counterpart
          @faces.emit_fill_face_routine # filling a face of a place with its picture
          @background_drawing.emit_set_swap_routines # bringing another set of tiles in, a routine a background
          @background_drawing.emit_held_tiles_routine # writing the cell changes held backgrounds keep
          @sprite_drawing.emit_shared_room_routines # giving a sprite a room for its pose, two routines a set of rooms
          @sprite_drawing.emit_lend_colors_routine # lending a group of sprite colours to the list a sprite wears
          @sprite_drawing.emit_held_table_copy_routine # copying the rows that show into the console's table
          @lists.emit_fill_routine # the one routine every list_fill calls, for the same reason
          @clock_chip.emit_routines # the conversations with the cartridge's clock chip
          @lists.emit_copy_routine # ...and every list_copy
          emit_swap_routine # copying a scene's own routines in as it takes over
          register_quick_tables
          @emit.emit_data_region
          emit_save_signature if @uses_save # the marker that maps the save chip (past all code/data)
          # Only now does every variable have a home, so only now is it known where the
          # quick memory's spare room begins — which is where the moved block goes.
          refuse_insisted_collections_without_room! # first, since it names the list at fault
          refuse_variables_past_quick_memory!
          place_hot_code
          # :fast_addr, :hot_size, :routine_word and :quick_word are Placement's own fixup kinds —
          # Emit doesn't know what "the quick memory" or "a DMA transfer's size" mean, so it hands
          # them to Placement#resolve_fixup rather than reaching for them by name.
          @emit.resolve_fixups(self)
          @emit.code
        rescue QuickMemoryOverrun => e
          # A build with `fast_code: false` measures no pass first (Placement#choose_fast_funcs), so
          # the lists its variables run into are found here, and it lowers the program again.
          raise if @fast_code || fast_funcs

          freed = lists_freeing(self, e.bytes)
          raise if freed.empty?

          lists_to_roomy |= freed
          reset_to_new
          retry
        end

        # What is held back at the top of the quick memory for +program+, settled before anything
        # has a place there: the stack, and the divide routines this program needs.
        def plan_top_of_quick_memory(program)
          @nests_timer_handlers = TopOfQuickMemory.nests_timer_handlers?(program)
          @top = TopOfQuickMemory.for(program, stack_room: @stack_room, divides: needs_divide_routine?(program),
                                               divides_fractions: needs_divide_fix_routine?(program),
                                               fills_faces: Faces.fills_faces?(program),
                                               lights_faces: Faces.lights_faces?(program),
                                               stretch_runs: Faces.stretch_runs(program),
                                               see_through_runs: Faces.see_through_runs(program))
          @memory.ceiling = @top.ceiling
        end

        # Drops all a lowering has set, to lower the same program again from the start. The
        # caller reads the reports from this object, so it is this one that must start again.
        def reset_to_new
          made_with = @made_with
          instance_variables.each { |name| remove_instance_variable(name) }
          initialize(**made_with)
        end
        private :reset_to_new

        # Each variable's allocated IWRAM address (name => address), known once the
        # program has been lowered. This backend — not the builder — decides where a
        # variable lives, so this is the authoritative map a hardware test uses to
        # read a variable's value back from memory (see VBlank::Diagnostics::Verifier#var).
        #
        # The cost model reads this too, and the reason is not bookkeeping. Reaching a
        # variable starts by building its address, and how many instructions that takes
        # depends on the address — so two identical statements cost different amounts
        # depending on which variable each touches. Nothing but this build knows where a
        # variable landed: the order is first-touch, a list or a save-under buffer takes
        # its whole size at once, and the framework's own counters and slots are in the
        # queue too. Handing the map over is what lets the estimate price a statement
        # where the variable actually is, instead of reproducing all of that and
        # drifting from it.
        def var_addresses
          @primitives.vars.dup
        end

        # Which shape each loop was given, keyed by its index — whether its counter stayed in
        # a register, and if not, what in the body stopped it. Known once the program has been
        # lowered, because this backend is what decides it, and handed to the cost estimate so
        # that it charges for the loop that will really run (see Statements#emit_repeat).
        def loop_shapes
          @statements.loop_shapes.dup
        end

        # Work out which screen mode each scene draws in. A program that never uses
        # double buffering is left entirely alone (the direct-color path below is
        # unchanged). When some scene is buffered, each func's mode comes from
        # IR::Modes — the shared, target-agnostic resolution that follows the call
        # graph from the game's entry points. A drawing helper reached in two
        # different modes can't be lowered both ways; Modes flags that, and we
        # surface it as a lowering error.
        # When a program switches the hardware per scene — because some scene double-
        # buffers, or because it crosses the bitmap/tiled boundary — the display
        # registers are managed centrally: set once at boot, then re-set only on a
        # scene's mode transition (its preamble). A single-display-system program
        # leaves each `screen` node to write DISPCNT inline, exactly as before. That is
        # IR::Modes#switched_per_scene?, which every reader here asks rather than each
        # keeping an answer of its own.
        def resolve_modes(program)
          @modes = IR::Modes.resolve(program)
          @functions.modes = @modes
          @palette_tint.modes = @modes
        rescue IR::Modes::Conflict => e
          raise LoweringError, e.message
        end

        # The statements the lowering writes itself (Lowering#statements_written_by): each needs
        # what more than one part holds — a table's place, the save chip, the count of passes.
        STATEMENT_KINDS = %i[halt list_copy load_sprite_tiles].freeze

        def emit_statement(node)
          case node.kind
          when :halt then emit_halt(node)
          when :list_copy then @lists.emit_list_copy(node, @tables.fetch(node.table))
          when :load_sprite_tiles then @background_drawing.emit_load_sprite_tiles(node, @tables.fetch(node.table))
          else raise LoweringError, "no writer here for #{node.kind.inspect}"
          end
        end

        # Whether the next slice of sound is built as the display starts its first line, not in
        # the gap between frames (see the handler in #emit_irq_handler). Not for a game that
        # bends a background a line at a time: an interrupt holds the others off while it runs,
        # so mixing at the top of the picture would freeze the bend for every line the mixing
        # lasts, where mixing in the gap reaches only the lines it runs past the gap's end.
        #
        # What it costs is room for the mix. Started in the gap, it had until the next gap, a
        # whole frame. Started at the first line, it has to be done by the time the display
        # reaches the gap again, two thirds of a frame, because the next hand-over cannot run
        # until it has finished. A song that takes longer than that to mix leaves the game a
        # sliver of each frame either way.
        #
        # Public for test_sound_mix_placement.rb, which holds the interpreter's place for the mix
        # (IR::SoundTimeline.of, through Console::Kit#sound_mixes_in_blank_handler?) to this one.
        # The two agree for a game that plays recordings. A game that plays none has no mix to
        # place, and this says no for it.
        def mixes_at_first_line?
          @mixer.plays_samples? && !interrupts_rows?
        end

        private

        # A program that stops finishes what its pass left first, as one that waits for a frame
        # does: an EEPROM's last block is written back rather than lost.
        def emit_halt(node)
          @save.emit_chip_end_of_pass if @uses_save
          @rumble.emit_stop
          @palette_shadow.emit_pass_ended_for_stop # the pass is over: the interrupt copies what it drew
          @audio.emit_requests_published_at_stop # ...and the sound program hears what it asked for
          return @bookkeeping.emit_halt if @bookkeeping

          @drawing.emit_flip_writes_at_stop
          @sprite_drawing.emit_game_rows_back_at_stop(wait: @uses_vblank)
          @emit.note_pass_wait(:halted)
          @statements.emit_halt(node)
        end

        # Forwards to @timers — the hardware-timer collaborator built in #initialize.
        def register_timers(program) = @timers.register_timers(program)
        def irq_timers = @timers.irq_timers

        # The variables grow up from the base and the lists and buffers grow down from the
        # routines held at the top (TopOfQuickMemory), so a program with a great many of either
        # has to be told rather than quietly overwriting the other. Asked once every variable has
        # its place, since a routine written late names some of its own, and after the insisted
        # lists are refused; the measuring pass moves lists out to make room
        # (Placement#measure_routines) before a game is told.
        def refuse_variables_past_quick_memory!
          over = @memory.overrun
          return unless over.positive?

          lists_near = @lists.near_list_bytes # small lists kept at the variables' end (Lists#near_list?)
          message = @top.overrun_message(over: over, variables: @memory.near_bytes - lists_near,
                                         kept: @memory.far_bytes + lists_near)
          raise QuickMemoryOverrun.new(message, bytes: over)
        end

        # The stops the game's own code outside any routine jumps to (FaultStops), after a guard
        # its last line never falls through.
        def emit_top_level_stops
          return unless @fault_stops.pending?

          @emit.emit(ASM.loop_forever)
          @fault_stops.emit_pending
        end

        # Forwards to @divide (see {Divide}).
        def needs_divide_routine?(program) = @divide.needs_divide_routine?(program)
        def needs_divide_fix_routine?(program) = @divide.needs_divide_fix_routine?(program)
        def emit_copy_divide_routines_to_iwram = @divide.emit_copy_divide_routines_to_iwram
        def emit_divide_routine = @divide.emit_divide_routine
        def emit_divide_fix_routine = @divide.emit_divide_fix_routine
        def emit_call_divide_routine = @divide.emit_call_divide_routine

        # Forwards to @functions (see {Functions}).
        def emit_functions = @functions.emit_functions

        # Forwards to @expressions (see {Expressions}).
        def emit_input_init = @expressions.emit_input_init

        # Forwards to @collision (see {Collision}).
        def prepare_pixel_masks(program) = @collision.prepare_pixel_masks(program)

        # Forwards to @frames and @save — both stateless (see {Frames}, {Save}).
        def emit_frame_count = @frames.emit_frame_count
        def emit_frame_step = @frames.emit_frame_step
        def emit_save_signature = @save.emit_save_signature

        # Forwards to @raster (see {Raster}).
        def emit_boot_row_feeds = @raster.emit_boot_row_feeds
        def emit_boot_row_bends = @raster.emit_boot_row_bends
        def emit_row_bend_handler = @raster.emit_row_bend_handler
        def interrupts_rows? = @raster.interrupts_rows?

        # Forwards to @mixer (see {Mixer}) — the whole sampled-audio picture, from
        # registering samples as ROM data to mixing and playing them.
        def emit_mixer_boot = @mixer.emit_mixer_boot
        def emit_mixer_handover = @mixer.emit_mixer_handover
        def emit_mixer_fill = @mixer.emit_mixer_fill
        def emit_mix_routine = @mixer.emit_mix_routine

        # Forwards to @audio (see {Audio}) — the music player the screen's interrupt runs.
        def emit_music_tick = @audio.emit_music_tick

        # Forwards to @palette_tint (see {PaletteTint}).
        def moves_color_table? = @palette_tint.moves_color_table?
        def emit_tint_state_init = @palette_tint.emit_tint_state_init

        # Does the program need any interrupt at all — VBlank (#answers_blank?) or a timer
        # (for an on_tick handler)? The mixer adds none of its own: a game that plays recorded
        # sound has a game loop, and so already waits for the screen.
        def uses_irq?
          answers_blank? || irq_timers.any? || interrupts_rows?
        end

        # Whether the screen's interrupt is armed: for a game that waits for the screen, and for one
        # with songs or sound effects, whose player is run from it. A program can be over before it
        # ever waits, and what it asked for must still be heard.
        def answers_blank? = @uses_vblank || @audio.needs_sound_player?

        # Playing samples means the mixer, and the mixer refills once per frame right after
        # wait_vblank — so a program that plays sound without a game loop would fill its
        # buffer once and then go silent. Catch that as a friendly build error.
        def refuse_samples_without_vblank!
          return unless @mixer.plays_samples? && !@uses_vblank

          raise LoweringError,
                "this program plays samples but never waits for vblank, so the sound mixer has no " \
                "frame to refill on — play sound from inside a `game_loop` (with `wait_vblank`)."
        end

        # The registers the dispatcher saves around a handler body: r4-r11 (callee-saved,
        # which the BIOS does not preserve on interrupt entry) plus lr (a handler body may
        # call a func, which overwrites it — we need it intact for the final return). The
        # BIOS already saved r0-r3 and r12, so a body may clobber those freely.
        IRQ_SAVED_REGS = [4, 5, 6, 7, 8, 9, 10, 11, 14].freeze

        # Arm the interrupts the program uses at boot. The DSL hides this whole dance:
        # point the interrupt vector at our dispatcher, enable each source in IE (and, for
        # VBlank, tell the display to raise it each frame via DISPSTAT), then switch
        # interrupts on. IME goes off first so nothing fires mid-setup and on last once
        # everything's in place — the order boot code uses.
        # Speed the cartridge up before running any code. The console powers on with
        # the slowest, safest ROM wait-states (so any cartridge works), which makes
        # code fetched from the .gba crawl. We write REG_WAITCNT once, as the very
        # first instruction, to pick fast timing (WS0 3/1) and switch on the prefetch
        # buffer — the unit that reads upcoming instructions from ROM ahead of the CPU.
        # Everything after it — the rest of boot, and the whole game — benefits.
        #
        # Measured on the emulator's timing model, per frame of real game code: the
        # raycaster's 224 scanlines of CPU become 133, breakout's 113 become 71, snake's
        # 108 become 62. Call it a third off, and more on ROM-heavy code. That is why it
        # is on by default. It's a timing setting, not a guarantee — it is what real
        # cartridges and mainstream flash carts are specified for, but a cartridge that
        # can't keep up would misbehave, so `fast_cartridge: false` leaves the cautious
        # power-on timing alone. (This is a hardware-timing concern, so it lives only in
        # this backend — the reference interpreter models behaviour, not cycles, and the
        # cost model prices timing separately.)
        def emit_waitcnt_setup
          write_io_halfword(REG_WAITCNT, WAITCNT_FAST)
        end

        # A program made only of `raw`/`entry` blocks is the escape hatch: the user is
        # writing the ROM's instructions themselves, so the framework injects nothing
        # (not even the wait-state setup) — their first instruction is the entry point,
        # and they can set REG_WAITCNT themselves if they want it.
        def raw_escape_hatch?(program)
          !program.children.empty? && program.children.all? { |node| node.kind == :raw }
        end

        def emit_irq_setup
          enabled = 0
          enabled |= IRQ_VBLANK if answers_blank?
          enabled |= IRQ_HBLANK if interrupts_rows?
          enabled |= IRQ_VCOUNT if mixes_at_first_line?
          irq_timers.each { |_, timer| enabled |= timer_irq_bit(timer.rate) }
          enabled |= @audio.strikes.interrupt_bit if @audio.striking?
          enabled |= @audio.driver.interrupt_bit if @audio.driver

          # Which moments the display announces: the gap between frames (so wait_vblank
          # can sleep until one), and the gap after every line it draws (so a bending
          # background answered per line can move before the next one). A bend fed by the
          # copier needs neither — the engine acts on the line-end by itself, with nobody
          # to tell.
          announce = 0
          announce |= DISPSTAT_VBLANK_IRQ if answers_blank?
          announce |= DISPSTAT_HBLANK_IRQ if interrupts_rows?
          announce |= DISPSTAT_VCOUNT_IRQ if mixes_at_first_line? # line 0, so bits 8-15 stay clear
          announce |= @audio.strikes.display_announces if @audio.striking?
          announce |= @audio.driver.display_announces if @audio.driver

          write_io_halfword(REG_IME, 0)                          # interrupts off while we wire things up
          write_io_halfword(REG_DISPSTAT, announce) unless announce.zero?
          write_io_halfword(REG_IE, enabled)                     # listen for exactly these interrupts
          @emit.emit(ASM.load_immediate(TMP, REG_INTR_VECTOR))         # the vector the BIOS reads on every interrupt
          # ...store our dispatcher's address there. It runs from wherever its bytes ended
          # up, and by this point the copy into the quick memory has already happened, so a
          # dispatcher that moved is pointed at its home there rather than the cartridge.
          if irq_runs_fast?
            emit_load_fast_address(ACC, IRQ_HANDLER_LABEL)
          else
            @emit.emit_load_label_address(ACC, IRQ_HANDLER_LABEL)
          end
          @emit.emit(ASM.str(ACC, TMP))
          emit_strikes_answered_address if @audio.striking? && @mixer.plays_samples?
          write_io_halfword(REG_IME, 1)                          # interrupts on
        end

        # Where the strikes' ANSWERED routine runs, kept for the mix, which runs from its own copy and
        # calls it between voices (EffectStrikes#emit_alarm_polled).
        def emit_strikes_answered_address
          if irq_runs_fast?
            emit_load_fast_address(ACC, EffectStrikes::ANSWERED)
          else
            @emit.emit_load_label_address(ACC, EffectStrikes::ANSWERED)
          end
          @primitives.store_var(ACC, EffectStrikes::ANSWERED_ADDRESS)
        end

        # The frames shown while the game sets up are counted, for a game that reads frames since
        # power-on. The screen's own interrupt (#emit_irq_setup) is armed late in setting up, after
        # what it reaches has been put in place: the sound mixer started, the routines it runs
        # copied to the quick memory. That setting up can outlast the first frame. A cartridge
        # starts part way down the picture, so the first frame ends soon after power-on, and the
        # mixer alone takes most of a frame to find where the sound hardware's requests fall
        # (Mixer#emit_find_lot_grid). Every frame that ended before the interrupt was armed was
        # missed, and the game read one frame fewer than had been shown.
        #
        # So the count is started here, at the top of setting up, with an interrupt of its own that
        # only counts: the screen announces each frame from now on, and this handler, which sits in
        # the cartridge and needs nothing set up, adds one. #emit_irq_setup later turns the
        # interrupts off, points the vector at the game's own routine, which counts the same way,
        # and turns them on again, so no frame is counted twice or missed.
        FRAME_COUNTING_HANDLER_LABEL = :__irq_counting_frames_setting_up

        def emit_arm_frame_counting
          write_io_halfword(REG_IME, 0)
          write_io_halfword(REG_DISPSTAT, DISPSTAT_VBLANK_IRQ)
          write_io_halfword(REG_IE, IRQ_VBLANK)
          @emit.emit(ASM.load_immediate(TMP, REG_INTR_VECTOR))
          @emit.emit_load_label_address(ACC, FRAME_COUNTING_HANDLER_LABEL)
          @emit.emit(ASM.str(ACC, TMP))
          write_io_halfword(REG_IME, 1)
        end

        # Reached through the vector, from the BIOS, which has saved r0-r3, r12 and lr: the count
        # and the frame's acknowledgement use only those.
        def emit_frame_counting_handler
          @emit.place_label(FRAME_COUNTING_HANDLER_LABEL)
          emit_irq_source(IRQ_VBLANK, bios_ack: true) { emit_frame_count }
          @emit.emit(ASM.return)
        end

        # The interrupt dispatcher, reached only through the vector. The BIOS enters it in
        # ARM state having saved r0-r3/r12/lr and set up the interrupt stack, so it may use
        # r0-r3 freely and returns with BX LR. It checks each armed source in turn: if that
        # source is pending in REG_IF, run its handler, then acknowledge it. VBlank's ack
        # is what wakes wait_vblank (its work is below); the first line's handler builds
        # the next slice of sound; a timer's is its on_tick body. The body may clobber r0-r3/r12, so REG_IF is re-read per source.
        def emit_irq_handler
          start = @emit.pos
          @emit.place_label(IRQ_HANDLER_LABEL)
          @emit.emit(ASM.push(*IRQ_SAVED_REGS))
          # A bending background is checked first because it fires by far the most often —
          # once for every line the display draws, against once a frame for everything
          # else. Every check ahead of it would be paid 228 times a frame.
          emit_irq_source(IRQ_HBLANK) { emit_row_bend_handler } if interrupts_rows?
          # VBlank must ack in two places — the hardware flag (REG_IF) and the BIOS's own
          # copy (REG_IFBIOS) that VBlankIntrWait polls — or the CPU would never wake.
          # ...and the screen's own frame, whose handler used to be nothing but the ack. Three
          # things ride on it now, all for the same reason: the screen keeps time whatever the
          # game is doing. It counts frames, which is what lets a pass of the game loop know how
          # many of them it took; it hands the sound hardware its next slice of sound, because a
          # sixtieth of a second of sound is a fact about the display and not about how long the
          # game took to think; and it moves the tune on a frame, because a tempo is too. A game
          # whose pass spans two frames comes round here twice, and gets two slices and two
          # frames of tune — see Mixer#emit_mixer_fill for what went wrong when it did not. The
          # slice built last frame is handed over before anything else (see
          # Mixer#emit_mixer_handover). Then the tune, so a note a recorded part starts this frame
          # is in the slice built next, which is built as the next picture starts (see below).
          emit_irq_source(IRQ_VBLANK, bios_ack: true) do
            emit_mixer_handover if @mixer.plays_samples?
            emit_frame_count
            # The rows fed to the display a line at a time, started again from the top before
            # anything here that takes long, however far the game's pass has got (see
            # Raster#emit_rearm_row_feeds). The display asks for row 1 at the end of its first
            # line, a whole gap away.
            @raster.emit_rearm_row_feeds if @raster.copies_row_bends?
            # The layers (backgrounds and sprites) a sending that ran into the last picture held
            # off, on now that it is drawn, whatever the game is doing (see
            # BackgroundDrawing::LAYERS_HELD).
            # The colours worked out this pass, in the gap. Where there is a copy, the layers a sending held off come on
            # only once it is across, so none shows colours that are not there yet.
            if @palette_shadow.active?
              @palette_shadow.emit_copy_in_interrupt { @background_drawing.emit_held_layers_on }
            else
              @background_drawing.emit_held_layers_on
            end
            # The pad, for the same reason: a press is the player's, made in real time, and a
            # game that takes two frames a pass must not miss one made between them.
            @expressions.emit_collect_presses if @uses_pressed
            # ...and the motor, a frame of its pattern for every frame shown.
            @rumble.emit_step
            @audio.emit_sound_blank if @audio.needs_sound_player?
            # ...and between the two, a frame of every sounding note's shape, so a note that has
            # just started has climbed and one that has just ended is on its way down before the
            # slice they are both in is built (see Mixer#emit_envelope_step).
            #
            # On a sound driver's timer, a wake due on this blank plays before the step and the mix,
            # so a note it starts has its first step in the slice this blank mixes, as the retail
            # driver's does. So they wait for the clock's part below (#splits_blank_round_wake?).
            if splits_blank_round_wake?
              @audio.driver.emit_blank_rest_wanted
            else
              emit_shapes_and_blank_mix
            end
          end if answers_blank?
          # Building the sound waits for the picture. The gap between frames is the only time
          # the sprite table and the scroll registers can be written without the screen catching
          # them half done, and the game only wakes to write them once this handler returns.
          # Mixing a heavy song can take longer than the whole gap, so mixing here pushed those
          # writes into the next picture, and its top rows showed last frame's sprites. So the
          # gap is the game's, and the sound is built when the display starts the next picture.
          # It is still once a frame, by the screen's clock, and still ahead of the next
          # hand-over by most of a frame. And where the game's gap runs on into the picture, the
          # mix waits for it to end (see Mixer::GAP_WRITES_RUNNING).
          @audio.emit_driver_timer_interrupt if @audio.driver_on_timer?
          # The game's own sounds a blank left to be struck after a wake of the clock's: here,
          # ahead of the mix, and for a line-match clock after its part below.
          @audio.emit_own_sounds_after_wake unless @audio.driver_on_line_match?
          # The rest of the blank's work, after its wake and ahead of the mix at the first line: a
          # blank answered in the picture finds that line's mix waiting in the same interrupt. A
          # line-match clock mixes inside its own part, so it takes the rest into it.
          rest = -> { emit_shapes_and_blank_mix } if splits_blank_round_wake?
          @audio.driver.emit_blank_rest(&rest) if rest && !@audio.driver_on_line_match?
          if @audio.driver_on_line_match?
            mix = -> { emit_mixer_fill } if mixes_at_first_line?
            @audio.emit_driver_line_match(mix: mix, rest: rest, waits_for_gap: mix_waits_for_gap?)
            @audio.emit_own_sounds_after_wake
          elsif mixes_at_first_line?
            emit_irq_source(IRQ_VCOUNT) do
              mix_waits_for_gap? ? @mixer.emit_mixer_fill_after_gap_writes : emit_mixer_fill
            end
          end
          # The sound effects' strike list's alarm: a timer, or the line match where every timer is
          # the game's (EffectStrikes).
          emit_irq_source(@audio.strikes.interrupt_bit) { @audio.strikes.emit_alarm_answered } if @audio.striking?
          irq_timers.each do |name, timer|
            nested = @nests_timer_handlers && !@boundary_calls.answered_at_wait?(name)
            emit_irq_source(timer_irq_bit(timer.rate), enabled_only: nested) do
              # Where this handler's first instruction sits, kept so a profile can count how
              # many ticks really arrived. A handler's body is emitted inline here rather than
              # as a routine of its own, so there is no name in the profile to count — but its
              # first instruction runs exactly once per tick answered, and the source's own
              # test above has already branched past it when this timer did not fire.
              #
              # It is kept as an offset inside this routine, not as an address. This routine is
              # one of the two the build may copy into the console's quick memory, where it runs
              # nowhere near where it sits in the cartridge — and the offset is the same either
              # way, because a copy is a copy. Whoever reads it adds the routine's own runtime
              # base (see #routine_addresses).
              @timer_handlers[name] = { hz: timer.hz, at: @emit.pos - start }
              # A handler that waits runs as the game wakes, and here its tick is only counted
              # (see FrameBoundaryCalls).
              next @boundary_calls.emit_tick_seen(name) if @boundary_calls.answered_at_wait?(name)

              body = lambda do
                @boundary_calls.with_handler_state_saved(name) do
                  timer.handler.children.each { |child| @lowering.statement(child) }
                end
              end
              @audio.emit_interrupt_handler_run do
                if nested
                  emit_nested_timer_handler(&body)
                else
                  body.call
                end
              end
            end
          end
          @emit.mark(:leaves)
          @emit.emit(ASM.pop(*IRQ_SAVED_REGS))
          @emit.emit(ASM.return) # BX LR back to the BIOS dispatcher
          # The routines the music player calls to find its notes a voice, past the return and
          # inside this routine's span — so they move with it if it is copied to the quick
          # memory, and a call to them from in here is always near enough. The effects' step,
          # in the cartridge, calls them too, and its calls name where they are going (see
          # Audio#calling_interrupt_routines_from_cartridge).
          @mixer.emit_music_voice_routines if @mixer.music_takes_voices?
          @audio.emit_sound_effects_routine if @audio.plays_sound_effects?
          @audio.emit_strike_routines if @audio.striking?
          @audio.emit_note_wave_routine
          @audio.emit_own_sound_interrupt_routine
          # ...and, in a game that asks for a tune `now: true`, the player's big steps as
          # routines the music step above calls too (see Audio#emit_tune_routines), and the
          # routine the game's own code calls to start a tune (Audio#emit_start_song_here_routine).
          if @audio.starts_songs_here?
            @audio.emit_tune_routines
            @audio.emit_start_song_here_routine
          end
          @audio.emit_start_effect_here_routine if @audio.starts_effects_here?
          # ...and the routine every recorded part calls to start a note, after everything above
          # that calls it (see Audio#emit_recorded_note).
          @audio.emit_called_recorded_note_routines
          # Its byte span, so the build can weigh keeping it in the quick memory against
          # everything else that wants the room (see Placement#IRQ_ROUTINE).
          @functions.func_ranges[Placement::IRQ_ROUTINE] = (start...@emit.pos)
        end

        # The IE/IF bit for the interrupt hardware timer +index+ raises (timer 0 -> bit
        # IRQ_TIMER0, timer 1 the next bit up, and so on).
        def timer_irq_bit(index)
          IRQ_TIMER0 << index
        end

        # Whether the next slice of sound is built as the display starts its first line, not in
        # the gap between frames (see the handler in #emit_irq_handler). Not for a game that
        # bends a background a line at a time: an interrupt holds the others off while it runs,
        # so mixing at the top of the picture would freeze the bend for every line the mixing
        # lasts, where mixing in the gap reaches only the lines it runs past the gap's end.
        #
        # What it costs is room for the mix. Started in the gap, it had until the next gap, a
        # whole frame. Started at the first line, it has to be done by the time the display
        # reaches the gap again, two thirds of a frame, because the next hand-over cannot run
        # until it has finished. A song that takes longer than that to mix leaves the game a
        # sliver of each frame either way.
        # Whether the mix at the first line waits for the game's writes in the gap to end (see
        # Mixer::GAP_WRITES_RUNNING). Only a game with sprites marks where they end, as its sprite
        # table is written, so a game with none mixes at the first line as before.
        def mix_waits_for_gap? = mixes_at_first_line? && @has_objects

        # A game on a sound driver's timer whose blank steps note shapes or mixes, so a wake due on
        # the blank has to play ahead of that (see DriverTimer).
        def splits_blank_round_wake?
          answers_blank? && !@audio.driver.nil? && !@audio.driver_on_blank? && (@mixer.shapes_notes? || (@mixer.plays_samples? && !mixes_at_first_line?))
        end

        # A frame of every sounding note's shape, and the mix where it is made in the blank.
        def emit_shapes_and_blank_mix
          @mixer.emit_envelope_step if @mixer.shapes_notes?
          emit_mixer_fill if @mixer.plays_samples? && !mixes_at_first_line?
        end

        SYSTEM_MODE_INTERRUPTS_ON = 0x1F      # CPSR control byte: system mode, IRQ and FIQ enabled
        IRQ_MODE_INTERRUPTS_OFF = 0x92        # CPSR control byte: IRQ mode, IRQ disabled

        # A timer's handler written so that the screen's interrupt and the sound driver's can
        # still be answered while it runs, however long it is (GBATEK, "GBA Interrupt Control":
        # a handler that takes long enough to matter lets the others in). Without it a handler
        # that runs for more than a frame has two blanks raise one flag, and a wake of the
        # sound driver waits for it.
        #
        # The processor holds IRQ off while it is in IRQ mode, so the handler goes to system
        # mode, which has no such hold, for its body. It first keeps what an interrupt that
        # comes in would overwrite, SPSR (the status of the code that was interrupted), and the
        # interrupts that are switched on, REG_IE, narrowed to the screen's, the line match, and
        # the driver's and strikes' timers: so no other timer's handler, and not this one,
        # can start inside it. The body then runs on the game's own stack, with LR of system
        # mode kept, as ordinary code that an interrupt may stop. The way back undoes each step
        # in the opposite order (GBATEK, "BIOS Interrupt handling").
        def emit_nested_timer_handler
          allowed = interrupts_let_in_by_timer_handler
          @emit.emit(ASM.load_immediate(TMP, REG_IE))
          @emit.emit(ASM.load_halfword(2, TMP))
          @emit.emit(ASM.mrs_spsr(3))
          @emit.emit(ASM.push(2, 3))
          @emit.emit(ASM.load_immediate(ACC, allowed))
          @emit.emit(ASM.and_reg(ACC, ACC, 2))
          @emit.emit(ASM.store_halfword(ACC, TMP))
          @emit.emit(ASM.msr_cpsr_control(SYSTEM_MODE_INTERRUPTS_ON))
          @emit.emit(ASM.push(14))
          yield
          @emit.emit(ASM.pop(14))
          @emit.emit(ASM.msr_cpsr_control(IRQ_MODE_INTERRUPTS_OFF))
          @emit.emit(ASM.pop(2, 3))
          @emit.emit(ASM.msr_spsr_flags_control(3))
          @emit.emit(ASM.load_immediate(TMP, REG_IE))
          @emit.emit(ASM.store_halfword(2, TMP))
        end

        # The REG_IE bits that stay on while a timer's handler runs (#emit_nested_timer_handler).
        # The line interrupt of a bend worked out a line at a time stays off where the bend's block
        # calls a routine the handler calls, which would write over the handler's loop counts
        # (FrameBoundaryCalls#bend_shares_with_handlers?).
        def interrupts_let_in_by_timer_handler
          allowed = IRQ_VBLANK | IRQ_VCOUNT
          allowed |= IRQ_HBLANK unless @boundary_calls.bend_shares_with_handlers?
          allowed |= @audio.driver.interrupt_bit if @audio.driver_on_timer?
          allowed |= @audio.strikes.interrupt_bit if @audio.striking?
          allowed
        end

        # Service one source: if its +bit+ is pending in REG_IF, run its handler (the block,
        # if any) and acknowledge it. REG_IF is loaded fresh here because a previous
        # source's body may have clobbered the scratch registers.
        def emit_irq_source(bit, bios_ack: false, enabled_only: false)
          skip = @emit.gensym
          if enabled_only
            # Only a flag whose interrupt is switched on in REG_IE counts: a timer's handler that
            # is running has switched its own off (#emit_nested_timer_handler), and a flag that
            # was raised meanwhile must not run it again inside itself.
            # REG_IF is tested first and alone, as for any source, so a pass for another interrupt
            # (a line of the screen, 228 a frame) costs no more than for a source that does not
            # nest; REG_IE is read only for a flag that is set.
            @emit.emit(ASM.load_immediate(TMP, REG_IE))
            @emit.emit(ASM.load_halfword_offset(ACC, TMP, 2))
            @emit.emit(ASM.tst_imm(ACC, bit))
            @emit.emit_branch(:bcond, skip, cond: :eq)
            @emit.emit(ASM.load_halfword(ACC, TMP))
          else
            @emit.emit(ASM.load_immediate(TMP, REG_IF))
            @emit.emit(ASM.load_halfword(ACC, TMP))     # r0 = pending interrupt flags
          end
          @emit.emit(ASM.tst_imm(ACC, bit))
          @emit.emit_branch(:bcond, skip, cond: :eq)  # this source's bit is clear -> it didn't fire
          yield if block_given?
          emit_irq_ack(bit, bios: bios_ack)
          @emit.place_label(skip)
        end

        # Acknowledge an interrupt: clear its bit in the hardware flag register (writing a
        # 1 bit clears it), and for VBlank also OR it into the BIOS's mirror (REG_IFBIOS)
        # that VBlankIntrWait polls. Uses only r0-r2 (all BIOS-saved).
        def emit_irq_ack(bit, bios: false)
          @emit.emit(ASM.load_immediate(ACC, bit))       # r0 = the bit
          @emit.emit(ASM.load_immediate(TMP, REG_IF))    # r1 = &REG_IF
          @emit.emit(ASM.store_halfword(ACC, TMP))       # REG_IF = bit -> clear it in hardware
          return unless bios

          @emit.emit(ASM.load_immediate(TMP, REG_IFBIOS)) # r1 = &REG_IFBIOS
          @emit.emit(ASM.load_halfword(2, TMP))           # r2 = its current value
          @emit.emit(ASM.orr_reg(2, 2, ACC))              # r2 |= bit
          @emit.emit(ASM.store_halfword(2, TMP))          # write it back -> VBlankIntrWait can wake
        end

        # Store a 16-bit immediate into a memory-mapped I/O register — both the address and
        # the value are known at build time, so: load the address, load the value, store the
        # halfword. (r0/r1 are scratch between statements, so this needs no save/restore.)
        def write_io_halfword(address, value)
          @emit.emit(ASM.load_immediate(TMP, address))
          @emit.emit(ASM.load_immediate(ACC, value))
          @emit.emit(ASM.store_halfword(ACC, TMP))
        end

        # Register every definition in the tree up front — funcs, named sound
        # effects, and songs — so a later reference can reach one defined earlier
        # or later (a forward reference). Func bodies are emitted after the main
        # code, never inline, so the main flow doesn't run into them; sounds and
        # songs are pure data with nothing to emit on their own.
        def collect_definitions(program)
          # Which lists are rings, asked before anything is allocated. A list is a ring only if
          # the program drops from its front, which is what moves its head; every other one is
          # a plain array and is allocated at the size it asked for rather than rounded up to
          # the next power of two. Nearly all of them are — a pool's fields, a board, anything
          # filled once and then read by number — and on a cartridge with a lot of them the
          # rounding was thousands of bytes of the console's 32K. See Lists.
          shifted = self.class.shifted_lists(program)
          declarations = [] # every list, gathered here and registered coldest last
          filled = Faces.pictures_filled(program)

          program.walk do |node|
            case node.kind
            when :func
              @functions.funcs[node.name] = node
            when :define_sound
              @defined_sounds[node.name] = node.effect
            when :song
              @songs[node.name] = node
            when :table
              register_table(node)
            when :data
              @emit.data_blobs[node.name] = node.bytes
            when :tile_run
              @bitmaps.merge!(ScreenLayout.painted_tile_pictures(node))
            when :tile_pose
              @bitmaps[node.name] = ScreenLayout.tile_pose_picture(program, node)
            when :bitmap
              @bitmaps[node.name] = Assets::Image.of(node)
              # An opaque bitmap streams from ROM via DMA, so embed its pixels. A see-through one
              # is embedded here only when something walks its pixels as it runs: a stretched
              # column, such as a scaled sprite in a first-person view, or a face of a place filled
              # with it (see Faces). A blit of one embeds them itself, under the same name, so they
              # are in the cartridge once (see BlitRoutines).
              if !node.transparent || @stretched_columns.reads?(node.name) || filled.include?(node.name)
                @emit.data_blobs[node.name] = node.pixels
              end
              @stretched_columns.register(node)
            when :list_new
              # Storage is reserved once, up front, so every op that touches it (anywhere
              # in the tree, including funcs emitted later) already knows its base address
              # and capacity — but not here, where the order would be declaration order and
              # so decide by accident which collections get the quick memory. Gathered now,
              # registered after the walk, coldest last (see #register_lists_hot_first).
              declarations << [node, shifted.include?(node.name)]
            when :backing_buffer
              # Reserve the save-under patch's RAM once, up front, so a save/restore
              # anywhere in the tree already knows its address. Nothing is emitted
              # when the declaration is reached inline — it's pure reservation.
              @lists.register_backing(node.name, node.width, node.height,
                                      restored_only_after_save: node.restored_only_after_save)
            when :layers
              # The stack of depths the picture is built from, backmost first. Things
              # name a layer wherever they're declared, so the order has to be known
              # before any of them is placed.
              @layer_stack = node.names
            end
          end
          register_lists_hot_first(program, declarations)
        end

        # Hand the quick memory to the collections a frame touches, and let the rest fall
        # into the roomy one.
        #
        # Nothing is moved once it is placed — a collection simply takes whichever memory
        # has room when its turn comes. So among the collections the ORDER of the turns is
        # the decision (what code gets is settled before, by {QuickMemoryPlan}), and it must
        # not be declaration order: a game with a lot of state declares its
        # big cold tables early, those take the quick memory, and the things a frame walks
        # every pass land in the memory that makes the processor wait. Which is the wrong
        # way round, and invisible from the program.
        #
        # So the turns go: what the author insisted on (`fast: true`), then what a frame
        # touches, then what it does not, then what the author marked as cold. Biggest first in
        # each, and two of a size in the order the game declares them, so every machine builds
        # the same cartridge. See Roomy for how "what a frame touches" is read off the program
        # rather than guessed at. A collection the plan gave the room away from (see
        # {QuickMemoryPlan}) goes to the roomy memory whatever its turn; an insisted one is
        # never moved, and one that finds no room stops the build (see InsistedLists).
        def register_lists_hot_first(program, declarations)
          roomy = Roomy.new(program)
          in_words = @top.fill_face_at ? @faces.corner_lists_in_words(program, declarations) : Set.new
          ranked = declarations.each_with_index.sort_by do |(node, _ring), declared|
            turn = if node.fast then 0
                   elsif node.fast == false then 3
                   else roomy.hot?(node.name) ? 1 : 2
                   end
            [turn, -node.capacity, declared]
          end.map(&:first)
          @lists.written_slot_lists = program.cached([:lists_read_at_written_slots]) do
            Lists.lists_read_at_written_slots(program)
          end
          # A list scenes declare with different capacities is made anew at each one
          # (Reference#exec_list_new): it keeps room for the most, and the one it holds now in a
          # number of its own (Lists#capacity_var).
          capacities = declarations.group_by { |node, _ring| node.name }
                                   .transform_values { |made| made.map { |node, _ring| node.capacity }.uniq }
          @lists.lists_of_varying_capacity = capacities.select { |_name, held| held.length > 1 }.keys.to_set
          unsigned = lists_kept_unsigned_half(program)
          width_of = ->(node) { unsigned.include?(node.name) ? :half : node.width || :word }
          @insisted_lists = insisted_lists(program, declarations)
          insisted, others = ranked.partition { |node, _ring| node.fast }
          wanted = @lists.pool_blocks_wanted(program)
          pinned = insisted.map { |node, _ring| InsistedLists.collection_of(node.name) }.to_set
          first, rest = wanted.partition { |block| pinned.include?([:pool, block.shape.name]) }
          register = lambda do |node, ring|
            at = @primitives.var_addr(Faces::CORNER_WORDS.first) if in_words.include?(node.name)
            @lists.register_list(node.name, capacities.fetch(node.name).max, ring: ring, width: width_of.call(node),
                                                           fast: node.fast, roomy: @lists_to_roomy.include?(node.name), at: at,
                                                           unsigned: unsigned.include?(node.name))
          end
          # Every collection the game marked `fast: true` takes its room first, a pool's block with
          # the lists, and then the rest in the order they always had.
          first.sort_by { |block| -block.bytes }.each { |block| @lists.reserve_pool_block(block, @lists_to_roomy, insisted: true) }
          insisted.each { |node, ring| register.call(node, ring) }
          rest.each { |block| @lists.reserve_pool_block(block, @lists_to_roomy, insisted: false) }
          others.each { |node, ring| register.call(node, ring) }
          @lists.place_pools(program)
        end

        # What a refusal for no room says of the lists +declarations+ marks `fast: true`, each on
        # the line the game declared it, the one that asks the most where one is declared twice.
        def insisted_lists(program, declarations)
          insisted = declarations.map(&:first).select(&:fast)
          lines = insisted.each_with_index.sort_by { |node, declared| [node.capacity, -declared] }.to_h do |node, _declared|
            [InsistedLists.collection_of(node.name), node.source]
          end
          InsistedLists.new(names: insisted.map(&:name), lines: lines.merge(program.collection_lines),
                            arrays: program.array_names, parts: program.array_parts,
                            fixed: (program.fraction_lists || []).map(&:first) + program.fixed_width_lists,
                            larger: larger_declarations(declarations))
        end

        # By name, the declaration of a list that asks for more items than every one marked
        # `fast: true`: a list keeps room for the most.
        def larger_declarations(declarations)
          declarations.map(&:first).group_by(&:name).filter_map do |name, made|
            asked = made.select(&:fast).map(&:capacity).max
            most = made.max_by(&:capacity)
            [name, most] if asked && most.capacity > asked
          end.to_h
        end

        # Stops the build where a collection marked `fast: true` found no room, or where the
        # variables named after it ran into it. Asked once every variable has its place, so the
        # figure for what is free is the true one.
        def refuse_insisted_collections_without_room!
          message = @insisted_lists&.refusal(claims: @memory.claims, left: @memory.free - @memory.overrun,
                                             refused: @lists.refused_collections, layouts: @lists.layouts,
                                             counter_owner: ->(var) { @lists.counter_owner(var) })
          raise LoweringError, message if message
        end

        # The kinds of node that read or write a list only through #emit_load_element and its store,
        # which know a slot kept with no sign.
        PLAIN_LIST_KINDS = %i[list_new list_get list_set list_push list_drop list_fill list_len].freeze

        # The lists of whole words proven to hold 0..65535 (NumberRanges#unsigned_half_lists) that are
        # kept in two bytes and read back with no sign. Only a plain list that nothing but its own
        # reads, writes and pushes names: a pool's fields, a list a sort or a picture reads, and one
        # a copy or a save moves are kept as words, which is what those parts are written for.
        def lists_kept_unsigned_half(program)
          program.cached([:lists_kept_unsigned_half]) { lists_proven_unsigned_half(program) }
        end

        # What #lists_kept_unsigned_half answers, worked out from the program alone, so it is
        # asked once for a program and not again by each measuring pass.
        def lists_proven_unsigned_half(program)
          proven = LoweringPlan.of(program, console: Console::ADVANCE, error: LoweringError).number_ranges.unsigned_half_lists
          proven = proven.reject { |name| DSL::Pool.owner_of_list(name) }
          return Set.new if proven.empty?

          other = program.walk.reject { |node| PLAIN_LIST_KINDS.include?(node.kind) }
          proven.reject { |name| other.any? { |node| operand_names?(node.attrs.values, name) } }.to_set
        end

        # Whether +value+, an operand or an Array or Hash of them, holds the name +name+ anywhere in it.
        def operand_names?(value, name)
          case value
          when Array then value.any? { |item| operand_names?(item, name) }
          when Hash then value.any? { |key, item| key == name || operand_names?(item, name) }
          else value == name
          end
        end

        # Element size in bytes for each table width, and the Array#pack directive that
        # writes that many bytes little-endian. Packing signed keeps negatives as two's
        # complement; pack takes the low bytes, so the same directive serves an unsigned
        # table too (the read, ldrb/ldrh vs ldrsb/ldrsh, is what restores the sign).
        TABLE_ELEM = Ractor.make_shareable({ byte: [1, "c*"], half: [2, "s<*"], word: [4, "l<*"] })

        # Embed a table's values as a ROM blob and remember its shape, so a table_get
        # can index it. A power-of-two length lets the read wrap with a cheap mask.
        def register_table(node)
          elem_bytes, directive = TABLE_ELEM.fetch(node.width)
          @emit.data_blobs[node.name] = node.values.pack(directive)
          count = node.values.length
          @tables[node.name] = TableLayout.new(
            count: count, elem_bytes: elem_bytes, signed: node.signed,
            pow2: count.positive? && (count & (count - 1)).zero?
          )
        end

        # Build the double-buffer color table and stash it as a ROM blob to be
        # uploaded at startup. Mode 4's screen stores a small index per pixel that
        # picks a color out of this table, so the table has to exist before anything
        # is drawn. Only the buffered scenes feed it — a direct-color scene stores
        # full colors per pixel and needs no slot — so its colors can't crowd the
        # 256-entry table (see IR::Palette::Overflow for the friendly limit error).
        def prepare_palette(program)
          @palette = IR::Palette.build(program, scopes: @modes.buffered_scopes)
          @emit.data_blobs[PALETTE_BLOB] = @palette.entries.pack("v*") # 15-bit entries, little-endian
          prepare_indexed_bitmaps(program)
        end

        # The indexed screen holds a number per pixel where a picture holds a whole color, so a
        # picture needs a second form before anything can draw it there. Built here, once, and
        # shipped beside the picture's colors. A picture a stretched column draws gets a third:
        # the same numbers column by column, which is the order that walk reads them in (see
        # Framebuffer#column_blob).
        #
        # Every picture the program declares, once it has a tear-free scene at all — rather than
        # only the ones such a scene draws — but for a picture no screen paints whose colors the
        # table does not have, a tile of another screen. A program with no tear-free scene ships
        # nothing extra, and a picture used only on a direct-color scene stays as it was.
        #
        # Narrowing it to what is drawn is worth doing, since a game that declares a hundred
        # pictures and draws two on its tear-free scene ships ninety-eight second copies nobody
        # reads (Palette#pictures_drawn_in names them), and it changes such a game's bytes.
        def prepare_indexed_bitmaps(program)
          program.walk do |node|
            next unless node.kind == :bitmap && @palette.covers?(node)

            bytes, clear = @palette.indices_for(node)
            @emit.data_blobs[indexed_blob_name(node.name)] = bytes
            if @stretched_columns.reads?(node.name)
              @emit.data_blobs[@framebuffer.column_blob(node.name)] =
                Framebuffer.numbers_by_column(bytes, node.width, node.height)
            end
            @indexed_bitmaps[node.name] = clear
          end
        end

        def indexed_blob_name(name) = DerivedNames.join(name, INDEXED_SUFFIX)

        # The console's tile size (8x8 pixels) and the number of cells across a
        # regular background map (32x32). These are fixed hardware facts.
        TILE_PX = 8
        MAP_CELLS = 32

        # How many layers the console stacks, and how many are left once one of them
        # turns, live with the rule that reads them — see
        # Guardrails::Checks::TooManyBackgroundLayers. Where each layer's tiles and map
        # GO is a different question, and that one is {TileVram}'s: it owns the whole 64K
        # the scenery lives in and is the only thing that decides an address there.
        SCREENBLOCK_BYTES = TileVram::SCREEN_BLOCK_BYTES
        CHAR_BLOCK_BYTES = TileVram::CHAR_BLOCK_BYTES

        # How big one tile is stored each way. A map names its tiles in units of its own
        # tile size, so which of these a layer uses decides both how much room its
        # tileset takes and what a tile number means in its map.
        SMALL_TILE_BYTES = (TILE_PX * TILE_PX) / 2
        BIG_TILE_BYTES = TILE_PX * TILE_PX

        # BGxCNT bit 7 (8bpp): this layer's pixels are whole bytes, so it reads across the
        # console's whole 256-color background table. Left clear (4bpp) a pixel is half a
        # byte and each tile names which bank of sixteen it draws from — half the memory for
        # the same picture, and twice as many tiles in the block. Which a layer gets is
        # worked out from the colors in its tiles; nothing in the DSL sets it. See
        # {PaletteBanks}, whose comment maps the framework's words onto this console's.
        BG_256_COLOR = 0x0080

        # A map entry's bits 12-15: which palette bank this cell's tile draws from. Per
        # TILE, not per layer — so one 4bpp background can span every bank it is given
        # (the first last of all, see PaletteBanks, since its first entry is the backdrop).
        BG_BANK_SHIFT = 12

        # A map entry's bits 10 and 11: draw this cell's tile reversed left to right, and
        # upside down. Both together is the tile turned half round. The console does it as
        # it draws, so a tile that is another one mirrored needs no picture of its own. A
        # turning layer's cells are one byte with no room for them.
        BG_FLIP_ACROSS = 0x0400
        BG_FLIP_DOWN = 0x0800

        # BGxCNT bits 2-3: which 16K block this layer counts its tile numbers from. Every
        # layer's pictures are still one run uploaded in one piece — this only sets where
        # in that run a given layer starts counting. See {TileVram} and {BackgroundTiles}.
        CHAR_BASE_SHIFT = 2

        BG_SHARED_PAL = :__bg_shared_pal   # The one palette every layer indexes into
        BG_SHARED_CHAR = :__bg_shared_char # Every layer's tile pictures, uploaded as one piece

        # How many cells one screen block holds: a block is 2K and a regular map's cell is
        # a halfword, so 32x32 of them is exactly one.
        MAP_ENTRIES_A_BLOCK = MAP_CELLS * MAP_CELLS

        # BGxCNT bits 14-15: which of the four grid sizes this layer scrolls over. The
        # framework picks the smallest that holds what the author drew; nothing in the DSL
        # names one.
        REGULAR_MAP_SIZES =
          Ractor.make_shareable({ [32, 32] => 0, [64, 32] => 1, [32, 64] => 2, [64, 64] => 3 })
        MAP_SIZE_SHIFT = 14

        # The hardware layer a `screen :rotozoom` background always lives on — the console
        # gives rotate/scale hardware to exactly BG2 and BG3, and this feature uses one of
        # them (see the "only one affine background" check above).
        AFFINE_BG = 2

        # The scale/rotate matrix that means "no scaling, no rotation" — 1.0 in the
        # console's 8-fraction-bit fixed point. A turning background and the camera both
        # set it on that layer.
        FIXED_ONE = 0x0100

        # BG2CNT bits 14-15 on a rotate/scale layer mean a square grid — 16, 32, 64 or 128
        # tiles a side — rather than the four rectangles a regular layer picks between. So
        # this layer's map has to be square, which every other kind of background does not.
        AFFINE_MAP_SIZES = { 16 => 0, 32 => 1, 64 => 2, 128 => 3 }.freeze

        # attr0 bit 13 (8bpp): this sprite's pixels are whole bytes, so it reads across the
        # console's whole 256-color sprite table. Left clear (4bpp) a pixel is half a byte
        # and the sprite draws from one bank of sixteen — half the memory for the same
        # picture. Which one a sprite gets is worked out from the colors in its art (see
        # ScreenLayout#lay_out_object_colors); nothing in the DSL sets it. See {PaletteBanks}, whose
        # comment maps the framework's words onto this console's.
        OBJ_256_COLOR = 0x2000

        # attr1 bit 12: draw this sprite reversed left to right. The console does it as it
        # composites, for nothing, which is what lets a pose that is another pose mirrored
        # keep no pixels of its own (see SpriteCut#mirrors_of). It only means this while
        # the sprite is upright — once one turns, this bit and the one above it name its
        # rotation group instead.
        OBJ_HFLIP = 0x1000

        # attr1 bit 13: draw it upside down, the same way and with the same proviso.
        OBJ_VFLIP = 0x2000

        # attr2 bits 12-15: which palette bank a 4bpp sprite reads. Per SPRITE, so all of
        # its poses share one — unlike a background, where each tile names its own.
        OBJ_BANK_SHIFT = 12

        # attr2 bits 10-11: how deep this sprite sits, on the console's own scale where 0
        # is the front. A sprite is drawn over a background holding the same number, which
        # is what lets a picture put scenery in front of one sprite and behind another
        # without spending a number on each.
        OBJ_PRIORITY_SHIFT = 10

        # A sine lookup table baked into ROM, so the matrix math costs a memory read
        # rather than a per-frame sine. Entry d is sin(d°) in 8.8 fixed point (256 =
        # 1.0). It runs to 449°, not 359°, so cosine — sin(angle + 90) — is a straight
        # read at angle + 90 with no wrap, for any angle the DSL keeps in 0..359.
        OBJ_SINE_BLOB = :__obj_sine
        OBJ_SINE_ENTRIES = 450

        # Which sprites a frame need not write at all.
        #
        # The console composes its picture from a table it re-reads every frame, so a sprite
        # stays exactly where the last write to that table put it. A sprite nothing in the
        # program moves is therefore already right, on this frame and every frame after — and
        # writing it again is a few dozen instructions producing the numbers already there.
        # IR::Movement works out which those are, less the ones the layout has to write every frame
        # whatever the program does (see ScreenLayout#written_every_frame).
        def prepare_still_objects(program)
          @movement = IR::Movement.still_objects(program).except(@screen.written_every_frame)
          still = @movement.still
          @functions.define_generated_func(SpriteDrawing::STILL_ROUTINE) { @sprite_drawing.emit_write_still_sprite_rows(still) } if still.any?
          prepare_scene_sprites(program, still)
        end

        # Which sprites are written by their scene's own routine rather than by the frame's.
        #
        # A sprite declared inside a scene is on screen only while that scene is, so the rows
        # of the ones that move need writing only on that scene's frames. Written from the
        # frame's own body they were code in the routine the framework keeps in the quick
        # memory first, for every scene the game has — so a file-select screen shown once took
        # that memory from the scene the player spends the game in. Written by a routine per
        # scene, each is placed like any other routine: by what a frame spends in it.
        #
        # They are still written in the gap after the picture, where every sprite is written, so
        # nothing about which frame's numbers a sprite is drawn from changes (see
        # SpriteDrawing#emit_scene_sprites).
        #
        # Every sprite a scene puts up, still or moving, is kept too: when the variable picking
        # the scenes changes, their rows are hidden before anything is written, since the rows
        # of scenes never up together are the same rows (see SpriteDrawing#emit_hide_scene_rows_on_change).
        def prepare_scene_sprites(program, still)
          @gated_sprites = IR::Movement.objects_shown_by_scene(program).filter_map do |things|
            drawn = things.names.select { |name| @screen.objects.key?(name) }
            things.with(names: drawn) if drawn.any?
          end
          @scene_sprites = @gated_sprites.filter_map do |things|
            moving = things.names - still
            things.with(names: moving) if moving.any?
          end
          @scene_sprites.each do |group|
            @functions.define_generated_func(SpriteDrawing.sprites_routine(group.scene)) { @sprite_drawing.emit_write_sprite_rows(group.names) }
          end
          @gated_sprites.group_by(&:state).each do |state, groups|
            names = groups.flat_map(&:names)
            @functions.define_generated_func(SpriteDrawing.hide_rows_routine(state)) { @sprite_drawing.emit_hide_sprite_rows(names) }
          end
          if (picked = @screen.scene_colors_picker)
            @functions.define_generated_func(SpriteDrawing::SCENE_COLORS_ROUTINE) { @sprite_drawing.emit_scene_colors_routine(picked) }
          end
        end

        # The routine each big map's view is brought along by, one for each background whose map
        # is bigger than the console's grid (see MapStreaming).
        #
        # It is the frame's own work, whichever scene owns the background: the scroll write
        # that calls it is in the gap after the picture, which is the frame's routine. It is a
        # routine only so that it is written once, so the chooser is told to keep it where
        # the frame's routine is kept (see Placement#beside_frame_routine).
        def prepare_map_view_routines(program)
          # One for each declaration, which is one for each background but one declared in
          # several scenes (see ScreenLayout#declared_background).
          streamed = program.walk.select { |node| node.kind == :background }
                            .filter_map { |node| @screen.declared_background(node) }.select(&:stream).uniq
          @map_view_routines = streamed.map do |bg|
            bg.stream.routine.tap do |routine|
              @functions.define_generated_func(routine) { @background_drawing.emit_stream_view_routine(bg) }
            end
          end
          # ...and, for a map the game changes, the routine that changes a cell of it (see
          # MapStreaming#emit_map_cell_write_routine), placed as any routine the game calls.
          streamed.select { |bg| bg.stream.kept }.each do |bg|
            @functions.define_generated_func(bg.stream.writer) { @background_drawing.emit_map_cell_write_routine(bg) }
          end
        end

        # --- an effect placed in the stack ---
        #
        # `fade :black, 100, under: :ui` blends what is behind :ui and leaves :ui and
        # everything in front of it alone. The console has two ways to set that, and the
        # asymmetry between them is what shapes all of this:
        #
        #   * The blend register names each background layer with a bit of its own, so
        #     scenery on the kept side simply stays out of the mask. Free.
        #   * It names every sprite on screen with one bit. So a line drawn between two
        #     sprites cannot be set there at all — and a HUD is sprites, which makes
        #     that the case the whole feature exists for.
        #
        # The way through is the object window. A sprite can be drawn as a window instead
        # of a picture: it paints nothing, and where its pixels would have been the color
        # effect is turned off. The region is the shape of the pixels it paints and not
        # its box, which is what makes it usable for a letter. So each kept sprite gets a
        # twin drawn that way, and the fade goes around the sprite.
        #
        # A twin costs one sprite slot and one table write a frame, so they are made only
        # where they are the only answer: a fade that keeps every sprite leaves the OBJ
        # bit out of the mask instead, and costs nothing at all. See PlacedFade, which owns
        # all of it; these are the numbers the hardware reads.
        EFFECT_LINE = :__effect_line # Where in the stack the fade now in force is sitting
        OBJ_WINDOW_MODE = 0x0800     # attr0 bits 10-11 = 2: a window rather than a picture
        OBJ_WINDOW_ENABLE = 0x8000   # DISPCNT bit 15: the object window is on
      end
    end
  end
end
