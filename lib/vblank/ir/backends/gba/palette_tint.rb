# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class GBA
        # Tinting a picture that is drawn through a color table.
        #
        # Two of the console's three screens don't store a color in every pixel. A pixel
        # is a small number instead — an index — and the color it shows is looked up in a
        # shared table. That is what leaves room for two whole screens (the tear-free
        # bitmap one) and what lets tiles and sprites share their pictures (the tiled
        # one).
        #
        # It also means the display's own color-mixing unit cannot tint them. That unit
        # blends the picture against the BACKDROP — the color shown where nothing was
        # drawn — and the backdrop is the FIRST ENTRY of the same table every pixel reads
        # from. Putting the tint color there turns every pixel that uses entry 0 (an
        # unpainted screen; a see-through tile) into the tint color at full strength,
        # before any blending happens. Measured on hardware: a black square on a green
        # field went red the moment the backdrop was set, with the blend still at zero.
        #
        # So these screens tint the other way round: move every entry of the table
        # toward the color. Everything visible is drawn from the table, so the whole
        # picture moves at once, scenery and sprites alike, and no pixel of the drawn
        # picture is touched — the picture comes back exactly as drawn when the amount
        # returns to 0, because the originals are still in the cartridge.
        #
        # What it costs, and this is the honest half. It is a blend per table entry, so
        # it is proportional to how many colors the game declared — never to what is on
        # screen. It is also transient: the table only has to be rewritten when the
        # amount (or the color) actually changes, so a tint held steady, and the far more
        # common no-tint-at-all, cost one compare and a branch. #emit_palette_tint is
        # built around that compare.
        #
        # ### A fade that counts a channel's steps
        #
        # `fade ..., by:` and `back_by:` move each channel a number of its 31 steps and stop it at
        # an end. The display's own blend cannot: it moves a channel a share of the way it has to go
        # (GBATEK, "BLDY"). So these walk the table too, with a sum of their own
        # (#emit_channel_color), and leave the display's blend off.
        #
        # All four are one thing, a subtraction that stops at nought, done to the three channels at
        # once. The channels are spread apart into one word with a spare bit above each, the spare
        # bits are set, and the steps are taken from every channel in one SUB; a channel whose spare
        # bit is gone went below nought, and is cleared. Then:
        #
        #                       before and after    add
        #   by: toward black           -             -
        #   by: toward white       turned over       -
        #   back_by: from white        -            n'
        #   back_by: from black    turned over      n'
        #
        # where "turned over" is c -> 31 - c (an EOR), and n' is PaletteWalk::ChannelWalk#steps,
        # 31 - n for `back_by:`. Added back to what was left after taking n' away, the answer is the
        # greater of c and n'; turned over either side, the lesser of c and 31 - n'. It takes no
        # multiply for a colour, where a percentage takes two.
        #
        # The palette layout — the color table itself, the shared background table, the
        # sprite table's blob/size, and which blobs a tint must keep readable — is settled
        # by several prepare passes that run after this object exists, so it arrives late,
        # through #palette=, rather than as a constructor argument (the same shape
        # Functions#modes= is set in). The three it calls on other parts (the copies out of the
        # cartridge, the fade and blend arithmetic it shares with a fade and a see-through layer,
        # and the notes saying whose scenery is up) are made after this, and arrive late the same
        # way, through #uploads=, #effects= and #scene_entry= (see gba.rb#initialize).
        class PaletteTint
          include Console::Hardware

          # The last tint written into the color table, so a tint that has not moved can
          # be skipped. It packs the color and how far, because both have to match for the
          # table to already be right: (color << #state_shift) | steps. Zero steps means "the
          # table holds the originals", whatever color was asked for — so every un-tinted state
          # is the same state and a game that never tints never rewrites anything.
          TINT_STATE = :__tint_state

          # The two halves of a 15-bit color, chosen so each can be blended with one
          # multiply. Red and blue sit five bits apart with green between them, so masking
          # green away leaves two fields far enough apart that multiplying by up to 32
          # cannot make either overflow into the other. Green is then done on its own.
          RB_MASK = 0x7C1F
          G_MASK = 0x03E0

          # How finely the walk counts. A walk means 256ths (see Backends::FadeSteps), and a
          # whole percentage is always a whole number of sixteenths, which is a whole number of
          # thirty-seconds. So a game that never asks for a fraction counts in thirty-seconds,
          # dividing by 32 with a shift of 5, and red times 32 still fits in the ten bits below
          # blue: red and blue go through one multiply as they are. That is the coarse walk,
          # and it is the same picture to the bit as the fine one would be.
          #
          # A game that asks for a fraction anywhere gets the fine walk, in 256ths, dividing by
          # 256 with a shift of 8. Red times 256 runs into blue, so blue is moved up to sit
          # sixteen bits above red for the multiply and back down after it: four instructions
          # more for each colour, on a frame the tint moves. Only such a game pays them.
          COARSE_WALK = 32
          COARSE_SHIFT = 5
          FINE_WALK = FadeSteps::WALK
          FINE_SHIFT = 8

          # Where blue sits for the fine walk's multiply, and where it is moved from: red stays
          # at the bottom, and a channel times 256 plus a share is thirteen bits, short of 16.
          FINE_BLUE_LANE = 16
          BLUE_MASK = 0x7C00
          RED_MASK = 0x001F

          # Registers held across the walk. It runs as a whole statement, so every
          # register but the variable-address scratch is free.
          TINT_SRC = 2   # Where the originals are being read from (the cartridge)
          TINT_DST = 3   # Where the blended entries are being written (the color table)
          TINT_END = 4   # One past the last original, which is what ends the walk
          TINT_KEEP = 5  # How much of the original survives, in the walk's steps
          TINT_RB = 6    # The red/blue mask, held rather than rebuilt per entry (the fine walk's spare)
          TINT_G = 7     # The green mask, likewise
          TINT_ADD = 8   # The color's own red and blue share — the same for every entry
          TINT_ADD_G = 9 # Its green one
          TINT_STEPS = 10 # Where the steps wait while the remembered tint is compared

          # A fade toward black, which is not quite a tint toward black. A mix keeps a share of
          # each channel and drops the fraction, so it rounds down; the display's own fade takes
          # a share away and drops the fraction of that, so it rounds up. On a dark picture the
          # two are a whole frame apart at the end of a fade in — the mix is still flat black
          # on a frame where the display's fade already shows the picture. So a walked fade
          # rounds the way the display does: nearly one whole step (one of the walk's steps
          # short of it) is added to each channel before the fraction is dropped. Toward white the two rules are
          # already the same one.
          #
          # It is written as a color no picture can have — the bit above a 15-bit color — so it
          # rides in the state word like any color, tells a fade to black from `tint :black`,
          # and contributes nothing to the shares but the rounding.
          DARKEN = 0x8000

          # A fade toward white, kept across a change of screen (TINT_ASKED). On a screen drawn
          # through a color table it walks to exactly what `tint :white` walks to, so the walk
          # never looks at this bit. The plain bitmap screen is where the two part: there the
          # display brightens for a fade and mixes the backdrop in for a tint, and the two
          # round differently, so a screen arriving has to know which it is putting back.
          BRIGHTEN = 0x10000

          # A fade that counts a channel's steps, written as a color too: this bit, above every
          # other, and in the low two bits which of the four it is. CHANNEL_ADD_BACK adds the steps
          # back after the subtraction and CHANNEL_TURNED turns the channels over around it (see the
          # table above). The steps in the word are PaletteWalk::ChannelWalk#steps, so a fade by no
          # steps is state nought, the table as drawn.
          CHANNEL = 0x20000
          CHANNEL_ADD_BACK = 1
          CHANNEL_TURNED = 2
          CHANNEL_KINDS = {
            %i[by black] => 0, %i[by white] => CHANNEL_TURNED,
            %i[back_by white] => CHANNEL_ADD_BACK, %i[back_by black] => CHANNEL_ADD_BACK | CHANNEL_TURNED
          }.transform_keys(&:freeze).freeze

          # The three channels of a color spread into a word, red at bit 0, blue at 10 and green at
          # 21 (what OR-ing a color with itself moved up sixteen bits gives), with room above each.
          CHANNEL_FIELDS = 0x03E07C1F
          CHANNEL_SPARE_BITS = 0x04008020
          CHANNEL_ONES = 0x00200401 # one step in each of those three places
          COLOR_ONES = 0x0421       # one step in each channel of a 15-bit color

          # The palette layout this object reads, handed over once the prepare passes that
          # decide it have all run (see #layout=): the color table a buffered scene draws
          # through, the screen's layout ({ScreenLayout}, which made the shared background
          # table and the sprite table), and the codec map a tint marks so its tables stay
          # readable in the cartridge.
          Layout = Data.define(:palette, :screen, :blob_codecs) do
            def bg_shared = screen.bg_shared
            def obj_palette_blob = screen.obj_palette_blob
            def obj_palette_units = screen.obj_palette_units
            def bg_recolor_restore_banks = screen.bg_recolor_restore_banks
            def obj_recolor_restore_banks = screen.obj_recolor_restore_banks
            # Does the background colour table in the console change as the game runs — an area
            # walked into, or a scene that sends its own — so that a walk has to read the
            # originals of the one in place rather than the one sent at power-on?
            def bg_tables_take_turns? = (screen&.walks_areas? || screen&.scene_bg_palettes?) || false
          end

          # Where the sprite colours on screen now came from, in a game whose scenes each send
          # a table of their own (see ScreenLayout#build_shared_object_palette). A walk has to
          # start from the originals of the table the console is really holding, and which one
          # that is changes as the game runs, so it is kept in a variable rather than named.
          OBJ_TABLE_AT = :_obj_table_at

          # Does the sprite table this build walks change as scenes take over?
          def scene_obj_tables? = @layout.screen.scene_obj_palettes?

          # Is the sprite table in the console kept track of? A walk reads it, and a list of
          # colors of one scene's table is written only while that table is in.
          def records_obj_table?
            scene_obj_tables? && (!!@palette_tint || lists_of_scene_tables?)
          end

          # Does a list of colors that changes hold its group in one scene's table?
          def lists_of_scene_tables? = @layout.screen.color_lists.each_value.any?(&:table)

          # Record which sprite table is in the console now, at power-on or on a change of screen,
          # where the one every screen shows has just been sent. Nothing for a build that never
          # asks which is in (#records_obj_table?).
          def emit_record_obj_palette_source(blob)
            return unless records_obj_table?

            @emitter.emit_load_data_address(ACC, blob)
            @primitives.store_var(ACC, OBJ_TABLE_AT)
          end

          # Where the background colours the console holds now came from, in a game where they
          # change as it runs: the table of the area the backgrounds are in, or of the scene up
          # now. A tint reads the originals from there, since the one at power-on is not it.
          BG_TABLE_AT = :_bg_table_at

          # Record that the background table at power-on is the one in place. Nothing for a game
          # with only the one table.
          def emit_record_bg_palette_source
            return unless @layout.bg_tables_take_turns?

            @emitter.emit_load_data_address(ACC, BG_SHARED_PAL)
            @primitives.store_var(ACC, BG_TABLE_AT)
            emit_boot_area_colors_up
          end

          # Record which area's colours the table at power-on holds: the first area of the walking
          # backgrounds every scene shows, or none (see ScreenLayout::AREA_COLORS_UP).
          def emit_boot_area_colors_up
            return unless @layout.screen.walks_areas?

            walking = @layout.screen.walking_placements(@layout.screen.handover.always_up.scenery).first
            @emitter.emit_number(ACC, walking ? walking.sets.areas.first : ScreenLayout::NO_AREA)
            @primitives.store_var(ACC, ScreenLayout::AREA_COLORS_UP)
          end

          # A scene's own table is no area's.
          def emit_no_area_colors_up
            return unless @layout.screen.walks_areas?

            @emitter.emit_number(ACC, ScreenLayout::NO_AREA)
            @primitives.store_var(ACC, ScreenLayout::AREA_COLORS_UP)
          end

          # Send a scene's background colours as it takes over (see
          # ScreenLayout#assign_tile_banks), the same way an area's go in.
          def emit_send_scene_bg_colors(blob, units, scene)
            emit_no_area_colors_up
            @emitter.emit_load_data_address(ACC, blob)
            emit_send_bg_colors(units, up: scene)
          end

          # Send a table of background colours, an area's as it is walked into or a scene's as it
          # takes over. ACC holds where its table starts. A plain copy, unless this build moves
          # its colour tables — then the table goes in through whatever tint or fade is in
          # force, the same way a scene's sprite colours do, so an area or a scene arrived at on
          # a dark screen arrives dark. It also marks this table as the one a tint reads from now
          # on.
          #
          # A layer that was told `draw_with` reads some of the groups this writes over, so
          # those are written again from the list it is drawing with — through the same tint,
          # which is no change at all when there is none. +up+ is the scene taking over, where it
          # is known (see #emit_recolored_banks).
          def emit_send_bg_colors(units, up: :unknown)
            @primitives.store_var(ACC, BG_TABLE_AT)
            if @palette_tint || bg_restore_banks.any?
              emit_colors_into_bank(BG_PALETTE, units)
              return emit_recolored_banks(up: up)
            end

            @primitives.emit_start_copy_engine(from: Primitives::InRegister.new(ACC), to: BG_PALETTE,
                                               control: units | DMA_ENABLE)
          end

          # Send a scene's sprite colours as it takes over. A plain copy, unless this build moves
          # its colour tables — then the table goes in through whatever tint or fade is in force,
          # the same way a layer's other colours do (see #emit_colors_into_bank), because a
          # plain copy into a screen that is meant to be dark would bring this scene's sprites
          # in at full brightness. It also marks this table as the one to walk from now on.
          #
          # A list of colours that changes has a group in this table, and the table holds the
          # colours the list was declared with. So each such group is written again from the set
          # its list holds now (see #emit_recolored_obj_banks). +scene+ is the one taking over.
          def emit_send_scene_obj_palette(blob, units, scene)
            unless @palette_tint
              emit_record_obj_palette_source(blob)
              @uploads.emit_plain_dma_blob(blob, OBJ_PALETTE, units)
              return emit_changed_obj_lists_again(up: scene)
            end

            @emitter.emit_load_data_address(ACC, blob)
            @primitives.store_var(ACC, OBJ_TABLE_AT)
            emit_colors_into_bank(OBJ_PALETTE, units)
            emit_recolored_obj_banks(up: scene)
          end

          # The same, for a caller that has just put the sprite colours back as they were drawn
          # and walked nothing: the table every scene shows going up again on a change of
          # screen, a scene's own going in by a plain copy. Nothing for a build with no list
          # that changes.
          def emit_changed_obj_lists_again(up:)
            return if @layout.obj_recolor_restore_banks.empty?

            emit_tint_shares_from_state
            emit_recolored_obj_banks(up: up)
          end

          # At power-on, before anything reads them: no list of sprite colours has been told to
          # hold anything, and no tint is in force. Written rather than assumed, since the
          # console makes no promise about what is in its memory when it powers on — and both
          # are read early. A game that starts on a tiled screen and changes screen kind sets
          # its sprites up through the same code a change of screen does, which puts back the
          # set each list holds (see Drawing#emit_objects_again), before the program's own
          # first statement has run. A stale word there would copy sixteen colours from
          # wherever it pointed, and nothing would ever put them right. Every copy of a set
          # goes in through the tint in force, so a build that never tints reads that too.
          # Nothing for a build with no list that changes and no group lent to a list.
          #
          # The same goes for the background groups a layer or the backdrop is drawing from a list
          # (#emit_changed_bg_lists_again): the boot copy of the background colours reads them too.
          def emit_changed_lists_at_power_on
            emit_no_area_colors_up # ...until the screen is set up, which sets which
            # ...and no sprite table is in until one is sent.
            @primitives.store_word_immediate(0, @primitives.var_addr(OBJ_TABLE_AT)) if lists_of_scene_tables?
            lists = @layout.screen.color_lists
            bg_lists = bg_restore_banks.map { |_dest, source_var, *| source_var }.uniq
            return if lists.empty? && @layout.screen.lending.nil? && bg_lists.empty?

            emit_tint_state_init
            @emitter.emit_number(ACC, 0)
            lists.each_value { |list| @primitives.store_var(ACC, list.source_var) }
            bg_lists.each { |source_var| @primitives.store_var(ACC, source_var) }
          end

          # Put back what the background colours' boot copy wrote over. Changing the kind of screen
          # (into a turning one and out again) sends the background colours as the cartridge holds
          # them, so the groups a layer draws from another list, and the backdrop that follows a
          # list, are the declared colours again — and a scene that sends no colours of its own
          # would leave them so until the list next changed. So each is written again from the
          # list it shows now, through the tint in force, as a scene sending its own colours does
          # (#emit_send_bg_colors). Nothing for a game with no such group.
          def emit_changed_bg_lists_again
            return if bg_restore_banks.empty?

            emit_tint_shares_from_state
            emit_recolored_banks
          end

          # Put the set a changing list now holds into the group its sprites read, through
          # whatever tint is in force (see #emit_colors_into_bank for why). +list+ is where the
          # list landed (see ScreenLayout::ChangingColors); the variable it names already holds
          # where the set starts.
          #
          # A list of one scene's table has its group only while that table is the one in, and
          # another table's colours sit there the rest of the time. The scene's pictures can be in
          # memory all that while, so what is asked is which table is in, not which scene's art.
          # So the write waits: the variable is kept either way, and the set goes in as the table
          # is sent (see #emit_send_scene_obj_palette).
          def emit_changed_list_colors(list)
            return emit_list_colors_into(list.group_at, list.source_var) unless list.table

            emit_if_obj_table(list.table) { emit_list_colors_into(list.group_at, list.source_var) }
          end

          # Run the block's code only while the sprite table +blob+ is the one in.
          def emit_if_obj_table(blob)
            skip = @emitter.gensym
            @primitives.load_var(ACC, OBJ_TABLE_AT)
            @emitter.emit_load_data_address(TMP, blob)
            @emitter.emit(ASM.cmp_reg(ACC, TMP))
            @emitter.emit_branch(:bcond, skip, cond: :ne)
            yield
            @emitter.place_label(skip)
          end

          # Put the set a changing list now holds into each group of background colours that follows
          # it (see ScreenLayout::FollowedColors), through whatever tint is in force. The variable
          # +followed+ names already holds where the set starts.
          #
          # A group of a background one scene owns is that background's only while the scene's
          # scenery is up, and holds another scene's colours the rest of the time. So the write
          # waits, as a scene's sprite list does: the variable is kept either way, and the set goes
          # in as the scene sends its background colours (#emit_send_bg_colors), which puts every
          # such group back.
          def emit_followed_list_colors(followed)
            followed.groups.each do |group|
              next emit_list_colors_into(group.group_at, followed.source_var) unless group.scene

              @scene_entry.emit_if_scene_up(:scenery, group.scene) do
                emit_list_colors_into(group.group_at, followed.source_var)
              end
            end
          end

          def emit_list_colors_into(dest, source_var)
            @primitives.load_var(ACC, source_var)
            emit_colors_into_bank(dest, COLORS_IN_A_BANK)
          end

          def initialize(emitter:, primitives:, lowering:, raster:)
            @emitter = emitter
            @primitives = primitives
            @lowering = lowering
            @raster = raster
          end

          attr_writer :uploads, :effects, :scene_entry

          attr_writer :modes

          def layout=(value)
            @layout = value
          end

          # Does this program move a color table at all, and does it fade at all? Both
          # answers decide code that is emitted far from the tint itself — whether the
          # tables have to stay readable in the cartridge, whether boot clears the state
          # variable, whether a fade has to lift a tint that may be in force — so they are
          # worked out once, before anything is emitted.
          #
          # A table is moved by a `tint` on a screen that draws through one, and by a fade
          # that walks the colors rather than taking the display's blend (see IR::Fading).
          # Both land in the same tables and both are remembered in the same state word,
          # which is the display's own "one whole-picture effect at a time" rule.
          #
          # A build that never moves a table must come out byte for byte as it did before
          # any of this existed, which is what every flag here is for.
          def prepare_palette_tint(program, fading:)
            @program_fades = program.walk.any? { |node| node.kind == :fade }
            tints = program.walk.select { |node| node.kind == :tint }
            # A fade that walks the colors is a tint toward black or white, and crosses screens
            # the same way (see ScreenEffects#emit_walked_fade_by_screen_up).
            @tint_crosses_screens = (tints.any? || fading.any_fade_walks_palette?) && @modes.modes_in_use.size > 1
            @palette_tint = tints.any? { |node| palette_screen?(node) } || fading.any_fade_walks_palette? ||
                            @tint_crosses_screens
            @channel_fades = PaletteWalk.channel_fades?(program)
            @only_channel_fades = PaletteWalk.only_channel_fades?(program)
            @darkens = program.walk.any? do |node|
              node.kind == :fade && node.toward == :black && !node.channel_direction && fading.palette_walk?(node)
            end
            @fine = program.walk.any? { |node| %i[tint fade].include?(node.kind) && node.fraction_bits }
            mark_tint_tables_unpacked if @palette_tint
            prepare_screen_backdrops(program)
          end

          # A backdrop a `screen` NAMES, IN A BUILD THAT MOVES ITS COLOUR TABLES. The console keeps
          # its backdrop in the first place of the background colours, and a walk writes that place
          # from the table of colours in force, whose first place is the game's backdrop unless the
          # scene up sends a table of its own. So a scene that names a backdrop and sends no table
          # showed the game's under a tint, and any scene arriving under a tint showed its backdrop
          # as drawn until the tint next moved.
          #
          # So such a build keeps every backdrop a `screen` can name in a table of its own
          # (SCREEN_BACKDROPS), a halfword each, and where in it the one in force is
          # (SCREEN_BACKDROP_AT). A backdrop goes in through the tint in force
          # (#emit_backdrop_through_tint), and it is one more group to put back after whatever
          # writes the background colours again (#bg_restore_banks), as a backdrop that follows a
          # list is (ScreenLayout::BACKDROP_AT).
          #
          # Only a build that walks its tables and names a backdrop has any of it. A backdrop that
          # follows a list is the list's, and no `screen` writes one.
          SCREEN_BACKDROPS = :__screen_backdrops
          SCREEN_BACKDROP_AT = :__screen_backdrop_at

          def prepare_screen_backdrops(program)
            handover = @layout.screen&.handover
            @screen_backdrops = []
            return unless @palette_tint && handover&.backdrops? && !handover.backdrop_follows_list?

            named = program.walk.filter_map { |node| node.backdrop if node.kind == :screen }
            @screen_backdrops = [0, handover.game_backdrop, *named].uniq
            @emitter.data_blobs[SCREEN_BACKDROPS] = @screen_backdrops.pack("v*")
            @layout.blob_codecs[SCREEN_BACKDROPS] = :none # read a colour at a time, by where one is
          end

          # Does a backdrop a `screen` names go in through the tint in force?
          def tints_screen_backdrops? = @screen_backdrops.any?

          # The backdrop +color+ INTO THE FIRST PLACE OF THE BACKGROUND COLOURS, through whatever
          # tint is in force, and kept as the one to put back there.
          def emit_backdrop_through_tint(color)
            @emitter.emit_load_data_address(ACC, SCREEN_BACKDROPS)
            along = @screen_backdrops.index(color) * 2
            @primitives.emit_add_const(ACC, ACC, along, TMP) unless along.zero?
            @primitives.store_var(ACC, SCREEN_BACKDROP_AT)
            emit_colors_into_bank(BG_PALETTE, 1)
          end

          # A painted screen has no backdrop: the first place of its colours is a colour of its
          # picture, which nothing may put a backdrop back over.
          def emit_no_screen_backdrop
            @emitter.emit_number(ACC, 0)
            @primitives.store_var(ACC, SCREEN_BACKDROP_AT)
          end

          # The groups to write again after the background colours are (ScreenLayout
          # #bg_recolor_restore_banks), and last the backdrop a `screen` named, one colour.
          def bg_restore_banks
            banks = @layout.bg_recolor_restore_banks
            tints_screen_backdrops? ? banks + [[BG_PALETTE, SCREEN_BACKDROP_AT, 0, nil, 1]] : banks
          end

          # The steps a walk counts in for this game: 256ths when it asks for a fraction
          # anywhere, thirty-seconds otherwise (see COARSE_WALK).
          def walk_levels = @fine ? FINE_WALK : COARSE_WALK

          # How far the colour sits above the steps in the state word: past the most steps
          # there are.
          def state_shift = (walk_levels << 1).bit_length - 1

          # A walk's steps, from the 256ths a walk means (FadeSteps.steps): exact, since a game
          # walking coarse only ever asks for whole sixteenths.
          def walk_steps(steps) = steps * walk_levels / FINE_WALK

          # The same for an amount the game works out.
          #
          # The Advance's own way, beside Backends::PaletteWalk, which every console without a blend
          # takes. The rules are the same; what differs is how they are counted. A game that asks for
          # no fraction walks in thirty-seconds here, so the steps and the colour fit one state word
          # that a single compare tells is unchanged and a single AND unpacks (#emit_state_steps),
          # and the steps are held to the walk's range in the ARM that packs that word
          # (#emit_tint_word), not before the call as PaletteWalk::Walk#steps holds them.
          def walk_steps_value(amount, fraction_bits)
            return FadeSteps.steps_value(amount, fraction_bits: fraction_bits, walked: true) if @fine

            sixteenths = FadeSteps.steps_value(amount, fraction_bits: nil, walked: false)
            Build.binop(:*, sixteenths, Build.int(COARSE_WALK / FadeSteps::DISPLAY))
          end

          # The steps of the state word in +src+, into +dest+. Thirty-seconds take six bits,
          # which one AND keeps; 256ths take nine, which no AND can keep in one instruction, so
          # the colour is shifted off the top and the steps back down.
          def emit_state_steps(dest, src)
            return @emitter.emit(ASM.and_imm(dest, src, (1 << state_shift) - 1)) unless @fine

            @emitter.emit(ASM.lsl_imm(dest, src, 32 - state_shift))
            @emitter.emit(ASM.lsr_imm(dest, dest, 32 - state_shift))
          end

          # The steps of the state word in +src+, as the display's sixteenths, into ACC.
          def emit_state_steps_in_sixteenths(src)
            emit_state_steps(ACC, src)
            @emitter.emit(ASM.lsr_imm(ACC, ACC, Math.log2(walk_levels / FadeSteps::DISPLAY).to_i))
          end

          # What a fade toward black adds to each channel before the fraction is dropped: one of
          # the walk's steps short of a whole one (see DARKEN). Coarse, that is 31 in each field,
          # which is the masks themselves; fine, 255 in each lane.
          def darken_rb = @fine ? (FINE_WALK - 1) | ((FINE_WALK - 1) << FINE_BLUE_LANE) : RB_MASK
          def darken_g = @fine ? (FINE_WALK - 1) << 5 : G_MASK

          # Red and blue of +color+ as the walk multiplies them: in place coarse, and with blue
          # moved up to its lane fine.
          def blend_lanes(color)
            return color & RB_MASK unless @fine

            (color & RED_MASK) | ((color & BLUE_MASK) << (FINE_BLUE_LANE - 10))
          end

          # The color a fade that counts a channel's steps is written as (see CHANNEL).
          def channel_color(node) = CHANNEL | CHANNEL_KINDS.fetch([node.channel_direction, node.toward])

          def channel_color?(color) = color.anybits?(CHANNEL)

          # The steps of such a fade, as PaletteWalk::ChannelWalk#steps counts them: an Integer
          # where the game wrote the number, and the value that works it out otherwise.
          def channel_steps(node)
            written = @primitives.const_int(node.amount)
            return PaletteWalk.walk_for(node).steps unless written

            number = written.clamp(0, Graphics::Color::CHANNEL_STEPS)
            node.channel_direction == :back_by ? Graphics::Color::CHANNEL_STEPS - number : number
          end

          # A tint left on while the game changes screen. The plain bitmap screen tints through
          # the display's blend and every other screen by walking its color tables, and no
          # tint survives a change: a walked table is sent again as drawn, or has nothing to send
          # to a screen with no table, and the blend reads a color a tiled screen puts its own
          # backdrop in. To the game it is one tint, so a game with more than one screen keeps
          # the tint asked for here, in the same packing as TINT_STATE, and each change of
          # screen puts it back that screen's way (see ScreenEffects#emit_kept_tint_on_entry).
          # Nought is no tint.
          TINT_ASKED = :__tint_asked

          # Does this game tint, or fade by walking its colors (a tint toward black or white),
          # and draw on more than one screen? Only such a game keeps TINT_ASKED, so every other
          # one builds as it did.
          def tint_crosses_screens? = @tint_crosses_screens

          # Keep the tint a statement asks for, worked out the way a walk counts it.
          def emit_remember_tint(color, amount, fraction_bits)
            steps = tint_statement_steps(color, amount, fraction_bits)
            if steps.is_a?(Integer)
              return @primitives.store_word_immediate(tint_state_word(color, steps), @primitives.var_addr(TINT_ASKED))
            end

            emit_tint_word(color, steps)
            @primitives.store_var(TMP, TINT_ASKED)
          end

          # No tint is asked for: at power-on, and wherever a fade takes the tint's place.
          def emit_clear_remembered_tint
            @emitter.emit_number(ACC, 0)
            @primitives.store_var(ACC, TINT_ASKED)
          end

          # Walk this screen's tables to the tint kept in TINT_ASKED, as the screen takes over
          # with its tables just sent as drawn. Nothing when no tint is kept; when one is, the
          # block runs first, for what else the screen has to be told about it.
          def emit_walk_to_kept_tint(mode)
            skip = @emitter.gensym
            @primitives.load_var(ACC, TINT_ASKED)
            @emitter.emit(ASM.cmp_imm(ACC, 0))
            @emitter.emit_branch(:bcond, skip, cond: :eq)
            yield if block_given?
            @primitives.load_var(ACC, TINT_ASKED)
            @primitives.store_var(ACC, TINT_STATE)
            emit_tint_shares_from_state
            tint_tables(mode).each { |blob, dest, units| emit_tint_table(blob, dest, units) }
            emit_recolored_banks
            emit_recolored_obj_banks if walks_obj_table?(mode)
            @emitter.place_label(skip)
          end

          # Does this build move a color table at all? Named for what it asks rather than
          # for this class, because a fade asks it too now and "does it tint" would be the
          # wrong question — what the callers want to know is whether the tables are
          # rewritten while the game runs, whoever is rewriting them.
          def moves_color_table?
            @palette_tint
          end

          # Is any colour written while the game plays: by a tint or fade, or to put a layer's list back?
          def moves_colors_while_playing? = @palette_tint || bg_restore_banks.any?

          # Is the statement on a screen that draws through a color table? The tear-free
          # bitmap screen and the tiled screen both do; the direct-color screen does not,
          # and tints through the display's blend unit instead (ScreenEffects#emit_tint).
          def palette_screen?(node)
            @modes.mode_at(node) != IR::Modes::DIRECT
          end

          # Mix a color into a picture drawn through a color table.
          #
          # Asked for by what it needs rather than by which statement asked, because two
          # statements do: a `tint` names its own color, and a fade that walks the colors
          # is this same walk toward black or white (see ScreenEffects#emit_fade). +color+ is
          # already resolved, +amount+ is the 0-to-100 the author wrote or the game works
          # out, and +mode+ is the screen whose tables are to be moved.
          #
          # The guard comes first and is the whole reason this is affordable. A game
          # writes `tint :red, hurt` on every pass of its loop, and `hurt` is 0 for almost
          # all of them — so the common frame compares one variable, finds nothing has
          # moved, and jumps over the walk entirely.
          def emit_palette_tint(color:, amount:, mode:, fraction_bits: nil)
            # The tint and the fade are one effect: the display can only be told one
            # thing about the whole picture at a time, and the interpreter models the same
            # rule. So asking for a tint puts away whatever fade was in force. A light's
            # darkening is not a fade, and stays.
            @raster.emit_unless_light_holds_blend { @primitives.flip_registers.emit_write(REG_BLDY, 0) } if @program_fades

            done = @emitter.gensym
            asked = tint_statement_steps(color, amount, fraction_bits)
            steps = asked if asked.is_a?(Integer)
            emit_tint_state(color, asked, done) # r0 = the steps, when the game works them out
            emit_tint_shares(color, steps)
            with_walk_kind(channel_color?(color) ? :channel : :share) do
              tint_tables(mode).each { |blob, dest, units| emit_tint_table(blob, dest, units, steps: steps) }
              emit_recolored_banks # ...and put back what those walks wrote over
              emit_recolored_obj_banks if walks_obj_table?(mode)
            end
            @emitter.place_label(done)
          end

          # What a statement's +amount+ asks for in the walk's steps: an Integer where it is written
          # down, and the value that works it out otherwise. A fade that counts a channel's steps is
          # handed those already (#channel_steps).
          def tint_statement_steps(color, amount, fraction_bits)
            return amount if channel_color?(color)

            written = @primitives.const_int(amount)
            return walk_steps(FadeSteps.steps(written, fraction_bits: fraction_bits, walked: true)) if written

            walk_steps_value(amount, fraction_bits)
          end

          # Which sum the walks written in the block are of, where the statement knows: a share of
          # the way (:share) or a channel's steps (:channel). Outside it the state word says as the
          # game runs.
          def with_walk_kind(kind)
            before = @walk_kind
            @walk_kind = kind
            yield
          ensure
            @walk_kind = before
          end

          # Put the tint the game is asking for beside the one already in the table, and
          # jump to +done+ when they are the same.
          #
          # A tint the author wrote down settles to a number of steps while building, so the
          # compare is against a plain number. One the game works out arrives as the value
          # that turns it into the walk's steps as it runs, and r0 carries those steps on to
          # #emit_tint_shares rather than their being worked out twice.
          def emit_tint_state(color, steps, done)
            if steps.is_a?(Integer)
              @primitives.load_var(ACC, TINT_STATE)
              @emitter.emit_number(TMP, tint_state_word(color, steps))
              @emitter.emit(ASM.cmp_reg(ACC, TMP))
              @emitter.emit_branch(:bcond, done, cond: :eq)
              @primitives.store_var(TMP, TINT_STATE)
              @emitter.emit_number(ACC, steps)
              return
            end

            emit_tint_word(color, steps)
            @primitives.load_var(ACC, TINT_STATE)
            @emitter.emit(ASM.cmp_reg(ACC, TMP))
            @emitter.emit_branch(:bcond, done, cond: :eq)
            @primitives.store_var(TMP, TINT_STATE)
            @emitter.emit(ASM.mov_reg(ACC, TINT_STEPS))
          end

          def tint_state_word(color, steps)
            steps.zero? ? 0 : (color << state_shift) | steps
          end

          # The same word for steps the game works out: r1 holds it after, and the steps are
          # left in r0 and kept in TINT_STEPS.
          def emit_tint_word(color, steps)
            @lowering.value(steps)
            @effects.emit_clamp_blend_steps(walk_levels)
            @emitter.emit(ASM.mov_reg(TINT_STEPS, ACC))                      # kept while the state is compared
            @emitter.emit_number(TMP, color << state_shift)
            @emitter.emit(ASM.orr_reg(TMP, TMP, ACC))                        # r1 = the state asked for
            @emitter.emit(ASM.cmp_imm(ACC, 0))
            @emitter.emit(ASM.mov_imm_cond(:eq, TMP, 0))                     # ...but no tint is one state
          end

          # Everything the walk needs that is the same for every entry: the masks, how
          # much of an original survives, and the tint color's own share of the answer.
          #
          # The color's share is worked out once here rather than per entry, which is what
          # makes the inner loop as short as it is — the color does not change while a
          # table is being walked, so neither does what it contributes.
          #
          # It is kept unshifted, still multiplied up, because that is what makes the
          # rounding right: the display adds the two shares and drops the fraction once,
          # from the sum. Dropping it from each share first can land a whole step lower.
          #
          # r0 holds the steps on the way in; +steps+ is them again when they were written
          # down, and nil when the game works them out.
          def emit_tint_shares(color, steps)
            return emit_channel_shares(color) if channel_color?(color)

            @emitter.emit_number(TINT_RB, RB_MASK) unless @fine
            @emitter.emit_number(TINT_G, G_MASK)
            @emitter.emit_number(TINT_KEEP, walk_levels)
            @emitter.emit(ASM.sub_reg(TINT_KEEP, TINT_KEEP, ACC)) # every step of the walk, less the tint's

            darken = color == DARKEN
            if steps
              @emitter.emit_number(TINT_ADD, (blend_lanes(color) * steps) + (darken ? darken_rb : 0))
              return @emitter.emit_number(TINT_ADD_G, ((color & G_MASK) * steps) + (darken ? darken_g : 0))
            end

            @emitter.emit_number(TMP, blend_lanes(color))
            @emitter.emit(ASM.mul(TINT_ADD, TMP, ACC))
            @emitter.emit_number(TMP, color & G_MASK)
            @emitter.emit(ASM.mul(TINT_ADD_G, TMP, ACC))
            return unless darken

            emit_darken_rounding # ...rounded the display's way
          end

          # What a walk by a channel's steps holds for the whole table, for a statement that knows
          # which of the four fades it is. r0 holds the steps. TINT_KEEP takes the steps in all
          # three places less the spare bits, so one SUB sets those bits and takes the steps; it is
          # below nought, which is how a routine called from anywhere tells this walk from a
          # share's.
          def emit_channel_shares(color)
            emit_channel_steps_held
            if color.anybits?(CHANNEL_ADD_BACK)
              @emitter.emit_number(TMP, COLOR_ONES)
              @emitter.emit(ASM.mul(TINT_RB, TMP, ACC))
            else
              @emitter.emit_number(TINT_RB, 0)
            end
            @emitter.emit_number(TINT_ADD, color.anybits?(CHANNEL_TURNED) ? 0x7FFF : 0)
          end

          # The same, from the kind in the state word, in TINT_STEPS: the two masks are made with no
          # branch from its two low bits.
          def emit_channel_shares_from_state
            emit_channel_steps_held
            @emitter.emit_number(TMP, COLOR_ONES)
            @emitter.emit(ASM.mul(TINT_RB, TMP, ACC))
            @emitter.emit(ASM.lsl_imm(TMP, TINT_STEPS, 31)) # CHANNEL_ADD_BACK, in every bit
            @emitter.emit(ASM.asr_imm(TMP, TMP, 31))
            @emitter.emit(ASM.and_reg(TINT_RB, TINT_RB, TMP))
            @emitter.emit(ASM.lsl_imm(TMP, TINT_STEPS, 30)) # CHANNEL_TURNED, in every bit
            @emitter.emit(ASM.asr_imm(TMP, TMP, 31))
            @emitter.emit(ASM.lsr_imm(TINT_ADD, TMP, 17))   # ...the fifteen of a color
          end

          def emit_channel_steps_held
            @emitter.emit_number(TMP, CHANNEL_ONES)
            @emitter.emit(ASM.mul(TINT_KEEP, TMP, ACC))
            @emitter.emit_number(TINT_G, CHANNEL_SPARE_BITS)
            @emitter.emit(ASM.sub_reg(TINT_KEEP, TINT_KEEP, TINT_G))
            @emitter.emit_number(TINT_ADD_G, CHANNEL_FIELDS)
          end

          # The color in r0 moved by a channel's steps, back into r0 (the class comment says how).
          # A halfword is stored, so what is left above bit 15 is dropped there.
          def emit_channel_color
            @emitter.emit(ASM.eor_reg(ACC, ACC, TINT_ADD))              # turned over, or as it is
            @emitter.emit(ASM.orr_reg_lsl(ACC, ACC, ACC, 16))
            @emitter.emit(ASM.and_reg(ACC, ACC, TINT_ADD_G))            # the channels spread apart
            @emitter.emit(ASM.sub_reg(ACC, ACC, TINT_KEEP))             # spare bits set, steps taken
            @emitter.emit(ASM.and_reg(TMP, ACC, TINT_G))                # the spare bits that are left
            @emitter.emit(ASM.sub_reg_lsr(TMP, TMP, TMP, 5))            # ...each as five ones under it
            @emitter.emit(ASM.and_reg(ACC, ACC, TMP))                   # a channel below nought is nought
            @emitter.emit(ASM.orr_reg_lsr(ACC, ACC, ACC, 16))           # green back between the others
            @emitter.emit(ASM.add_reg(ACC, ACC, TINT_RB))               # the steps back, or nothing
            @emitter.emit(ASM.eor_reg(ACC, ACC, TINT_ADD))
          end

          # Add a fade toward black's rounding to the color's shares (see #darken_rb). Coarse,
          # the masks the walk holds are the rounding; fine, it is loaded.
          def emit_darken_rounding(cond: nil)
            unless @fine
              @emitter.emit(add_shares(TINT_ADD, TINT_RB, cond))
              @emitter.emit(add_shares(TINT_ADD_G, TINT_G, cond))
              return
            end

            @emitter.emit_number(TMP, darken_rb)
            @emitter.emit(add_shares(TINT_ADD, TMP, cond))
            @emitter.emit_number(TMP, darken_g)
            @emitter.emit(add_shares(TINT_ADD_G, TMP, cond))
          end

          def add_shares(share, rounding, cond)
            cond ? ASM.add_reg_cond(cond, share, share, rounding) : ASM.add_reg(share, share, rounding)
          end

          # Walk one color table: read each original from the cartridge, blend it, write
          # it where the display reads colors from.
          #
          # The blend is the same arithmetic the display's own unit does, and the same the
          # interpreter does — each channel takes its share of the original and its share
          # of the color, the two are added, and only then is the fraction dropped.
          # Doing it channel by channel would be three times this; masking red and blue
          # together (they sit far enough apart that a multiply cannot run one into the
          # other, and neither can the sum) does two of them in one multiply.
          #
          # A tint at full keeps nothing of any original, so every colour of the table comes to the
          # one answer, and one fill by the copy engine puts it everywhere for what the walk spends
          # on a handful of colours. That is the tint that has to be quick. A pass starts well into
          # the gap between frames, since the sprites and the mixer go first, and a table of hundreds
          # of colours walked from the cartridge can run on past the top of the picture. One
          # tint step a frame hides that. A jump, such as a screen gone white coming back from
          # black as a scene takes over, shows the old colours on the lines drawn meanwhile.
          #
          # +steps+ is how far the tint goes, where the author wrote it down: a build then emits
          # only the half it needs. Nil when the game works it out.
          def emit_tint_table(blob_name, dest, units, steps: nil)
            if @walk_kind == :channel || @only_channel_fades # no steps bring every color to one answer
              emit_table_source(TINT_SRC, blob_name)
              return emit_blend_run(dest, units)
            end
            return emit_tint_table_fill(dest, units) if steps == walk_levels

            walk = @emitter.gensym
            done = @emitter.gensym
            unless steps
              @emitter.emit(ASM.cmp_imm(TINT_KEEP, 0))
              @emitter.emit_branch(:bcond, walk, cond: :ne)
              emit_tint_table_fill(dest, units)
              @emitter.emit_branch(:b, done)
            end
            @emitter.place_label(walk)
            emit_table_source(TINT_SRC, blob_name)
            emit_blend_run(dest, units)
            @emitter.place_label(done)
          end

          # Every colour of a table the one a tint at full comes to.
          def emit_tint_table_fill(dest, units)
            @emitter.emit_number(ACC, 0)
            emit_blended_color
            @primitives.store_var(ACC, Primitives::FILL_SCRATCH)
            @primitives.emit_start_copy_engine(from: @primitives.var_addr(Primitives::FILL_SCRATCH), to: dest,
                                               control: units | DMA_ENABLE | DMA_SRC_FIXED)
          end

          # Point +reg+ at a table's originals: the sprite table the console is holding now,
          # when scenes take turns with it, and otherwise the one table there is.
          def emit_table_source(reg, blob_name)
            if blob_name == @layout.obj_palette_blob && scene_obj_tables?
              @primitives.load_var(reg, OBJ_TABLE_AT)
            elsif blob_name == BG_SHARED_PAL && @layout.bg_tables_take_turns?
              @primitives.load_var(reg, BG_TABLE_AT)
            else
              @emitter.emit_load_data_address(reg, blob_name)
            end
          end

          # The walk itself, from wherever TINT_SRC has been pointed. Two things are read
          # through it: the tables a screen draws through, and the list of colours a layer
          # that can be recoloured is drawing from (see #emit_colors_into_bank).
          def emit_blend_run(dest, units)
            @emitter.emit_number(TINT_DST, @primitives.palette_written_at(dest)) if dest # nil: the caller has put it there
            @primitives.emit_add_const(TINT_END, TINT_SRC, units * 2, ACC)

            return emit_walk_loop { emit_blended_color } if !@channel_fades || @walk_kind == :share
            # A game with no other fade and no tint has this one loop and no other.
            return emit_walk_loop { emit_channel_color } if @walk_kind == :channel || @only_channel_fades

            # Called with the shares of either kind in the registers: TINT_KEEP tells which.
            channel = @emitter.gensym
            done = @emitter.gensym
            @emitter.emit(ASM.cmp_imm(TINT_KEEP, 0))
            @emitter.emit_branch(:bcond, channel, cond: :lt)
            emit_walk_loop { emit_blended_color }
            @emitter.emit_branch(:b, done)
            @emitter.place_label(channel)
            emit_walk_loop { emit_channel_color }
            @emitter.place_label(done)
          end

          # Each original of the run read, changed in r0 by the block, and written.
          def emit_walk_loop
            top = @emitter.gensym
            @emitter.place_label(top)
            @emitter.emit(ASM.load_halfword(ACC, TINT_SRC))        # r0 = the original color
            yield
            @emitter.emit(ASM.store_halfword(ACC, TINT_DST))
            @emitter.emit(ASM.add_imm(TINT_SRC, TINT_SRC, 2))
            @emitter.emit(ASM.add_imm(TINT_DST, TINT_DST, 2))
            @emitter.emit(ASM.cmp_reg(TINT_SRC, TINT_END))
            @emitter.emit_branch(:bcond, top, cond: :ne)
          end

          # The color in r0, blended, back into r0.
          def emit_blended_color
            @fine ? emit_fine_red_and_blue : emit_coarse_red_and_blue
            @emitter.emit(ASM.and_reg(ACC, ACC, TINT_G))
            @emitter.emit(ASM.mul(ACC, TINT_KEEP, ACC))            # ...then green
            @emitter.emit(ASM.add_reg(ACC, ACC, TINT_ADD_G))
            @emitter.emit(ASM.lsr_imm(ACC, ACC, @fine ? FINE_SHIFT : COARSE_SHIFT))
            @emitter.emit(ASM.and_reg(ACC, ACC, TINT_G))
            @emitter.emit(ASM.add_reg(ACC, ACC, TMP))
          end

          # The red and blue of the color in r0, blended, into TMP where they sit in a color.
          def emit_coarse_red_and_blue
            @emitter.emit(ASM.and_reg(TMP, ACC, TINT_RB))
            @emitter.emit(ASM.mul(TMP, TINT_KEEP, TMP))            # red and blue, both at once
            @emitter.emit(ASM.add_reg(TMP, TMP, TINT_ADD))         # + the color's share, before the drop
            @emitter.emit(ASM.lsr_imm(TMP, TMP, COARSE_SHIFT))
            @emitter.emit(ASM.and_reg(TMP, TMP, TINT_RB))
          end

          # The same in 256ths: blue moved up to its lane (FINE_BLUE_LANE) so one multiply still
          # does both, and each taken out of its lane and put back where it sits in a color.
          def emit_fine_red_and_blue
            @emitter.emit(ASM.and_imm(TMP, ACC, RED_MASK))
            @emitter.emit(ASM.and_imm(TINT_RB, ACC, BLUE_MASK))
            @emitter.emit(ASM.orr_reg_lsl(TMP, TMP, TINT_RB, FINE_BLUE_LANE - 10))
            @emitter.emit(ASM.mul(TMP, TINT_KEEP, TMP))            # red and blue, both at once
            @emitter.emit(ASM.add_reg(TMP, TMP, TINT_ADD))         # + the color's share, before the drop
            @emitter.emit(ASM.and_imm(TINT_RB, TMP, BLUE_MASK >> 10 << (FINE_BLUE_LANE + FINE_SHIFT)))
            @emitter.emit(ASM.and_imm(TMP, TMP, RED_MASK << FINE_SHIFT))
            @emitter.emit(ASM.lsr_imm(TMP, TMP, FINE_SHIFT))
            @emitter.emit(ASM.add_reg_lsr(TMP, TMP, TINT_RB, FINE_BLUE_LANE + FINE_SHIFT - 10))
          end

          # Put a layer's other colours into the group its tiles read, through whatever tint
          # is in force. ACC holds where the list starts on the way in; +dest+ is where that
          # group of sixteen sits in the table.
          #
          # Why it goes through the tint rather than straight in. Two things write this one
          # table, and a game can do both: a tint moves every colour the game declared, and a
          # layer told `draw_with` replaces sixteen of them. A plain copy would put full
          # brightness back into the middle of a screen that is meant to be dark — one layer
          # glowing through a fade. With no tint in force the arithmetic is the identity
          # (keep every step of the walk, add nothing), so a game that never tints pays a few
          # instructions on a frame where the colours changed and nothing else.
          def emit_colors_into_bank(dest, units)
            @emitter.emit(ASM.mov_reg(TINT_SRC, ACC))
            emit_tint_shares_from_state
            emit_blend_run(dest, units)
          end

          # The same, for a caller that has already put where the group sits in TINT_DST, which
          # working out the tint's shares leaves alone: one copy serving several groups.
          def emit_colors_into_bank_held(units) = emit_colors_into_bank(nil, units)

          # ...and the other half of the same agreement: once a tint has walked the tables,
          # the entries it has just written over a recoloured layer's group are the colours
          # that layer was drawn in, which is not what it is being drawn with. So each such
          # group is written again, from the list it is really showing.
          #
          # The groups (#bg_restore_banks) are (where the group sits, the variable holding
          # where its layer's current version starts, how far along that version this group's
          # list is, the layer's scene) — nought in that variable meaning the layer has never been
          # told anything, where the tables already hold the right colours.
          #
          # A layer a scene owns has its group only while that scene is up: another scene's
          # colours sit there the rest of the time, and writing the layer's list over them would
          # recolour that scene's tiles. +up+ is the scene known to be the one up here — the one
          # taking over — and its layers and the ones every scene shows are written; with +up+
          # unknown, as in a tint, a scene's layer is written only while its scenery is the one
          # up.
          #
          # Written once and called. Every tint the game writes, and every area or screen that
          # sends its colours, puts these groups back, and each group is a check and a walk of its
          # own: written out at each of them, a layer of six borrowed lists was most of the code of
          # a game that tints in a few places, and enough to push the routine that runs every
          # frame out of the console's quick memory. So it is a routine (RECOLORED_BANKS_ROUTINE)
          # and this is the call. The tint's shares are in their registers already, and the
          # routine reads them as the walk written out here did.
          #
          # A scene's arrival calls it too. It knows the scene taking over before the note of
          # whose scenery is up records it, so the routine is told whose layers to write in a
          # variable of its own (RECOLORED_SCENE_UP): the note's copy, or the scene arriving.
          # Written out there instead, a scene of many borrowed lists put them all in the gap
          # between frames, where the routine that walks into an area runs.
          def emit_recolored_banks(up: :unknown)
            return emit_recolored_banks_of(bg_restore_banks, up) unless recolored_banks_routine?

            emit_recolored_scene_up(up) if recolored_banks_by_scene?
            @lowering.statement(Build.call(RECOLORED_BANKS_ROUTINE))
          end

          # Tell that routine whose layers to write: the scene +up+, or with it unknown the one the
          # note names.
          def emit_recolored_scene_up(up)
            entry = @scene_entry
            return entry.emit_marker_copy_into(RECOLORED_SCENE_UP, :scenery) if up == :unknown

            entry.emit_scene_number_into(RECOLORED_SCENE_UP, up)
          end

          # The routine's name and whether this build has it: only one with a group to put back.
          RECOLORED_BANKS_ROUTINE = :__recolored_banks
          def recolored_banks_routine? = bg_restore_banks.any?

          # The scene whose layers' groups that routine writes, when some layer is a scene's own.
          RECOLORED_SCENE_UP = :_recolored_scene_up
          def recolored_banks_by_scene? = bg_restore_banks.any? { |entry| entry[3] }

          # The body of that routine.
          def emit_recolored_banks_routine
            emit_recolored_banks_of(bg_restore_banks, :unknown, scene_up_in: RECOLORED_SCENE_UP)
          end

          # The same agreement for sprites: a list of sprite colours that changes has a group of
          # its own, and whatever has just rewritten the sprite colours — a tint's walk, a scene
          # sending its table — put the colours the list was declared with there. So each such
          # group is written again from the set its list holds now. A list of one scene's table is
          # written only while that table is in. +up+ is the scene whose table has just been sent,
          # nil where the table every screen shows has, and :unknown otherwise.
          def emit_recolored_obj_banks(up: :unknown)
            sent = @layout.screen.scene_send(up).obj_palette unless up.nil? || up == :unknown
            @layout.obj_recolor_restore_banks.each do |dest, source_var, along, table|
              if table && up == :unknown
                emit_if_obj_table(table) { emit_recolored_bank(dest, source_var, along) }
              elsif !table || table == sent
                emit_recolored_bank(dest, source_var, along)
              end
            end
          end

          # A group is sixteen colours unless it gives how many (the backdrop is one).
          # A group of a layer that walks between areas names which area it is the layer's in (see
          # ScreenLayout#walking_restore_banks), and is written only while that area is up.
          # +scene_up_in+ is a variable naming the scene up in place of the note.
          def emit_recolored_banks_of(banks, up, scene_up_in: SceneEntry::MARKERS.fetch(:scenery))
            banks.each do |dest, source_var, along, scene, units = COLORS_IN_A_BANK, area = nil|
              next if scene && up != :unknown && scene != up

              if scene && up == :unknown
                @scene_entry.emit_if_var_names_scene(scene_up_in, scene) do
                  emit_recolored_bank(dest, source_var, along, units, area)
                end
              else
                emit_recolored_bank(dest, source_var, along, units, area)
              end
            end
          end

          # Write one recoloured layer's group again from the list it is showing.
          def emit_recolored_bank(dest, source_var, along, units = COLORS_IN_A_BANK, area = nil)
            past = @emitter.gensym
            if area
              @primitives.load_var(TINT_SRC, area.set_var)
              @emitter.emit(ASM.cmp_imm(TINT_SRC, area.set))
              @emitter.emit_branch(:bcond, past, cond: :ne)
              @primitives.load_var(TINT_SRC, ScreenLayout::AREA_COLORS_UP)
              @emitter.emit(ASM.cmp_imm(TINT_SRC, area.area_number))
              @emitter.emit_branch(:bcond, past, cond: :ne)
            end
            @primitives.load_var(TINT_SRC, source_var)
            @emitter.emit(ASM.cmp_imm(TINT_SRC, 0))
            @emitter.emit_branch(:bcond, past, cond: :eq)
            @emitter.emit(ASM.add_imm(TINT_SRC, TINT_SRC, along)) unless along.zero?
            emit_blend_run(dest, units)
            @emitter.place_label(past)
          end

          # The backdrop follows the list +node+ is telling to hold another set (see
          # ScreenLayout::BackdropColors): the colour the backdrop is in that set goes into the first
          # place of the background colours, through whatever tint is in force, as the list's own
          # colours go into their group. Where it was read from is kept, so whatever writes the
          # background colours again (a tint's walk, a scene sending its own) puts it back after
          # (#emit_recolored_banks). Nothing for any other list.
          #
          # A number naming none of the sets is the colour the list was declared with, last in the
          # blob, as SpriteDrawing#emit_color_list_holds picks a set.
          def emit_backdrop_held(node)
            backdrop = @layout.screen&.backdrop_colors
            return unless backdrop&.name == node.name

            @lowering.value(node.which)
            @emitter.emit_number(TMP, backdrop.count)
            @emitter.emit(ASM.cmp_reg(ACC, TMP))
            @emitter.emit(ASM.mov_reg_cond(:hs, ACC, TMP))
            @emitter.emit(ASM.lsl_imm(TMP, ACC, 1)) # a colour is two bytes
            @emitter.emit_load_data_address(ACC, backdrop.blob)
            @emitter.emit(ASM.add_reg(ACC, ACC, TMP))
            @primitives.store_var(ACC, ScreenLayout::BACKDROP_AT)
            emit_colors_into_bank(BG_PALETTE, 1)
          end

          # A group of colours a layer's tiles draw from holds sixteen of them.
          COLORS_IN_A_BANK = 16

          # The shares (see #emit_tint_shares) worked out from the tint the table is already
          # holding rather than from one being asked for now — for the caller that has no
          # tint statement in front of it. The state packs the colour above the steps, and
          # nought means the table holds the originals, which comes out as the identity.
          def emit_tint_shares_from_state
            @primitives.load_var(ACC, TINT_STATE)
            @emitter.emit(ASM.lsr_imm(TINT_STEPS, ACC, state_shift))  # the colour
            emit_state_steps(ACC, ACC)                                  # ...and the steps
            return emit_percentage_shares_from_state unless @channel_fades
            return emit_channel_shares_from_state if @only_channel_fades

            channel = @emitter.gensym
            done = @emitter.gensym
            @emitter.emit(ASM.tst_imm(TINT_STEPS, CHANNEL))
            @emitter.emit_branch(:bcond, channel, cond: :ne)
            emit_percentage_shares_from_state
            @emitter.emit_branch(:b, done)
            @emitter.place_label(channel)
            emit_channel_shares_from_state
            @emitter.place_label(done)
          end

          # The shares of a walk by a share of the way, its color in TINT_STEPS and its steps in r0.
          def emit_percentage_shares_from_state
            @emitter.emit_number(TINT_RB, RB_MASK) unless @fine
            @emitter.emit_number(TINT_G, G_MASK)
            @emitter.emit_number(TINT_KEEP, walk_levels)
            @emitter.emit(ASM.sub_reg(TINT_KEEP, TINT_KEEP, ACC))
            if @fine
              @emitter.emit(ASM.and_imm(TMP, TINT_STEPS, RED_MASK))
              @emitter.emit(ASM.and_imm(TINT_RB, TINT_STEPS, BLUE_MASK))
              @emitter.emit(ASM.orr_reg_lsl(TMP, TMP, TINT_RB, FINE_BLUE_LANE - 10))
            else
              @emitter.emit(ASM.and_reg(TMP, TINT_STEPS, TINT_RB))
            end
            @emitter.emit(ASM.mul(TINT_ADD, TMP, ACC))
            @emitter.emit(ASM.and_reg(TMP, TINT_STEPS, TINT_G))
            @emitter.emit(ASM.mul(TINT_ADD_G, TMP, ACC))
            return unless @darkens

            # A fade toward black in force rounds the display's way (see DARKEN). Only a build
            # that walks one pays for it.
            @emitter.emit(ASM.tst_imm(TINT_STEPS, DARKEN))
            emit_darken_rounding(cond: :ne)
          end

          # The color tables a screen draws through, as (blob, where the display reads it,
          # how many entries). The tear-free screen has one; a tiled screen has one for
          # the scenery and one for the sprites. Asked per screen because a program whose
          # scenes cross the two puts a different table in the same place on each switch,
          # so tinting must move the one the screen in force is actually reading.
          def tint_tables(mode)
            return [[PALETTE_BLOB, BG_PALETTE, @layout.palette.size]] if mode == IR::Modes::BUFFERED && @layout.palette

            tables = []
            tables << [BG_SHARED_PAL, BG_PALETTE, @layout.bg_shared.palette_units] if @layout.bg_shared
            tables << [@layout.obj_palette_blob, OBJ_PALETTE, @layout.obj_palette_units] if @layout.obj_palette_blob
            tables
          end

          # Is the sprite colour table one of the tables a tint on this screen moves?
          def walks_obj_table?(mode)
            tint_tables(mode).any? { |blob, _dest, _units| blob == @layout.obj_palette_blob }
          end

          # Every table this build has, whichever screen reads it.
          def all_tint_tables
            (tint_tables(IR::Modes::BUFFERED) + tint_tables(IR::Modes::TILED)).uniq
          end

          # How many colors each screen draws through — what a tint on that screen has to
          # move, and so what the cost model charges for one. This build knows the answer
          # exactly, because it is the thing that built the tables; nothing else does, so
          # it is handed over rather than worked out twice (see CostModel#palette_entries).
          def palette_entries
            [IR::Modes::BUFFERED, IR::Modes::TILED].to_h do |mode|
              [mode, tint_tables(mode).sum { |_blob, _dest, units| units }]
            end
          end

          # Put the color tables back exactly as they were drawn.
          #
          # This is what a fade does on a table-drawn screen when a tint may be in force,
          # for the same reason the tint clears the fade: the display holds one
          # whole-picture effect at a time. Nothing has to be blended to undo a tint — the
          # originals are still in the cartridge — so this is the same copy the program
          # made at boot, guarded by the same compare so a game that is not tinting pays
          # only for it.
          def emit_lift_palette_tint(mode)
            skip = @emitter.gensym
            @primitives.load_var(ACC, TINT_STATE)
            @emitter.emit(ASM.cmp_imm(ACC, 0))
            @emitter.emit_branch(:bcond, skip, cond: :eq)
            @emitter.emit_number(ACC, 0)
            @primitives.store_var(ACC, TINT_STATE)
            tint_tables(mode).each { |blob, dest, units| emit_restore_palette_table(blob, dest, units) }
            emit_changed_obj_lists_again(up: :unknown) if walks_obj_table?(mode)
            # The copy put the declared colours back over every group the game has written since
            # (#bg_restore_banks): a layer drawn with another list, one that follows a list the
            # game changes, the backdrop. Those are written again, with no tint in force now.
            emit_changed_bg_lists_again if walks_bg_table?(mode)
            @emitter.place_label(skip)
          end

          # Is the table of background colours every layer shares one a tint on this screen moves?
          def walks_bg_table?(mode)
            tint_tables(mode).any? { |blob, _dest, _units| blob == BG_SHARED_PAL }
          end

          # Copy a table's originals back into place, from wherever #emit_table_source finds them.
          def emit_restore_palette_table(blob, dest, units)
            # A table that takes turns is put back from the one in place now — a scene's sprite
            # colours, or the area a game walked into — never from the one at power-on.
            taking_turns = (blob == @layout.obj_palette_blob && scene_obj_tables?) ||
                           (blob == BG_SHARED_PAL && @layout.bg_tables_take_turns?)
            return @uploads.emit_plain_dma_blob(blob, dest, units) unless taking_turns

            emit_table_source(ACC, blob)
            @primitives.emit_start_copy_engine(from: Primitives::InRegister.new(ACC), to: dest,
                                               control: units | DMA_ENABLE)
          end

          # A packed table cannot be read entry by entry, so a build that tints keeps its
          # color tables as plain halfwords in the cartridge. Marking them here, before
          # anything uploads them, is what stops the packer touching them (see
          # BlobUpload#pack_blob, which packs a blob the first time it is uploaded and
          # remembers the answer). Only a build that tints pays the few bytes.
          def mark_tint_tables_unpacked
            all_tint_tables.each { |blob, _dest, _units| @layout.blob_codecs[blob] = :none }
          end

          # The color tables hold what the author drew when the program starts, so the
          # remembered tint starts at nothing. Written rather than assumed: the console
          # makes no promise about what is in its memory when it powers on, and a stale
          # value here would make the first tint of the game do nothing at all.
          def emit_tint_state_init
            @emitter.emit_number(ACC, 0)
            @primitives.store_var(ACC, TINT_STATE)
          end

          # A table has just been (re)uploaded from the cartridge, so whatever tint was in
          # it is gone. Called wherever a program puts its colors back — the boot upload,
          # and each entry into a scene whose screen re-uploads its own.
          def emit_tint_reset_if_tinting
            emit_tint_state_init if @palette_tint
          end
        end
      end
    end
  end
end
