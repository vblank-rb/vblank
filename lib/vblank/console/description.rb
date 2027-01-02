# frozen_string_literal: true

require_relative "hardware"
require_relative "speaker_output"
require_relative "dos_hardware"
require_relative "genesis_hardware"

module VBlank
  module Console
    # The save memory an Advance cartridge can carry: a 512-byte EEPROM, an 8K EEPROM, 32K of battery-backed memory,
    # or 64K or 128K of flash (IR::SaveLayout says what each keeps where).
    ADVANCE_SAVE_MEMORIES = Ractor.make_shareable([[0.5, :eeprom], [8, :eeprom], [32, :battery], [64, :flash], [128, :flash]])

    # A plain Super Nintendo cartridge's: 32K of battery-backed RAM. One with a Super FX chip keeps
    # 64K, the whole of the second bank of the chip's RAM (Cartridge::SNESROM::SUPER_FX).
    SNES_PLAIN_SAVE_MEMORIES = Ractor.make_shareable([[32, :battery]])
    SNES_SUPER_FX_SAVE_MEMORIES = Ractor.make_shareable([[64, :battery]])

    # A Genesis cartridge's: 32K of battery-backed RAM on the odd bytes of the cartridge's address space
    # past the first 2 MB (Genesis::Runtime::Saving).
    GENESIS_SAVE_MEMORIES = Ractor.make_shareable([[32, :battery]])

    # A DOS game's: a file beside the program. 32K, or 64K or 128K where the game names that size.
    # Records that do not fit 32K get a file as big as they need (Description#save_memory_by_need).
    DOS_SAVE_MEMORIES = Ractor.make_shareable([[32, :battery], [64, :file], [128, :file]])

    # What a console is, as far as a game can tell: how big its screen is, which buttons it has, how
    # many sprites it shows, and which of the picture's tricks it can do at all. The builder, the
    # build checks and the interpreter read these, so a game is laid out, checked and played for the
    # screen it will be shown on.
    #
    # It holds nothing about how the console is driven — register addresses, memory, the processor —
    # which is each lowering's own business (Console::Hardware is the Advance's). A program carries
    # the name of the console it was built for, and anything that reads it asks
    # Program#described_console.
    #
    # +name+ is how a game and the command line name it (:gba), +title+ how a person does.
    # +screen_width+ and +screen_height+ are in pixels. +buttons+ are the ones it has, in the
    # order IR::Buttons names them, and +controllers+ how many of them a game can read at once
    # (`held(:left, player: 2)`). +sprites+ is how many it can show at once, and +sprite_places+
    # how many a game can keep places for: more than it shows where a cartridge keeps a bigger
    # copy of its table and puts the sprites showing into the console's each frame, as the
    # Advance's does (Backends::GBA::SpriteDrawing::HeldTable), and the same where it does not.
    # +sprites_a_row+ is how many pieces of sprites, eight pixels wide, it draws on one row of the
    # screen before it leaves the rest of that row's out, or nil where the build does not count
    # them. +sprite_pieces_drawn_a_line+ is how many entries of the console's sprite table every
    # backend draws on one line of the screen, or nil where none counts them: the first that many the
    # table holds there, front-most first, and the rest are left out of that line alone
    # (Backends::SpriteLines). Of those, +sprite_slivers_drawn_a_line+ is how many slivers eight
    # pixels wide the console fetches, starting from the entry furthest back (the Super Nintendo's
    # 34), and +sprite_pixels_drawn_a_line+ how many pixels it draws, starting from the front, each
    # entry spending its whole width (the Genesis's 320); either is nil where it counts no such thing.
    # +text_sprite_width+ is how wide a sprite the words written in a game are drawn in on a tiled
    # screen (Builder::Text), or nil where each letter is a sprite of its own.
    # +sprite_piece_shape+ is what one entry of its table draws, which is how a picture is cut into
    # entries: :small, a square of 8×8 (or 8×16, as a game asks); :squares, those or squares of 16×16;
    # :rectangles, up to four squares of 8×8 across and four down (Backends::SpriteLines.picture_places).
    # +sprite_pieces_drawn_a_screen+ is how many of those pieces its sprite table holds, or nil where
    # every backend draws every sprite: the table is filled with each piece on the screen from the end
    # +sprite_table_filled_from+ names (:front, front-most first, or :back), and a piece that finds it
    # full is left out of every line (Backends::SpriteLines). +lowering_warns_of_full_sprite_table+
    # marks a console whose lowering warns as it builds that the table can fill (the Super
    # Nintendo's), so the check before it tells only of a table that is sure to.
    # +backgrounds+ is how many tiled layers it stacks, +turning_backgrounds+ how many of
    # them can turn and resize, and +backgrounds_beside_turning+ how many still scroll on a screen
    # where one turns. +bar_is_a_background+ marks whether a status bar is one of those layers, or a
    # layer the console keeps beside them. +layer_for_held_rows+ marks a console with one layer more
    # than +backgrounds+, of fewer colours, for one background shown on some rows only: a status bar,
    # or a background kept above a row (Nodes::Background#held_to_rows?). The Super Nintendo's third
    # layer of mode 1 is one, and Checks::TooManyBackgroundLayers counts such a background apart. +bar_shares_display+ marks whether the bar takes a part of the
    # display something else needs as well (a window the Advance's lights use, the memory the Color's
    # painted screen keeps its picture in), which Checks::StatusBarCannotShare asks about; where it is
    # false the bar is a picture drawn like any other. +turning_sprites+ marks whether a sprite can turn and resize.
    # +sprite_sizes+ is the sizes one sprite of the console is drawn at whole, in pixels across and
    # down, which a picture the game paints from a list has to be; nil where its build draws every
    # sprite's picture in pieces of 8×8, so such a picture can be any size in whole pieces.
    # +tile_planes+ is how many bit planes the console keeps a tile in, which a list a game paints
    # in the console's own form (`console_format: true`) holds as they are: eight bytes a plane, a
    # row's two planes side by side and the second pair after the first. nil where the console
    # keeps a tile as a list already holds one, two pixels a byte, so there is nothing to choose.
    # +blends+ marks whether its display can mix colours as it draws —
    # fade the finished picture, mix one layer into another — rather than only change the colours
    # in its lists. +fades_by_brightness+ marks whether a fade to black is its display's own brightness,
    # in the sixteen levels Backends::FadeSteps.dimmed gives. +holds_colors_on_bitmap+ marks a
    # console whose plain `screen :bitmap` keeps a colour in every pixel, with no list of colours to
    # change (the Advance's mode 3). +fogs_with_listed_colors+ marks a console whose build makes fog
    # out of colours in the screen's list, between each colour and the fog's (IR::Palette::FogFit),
    # so a game with few places left in the list gets coarse fog.
    # +mixes_by_half+ marks whether, without blending by degrees, it can still show a
    # layer half see-through — the Super Nintendo's colour math adds what is behind a layer to it
    # and halves the sum — which an amount the build rounds to an even half asks for, and nothing
    # else. +subtracts_behind+ marks whether its display can take what is behind a layer away from
    # the layer (`subtract: true`): the Super Nintendo's colour math subtracts the sub screen from
    # the main screen. +list_colors+ is how many places a list of colours holds. +painted_pages+ is
    # how many pictures a tear-free painted screen keeps: two where one is drawn while the other
    # is shown, one where the console only ever shows a picture whole. +clock_keeps_date+ marks
    # whether the clock chip its cartridges carry holds the date and time, or only counts the days
    # and the time of day since it started (IR::Clock). +clock_always_present+ marks a console every one
    # of whose machines has a clock, so a game reads `clock.present?` as 1 whatever the run was
    # told (the PC's). +extension+ ends the name of a cartridge
    # file for it.
    #
    # +color_bits+ is how many bits of each colour channel the console can show, counted from the
    # top: the five a game names a colour in, or the three of a console whose colours are 9 bits
    # in all. A picture is shown with the top +color_bits+ of each channel (the interpreter's
    # Framebuffer), so what a console cannot tell apart looks the same on every backend.
    #
    # +cycles_a_second+ is the clock the display counts in, and +cycles_a_frame+ how many of those
    # it takes to draw one picture and the gap after it: together they are how long a frame is,
    # which anything that keeps real seconds by counting frames needs. Neither console shows
    # exactly sixty a second. +samples_a_copy+ is how many samples of mixed sound one copy hands
    # the console's sound hardware, which decides the rates a mix can run at
    # (Console::SampleClock), or nil where the processor hands it no samples. The timer that marks when
    # the next sample is due counts in +sample_timer_step+ of those cycles at a time, and at most
    # +sample_timer_counts+ of them, so it can only wait a whole number of steps up to that many.
    # +recordings_at_once+ is how many recordings sound together; a play past that is dropped.
    # +mixes_recordings+ marks whether a recording can be shaped (`envelope:`), its loudness moved
    # sample by sample: the processor adds them up into a stream of its own, or the sound chip's
    # voices do that themselves. One that does neither plays a recording a sample at a time, all
    # or nothing, on a voice of the sound chip. +recording_voice_hz+ is, for a console whose
    # sound chip plays each recording on a voice of its own rather than having the processor mix
    # them, how many samples a second those voices read; nil elsewhere. +voice_output_hz+ is how
    # often it hands its sound chip's voices on to the speaker, which matters to the noise voice alone:
    # a hiss can step faster than that, and what is heard of one that does is whichever way it
    # stood at each of those moments, a hiss of its own and a lower one. A backend that makes the
    # sound itself looks at the hiss at the same moments to make the same one. +lowest_square_hz+ is
    # the bottom of a square voice, or nil where it has none: a chip that tunes one by a number of
    # clock ticks a wave runs out of ticks, and plays a lower note at its bottom, a different note
    # with nothing to say so. A console whose square is a recording reads it more slowly and has no
    # such place. +largest_memory_bytes+ is how
    # many bytes the largest memory a game's lists and pools are kept in holds: one pool is kept
    # whole in one memory, so no pool can be bigger.
    #
    # How much a game can keep, which the build checks count against (Checks::IwramBudget):
    # +work_memory_bytes+ is the memory every variable lives in, +work_memory_kept_bytes+ how much
    # of it the build keeps for itself (the stack, the copy of the sprite table), and
    # +roomier_memory_bytes+ the memory beside it that lists and pools can move to, 0 where there is
    # none. +variables_go_far+ marks that the variables can move there too, when the work memory cannot
    # hold them all: where false, every variable must fit the work memory.
    #
    # +sprites_placed_before_wait+ marks where a game loop's pass places the frame's sprites and
    # scroll (IR::Frames.loop_in_console_order). A console that writes them straight into its display
    # in the gap between frames places them after the wait, from the pass just ended. One that
    # sends them from a copy as the wait ends places them before it, or they would show a frame
    # later than the pass that moved them.
    #
    # +changes_cells_while_drawing+ marks that a pass can write a cell of a background into the display's
    # memory as a frame is drawn, for rows the screen has not reached yet. One whose display locks
    # that memory until the frame is drawn cannot.
    #
    # +rumbles+ marks that a game's `rumble` is felt: the cartridge carries a motor the game turns on and
    # off. Where it is not, the verb does nothing, since a game plays the same without it.
    #
    # +plays_bios_start_up+ marks that a desktop build plays the console's own start-up before the game
    # (its logo and chime, run from the player's own copy of the console's BIOS, where the player has
    # one: runtime/rg_bios_boot.c). Where it is false the game starts at once, as it always does
    # without the BIOS.
    #
    # +whole_screen_size+ is [width, height] of the console's own screen where the game's screen is
    # smaller and is shown in the middle of it at its own size, with a border round it (a Game Boy
    # Color's 160×144 on the Advance's 240×160: Console::AdvanceKit::COLOR_SCREEN). The screen size
    # above is then the game's, which is what a game laid out for that screen reads and what the
    # interpreter plays; how the border is drawn is the console's lowering's own business. nil for
    # every console as it is, whose game's screen is the whole screen.
    #
    # +holds_background_above_row+ marks that a background can be kept to the rows above a row (`above_row:`),
    # and +glides_recordings+ that a recorded note can carry on at a new pitch (`glides: true`).
    #
    # +makes_turning_backgrounds+ marks that the console's build turns and resizes a background.
    # Where it is false the build refuses the line (Console::Questions), on a console whose
    # hardware has a turning layer (+turning_backgrounds+) too.
    #
    # +sets_main_volume+ marks that the console's build writes the main volume a game names
    # (`sound: { main_volume: }`) to its sound chip, which scales everything the chip plays. Where
    # it is false the build refuses such a game (Console::Questions), rather than play it louder.
    #
    # +background_box+ sets how a background is held to a box the game moves (`show_only_inside`):
    # :shared_windows where the display's windows do it and the light, a status bar and a fade held
    # to part of the screen use the same windows (the Advance); :own_window where a window does it
    # that nothing else in the game uses (the Super Nintendo); nil where nothing can.
    #
    # +cells_in_front+ marks that the console's build draws a background's cells marked in front of
    # the sprites in front of them (`cells_in_front: true`), as a console whose map keeps a priority
    # bit in each cell does, or one that draws them again after the sprites. Where it is false the
    # build refuses such a background (Console::Questions).
    # +draws_solid_first_colour+ marks that the console's build shows a background's first colour at
    # place 0 (`first_color_solid: true`): the Color's background palettes hold one (Pan Docs,
    # "Palettes"), and the Super Nintendo, Genesis, PlayStation and DOS builds keep that colour in
    # another place of the palette they draw. Where it is false the build refuses the setting
    # (Console::Questions).
    # +sprites_over_cells_in_front+ marks that a sprite told `in_front: true` is drawn over those cells.
    # Where it is false the build refuses such a sprite: a console whose cell covers every sprite
    # (the Color's) has no sprite to put over it.
    #
    # +area_clips_called_routines+ marks that a routine called from inside `inside` has its drawing held to
    # that area, as the interpreter holds it: the console's build keeps the area as numbers in memory
    # while the game runs, and every drawing routine reads them, wherever it was built. Where it is
    # false the build works each shape's clipping out from the edges as it writes the shape (the
    # Advance's ARM), so a routine built once, outside any area, draws past the area of whoever calls
    # it, and the build refuses such a call (Checks::CallInsideArea).
    #
    # +save_snapshots_in_save_memory+ marks a console with so little work memory that what a `save_data`
    # record costs there is cut three ways (Builder::SaveJobs, SavePlaces, Saves):
    # - a save takes its snapshot of what the record keeps straight into save memory, where it will be
    #   written, and not into a buffer of the record's own in work memory;
    # - the table of where each record lives is read from save memory when it is needed, and not kept as
    #   lists in work memory all game long;
    # - the loops of the save machinery share counters, one for each depth in each routine
    #   (records share the variables their routines work in on every console, not only here).
    # The first two rely on battery-backed memory, which takes a byte written in place as often as it is
    # asked, so they apply only where the cartridge's save memory is that (the Color's is). The third needs
    # no such memory. False elsewhere: the snapshot is a buffer in the roomy memory, which costs the frame of
    # the save less, and a loop with a counter of its own costs less code.
    #
    # +save_memories+ is the save memory a cartridge of the console can carry, smallest first, each
    # [kilobytes, chip] (chip :battery, :flash or :eeprom): the build gives a game that saves the
    # smallest its records fit in (IR::SaveLayout.chosen), never the EEPROM unasked. The Advance's
    # are every size a game can name (ADVANCE_SAVE_MEMORIES), which is the default.
    #
    # +save_memory_by_need+ marks a console whose save is a file on a disk: records that do
    # not fit the smallest save memory get a file of as many whole K as they fill
    # (IR::SaveLayout.needed_by), and a file already there is never made shorter: a run holds
    # the longer of the two (IR::SaveImage#use_memory!).
    Description = Data.define(:name, :title, :screen_width, :screen_height, :buttons, :controllers,
                              :holds_background_above_row, :background_box, :cells_in_front, :sprites_over_cells_in_front, :area_clips_called_routines,
                              :glides_recordings, :sets_main_volume, :sprites, :sprite_places,
                              :sprites_a_row, :sprite_pieces_drawn_a_line, :sprite_slivers_drawn_a_line, :text_sprite_width,
                              :sprite_pixels_drawn_a_line, :sprite_piece_shape, :sprite_pieces_drawn_a_screen,
                              :sprite_table_filled_from, :lowering_warns_of_full_sprite_table, :turning_sprites, :sprite_sizes, :tile_planes, :backgrounds, :turning_backgrounds, :makes_turning_backgrounds,
                              :backgrounds_beside_turning, :bar_is_a_background, :layer_for_held_rows, :bar_shares_display,
                              :changes_cells_while_drawing,
                              :blends, :fades_by_brightness, :mixes_by_half, :subtracts_behind, :list_colors, :color_bits, :painted_pages,
                              :clock_keeps_date, :clock_always_present, :cycles_a_second, :cycles_a_frame, :samples_a_copy,
                              :sample_timer_step, :sample_timer_counts, :recordings_at_once, :mixes_recordings,
                              :recording_voice_hz, :lowest_square_hz,
                              :voice_output_hz, :largest_memory_bytes, :work_memory_bytes, :work_memory_kept_bytes,
                              :roomier_memory_bytes, :variables_go_far, :sprites_placed_before_wait, :rumbles, :plays_bios_start_up,
                              :whole_screen_size, :extension, :code_cache_bytes, :quick_code_bytes, :variable_read_nodes, :slot_at_variable_nodes, :face_fill_skips_outside_window,
                              :face_fill_by_row_middles, :pixel_size, :shows_bigger_pixels, :bigger_pixels_fade_areas, :bigger_pixels_pixelate, :bigger_pixels_camera,
                              :pose_lists, :sprites_in_blocks, :voices_read_sound_memory, :big_background_tiles, :narrow_list_slots,
                              :shown_rows, :gives_up_rows, :save_memories, :save_memory_by_need, :sprite_rows_settled, :pool_layouts,
                              :sprites_read_pool_order,
                              :screen_of_its_own, :largest_list_bytes, :sound_unit_hz, :cycles_a_line,
                              :draws_solid_first_colour, :save_snapshots_in_save_memory, :mix_rates, :fm_voices,
                              :sound_requests_wait_for_pass_end, :timer_requests_wait_for_pass_end,
                              :sound_phase_read, :unused_voice_db, :holds_colors_on_bitmap, :fogs_with_listed_colors,
                              :own_build_name, :own_sentence_name,
                              :timer_makes_at_call_requests, :blank_wake_makes_at_call_requests, :timer_at_call_requests_unstamped, :timer_takes_effects_at_call, :call_rounds_ticks, :timer_hears_last_request_alone,
                              :timer_rows_end_with_frame, :sound_timer_rate, :sound_timer_by_default, :frame_rate_wake_from_blank,
                              :mix_lines_before_blank, :sound_walks_every_due_tick, :sound_most_ticks_a_wake, :sound_shapes_step_by_time,
                              :sound_player_steps_slides, :background_lines_hidden_while_painted,
                              :loop_draws_for_own_screen_only, :loses_painting_on_tiles,
                              :drops_backgrounds_across_turning_screen,
                              :start_number_statement_bytes, :start_table_copy_bytes, :kept_digits_in_bytes,
                              :beep_has_own_voice, :light_steps, :speaker_output, :wave_plays_three_quarters,
                              :own_mix_levels) do
      # +light_steps+ is how many steps of brightness a shape's color is darkened in, where no
      # shading lights its place (IR::ShapeLight). Few on a console whose screen holds only
      # so many colors, each step being a color more; one for each level of a color where nothing
      # limits them.
      #
      # +start_number_statement_bytes+ is the bytes a statement that pushes one number takes in the
      # console's build, and +start_table_copy_bytes+ the bytes a copy from a table takes beside
      # the table. The numbers a list starts with go in a table where that is fewer bytes
      # (IR::StartTables). The defaults are the Super Nintendo's, whose copy costs most for what its
      # pushes save, so the other cartridges break even at fewer numbers. A DOS push is shorter, and
      # its copy routine, which a game with no other copy takes for the table, is long.
      #
      # +timer_makes_at_call_requests+ marks a console whose build can start a sound where the game asks
      # (`now: true`) in a game whose sound driver wakes on a timer. A build that cannot
      # refuses such a game (Guardrails::Checks::SoundDriverNotMadeYet).
      #
      # +blank_wake_makes_at_call_requests+ marks a console whose build takes such a request on a driver
      # that wakes once a frame on the screen's blank, where +timer_makes_at_call_requests+ is
      # false. It plays it at the call (+timer_at_call_requests_unstamped+), and the blank's wake
      # goes on from the second step.
      #
      # +timer_at_call_requests_unstamped+ marks a console whose build plays such a request where the
      # call is, as a game with no timer does. Everywhere else a request with `now: true` on
      # a timer is stamped at the moment of the call, and the first wake after it takes it up. DOS
      # plays it at the call too, and an effect cannot be asked for so there.
      #
      # +timer_takes_effects_at_call+ marks a console, among those, whose build plays an effect so
      # asked at the call on a timer of any rate.
      #
      # +call_rounds_ticks+ marks a console whose build, on a driver, puts a song's tempo count
      # half a step on where the call starts it, so each later note comes on the wake nearest its
      # moment (IR::Tunes.call_start_count).
      #
      # +timer_hears_last_request_alone+ marks a console whose timer wakes can hear the last of
      # several requests alone (`keeps_last_request`). Where it is false the build refuses such a
      # game (Guardrails::Checks::SoundDriverNotMadeYet).
      #
      # +sound_walks_every_due_tick+ marks a console whose cartridge's sound program walks every
      # tick of a song or effect that a wake makes due, so a tempo faster than the timer's wakes
      # plays right (IR::Tunes.count_step). Where it is false the sound program walks one tick a
      # wake, and the build refuses such a game (Guardrails::Checks::SoundDriverNotMadeYet). The
      # interpreter and the computer builds walk every tick, so only a cartridge build asks.
      #
      # +sound_most_ticks_a_wake+ is the most ticks one wake of the sound program can walk, where it
      # walks every tick that is due, or nil for no limit measured. A song or sound effect that has
      # more ticks between two wakes is refused (Guardrails::Checks::SoundDriverNotMadeYet).
      #
      # +frame_rate_wake_from_blank+ marks a console whose build has a sound driver that wakes exactly
      # once a frame woken by the vertical blank and by no timer (IR::SoundTimeline#driver_on_blank?).
      #
      # +sound_timer_rate+ is how many times a second the sound timer wakes the sound program when
      # a game writes a plain `sound_driver`, as a Rational: the rate that console's own sound
      # drivers commonly ran their timer at, with its source beside the console's description, and
      # a rate its timer counts in whole cycles (Guardrails::Checks::SoundDriverRateTooFine). A game
      # names none unless it is a port matching an original's driver
      # (`sound_driver interrupts_per_second:`). The interpreter plays the rate the game was built
      # with, so it wakes as the cartridge does.
      #
      # +sound_timer_by_default+ marks a console where a game with sound that names no
      # `sound_driver` gets one, so its sound runs on the console's sound timer, unless the game
      # asks for `legacy_sound`. Where it is false the game's sound is walked once a frame, and
      # `legacy_sound` changes nothing. The timer runs only for songs and sound effects, so a game
      # that only beeps starts none either way.
      #
      # +mix_lines_before_blank+ is how many screen lines before the blank that ends a picture
      # the console makes that picture's slice of mixed sound, 0 where it makes it at the blank.
      # A wake of the sound driver's timer after that line is in the next slice, so the
      # interpreter runs the wakes before the mix only up to it (IR::SoundTimeline#mix_moment).
      # The Advance's mix starts at the display's first line (GBATEK, "LCD Video Controller
      # Timing": 160 lines are drawn, then 68 of blank), which is 160 lines before the next
      # blank, and not in the blank's gap, where the game's own writes to the picture are made
      # (Backends::GBA#mixes_at_first_line?). A game whose rows are fed to the display by the
      # screen's per-line interrupt mixes in the blank's handler instead, which the timeline reads
      # from the program (IR::SoundTimeline.of).
      #
      # +timer_rows_end_with_frame+ marks a console whose timer wakes hear a request at a row of the
      # frame they are in, so a row past the frame's last line is refused, and whose one timer is
      # taken by a recording's samples, so rows scrolled apart beside them are refused too.
      #
      # +fm_voices+ is how many voices of an FM chip the console has: the most parts of a song that can
      # play an FM instrument (Audio::FMInstrument) at once. 0 where the console has no FM chip, and the
      # build then refuses a song with such a part (Console::Questions).
      #
      # +sound_requests_wait_for_pass_end+ marks a console whose build hands the sound requests a pass sends
      # with no row, and the game's own sound, to its sound program at the vertical blank that ends the pass
      # (IR::SoundTimeline#plain_stamp_frame). Where it is false the build hands them over at the first blank
      # after the pass starts, whatever the pass is doing then: the same blank for a pass that keeps up,
      # and the first of several for a pass that takes longer. Each console's build turns it on as its sound
      # program learns to wait for the pass's end. A console whose build keeps the first blank for
      # some games says which (Console::Kit#holds_sound_requests_to_pass_end?).
      #
      # +timer_requests_wait_for_pass_end+ marks a console whose build does the same in a game whose sound
      # driver names a timer, whose wakes come in the middle of a pass.
      #
      # +largest_list_bytes+ is the most one list can take, where the console keeps each list whole
      # in one part of its work memory and the parts differ in size: the Color's banked half, the
      # largest of its two. Nil is no limit but the memory itself (Checks::IwramBudget).
      #
      # +screen_of_its_own+ marks a computer's build of a game that asks a size of screen
      # (#with_screen_size): the window shows the picture whole, or a scene's smaller screen in the
      # middle of it (Program::SHOWN_SCREEN_VARIABLE, rg_screen_show_size). False for every console.
      #
      # +code_cache_bytes+ is how much of the game's code the processor keeps in a cache of its own and
      # runs without going out to memory for each instruction, or nil for a processor with none (it
      # reads every instruction from memory as it runs it, or memory as quick as a cache). Where it is
      # small, a routine run over and over is best written short, as a loop, so it stays in the cache
      # (IR::PlaceDrawing#face_loop_statements).
      #
      # +quick_code_bytes+ is the size of the small memory that the console's build copies the
      # busiest code to, since it runs quicker there than from the cartridge, less what the build
      # keeps for itself, or nil where the console runs all code from one kind of memory. The game's
      # variables take some of it too, so no game fits more code than this.
      #
      # +variable_read_nodes+ is how much longer a line takes where a number in it is read from a
      # variable and not written in the line, and +slot_at_variable_nodes+ the same where the number
      # is a list's index. Both are counted in the nodes a line is made of, each taken as the same
      # work (IR::PassEstimate), so they say how a read compares with the rest of what the console
      # does, not how long it takes. Where the console has a quick memory they are for code in it
      # (IR::CopiedRoutines).
      #
      # +face_fill_skips_outside_window+ is true where the console's cartridge fills a place's faces
      # with a routine of its own that passes over a face wholly outside its window before it does any
      # work for it, so the shared drawing leaves its own test of that out (IR::PlaceDrawing::OUTCODE_EDGES).
      # The drawing is made once for the console, so a computer's build of such a game (as C,
      # JavaScript or Ruby) leaves it out too: it fills those faces and draws nothing of them.
      #
      # +face_fill_by_row_middles+ is true where a face is filled as the interpreter fills it
      # (Reference#exec_fill_face): a row is drawn where an edge crosses the row's middle. There a face
      # whose corners all lie between two rows' middles draws nothing, and the shared drawing passes
      # it over before it hands the corners on (IR::PlaceDrawing#whole_face_statements). False for a
      # console whose fill puts the corners on whole pixels first, which can draw such a face's row.
      #
      # +pixel_size+ is how many of the console's pixels across, and as many down, one pixel of the
      # game's picture is shown as: 1 for a game that sets nothing, 2 for a game that draws a picture
      # half as wide and half as tall and has the console show each pixel as a square of four
      # (`screen :bitmap, pixel_size: 2`, #with_pixel_size). The screen size above is then the
      # game's small picture, which is what the game lays itself out on and what the interpreter
      # plays. +shows_bigger_pixels+ marks whether the console's hardware can show it that way.
      # +bigger_pixels_fade_areas+ marks whether, shown that way, it can also hold a fade to a rectangle the
      # game gives in its own pixels (`fade ..., inside:` or `outside:`). +bigger_pixels_pixelate+ marks whether
      # it can pixelate, the biggest block being 16 over +pixel_size+. +bigger_pixels_camera+ marks whether it
      # can move the camera, counted in the game's pixels.
      #
      # +pose_lists+ sets what the console's build makes of one sprite whose poses are drawn from
      # different lists of colours. A console's sprite table names the group of colours of each entry
      # beside its tile, so its own games change the two together for nothing; what differs is how far
      # each build goes. :one where the build keeps one group for a whole sprite, so such a sprite is
      # refused, naming the console. :own where it writes the group with the pose's tiles, so each
      # pose is shown in its own list's colours. :followed where such a sprite can also follow its
      # lists, each pose shown in what its list holds now (IR::Nodes::Object#follows_each); under :own
      # that is refused, naming the console. Checks::PosesWithDifferentColors makes both refusals.
      #
      # +sprites_in_blocks+ marks whether the display can show its sprites in blocks when the game
      # pixelates (`pixelate`), as well as its backgrounds. False where its blocks reach the
      # backgrounds alone (the Super Nintendo's mosaic), and nil where it has no blocks at all,
      # which its answers refuse whole.
      #
      # +voices_read_sound_memory+ marks a sound chip that plays each of the game's four voices as a
      # loop it reads out of a memory of its own (the PlayStation's: Backends::PS1::SoundMemory), where
      # the Game Boy family's chip makes its square waves, waveform and hiss itself. A desktop, web or
      # Ruby build made as such a console plays its voices that chip's way (runtime/rg_spu.c), so it
      # sounds like the console it was made as.
      #
      # +big_background_tiles+ marks a console whose hardware draws a background from tiles of 16x16
      # as well as 8x8 (the Super Nintendo's, BGMODE's size bits), so a cell of 16x16 is one entry of
      # its map. A background from the data pack whose cells are 16x16 is built from pictures of that
      # size there (Builder::PackBackgrounds#big_pack_cells?), as the original's map is.
      #
      # +shown_rows+ is [first, past] of the rows of the screen a game's picture shows
      # (`screen :bitmap, shown_rows:`, #with_shown_rows), or nil for every row: the rows outside
      # are given up and show black. +gives_up_rows+ marks a console that gains from it: one whose
      # video memory takes writes only while it is not drawing, and that can switch the screen off
      # for those rows, so the copy has them as well as the blank (the Super Nintendo's forced
      # blank, written line by line: Backends::SNES::Runtime::Letterbox).
      #
      # +sprite_rows_settled+ marks a console whose build gives each sprite its rows of the sprite
      # table as the game is built (the Advance's, IR::SpriteRows.plan), so a sprite drawn in an order
      # the game works out keeps its rows on every screen. Where it is false the runtime hands the
      # rows out on every pass to the sprites that show, so only the sprites that can be up together
      # count against +sprite_places+ (Checks::TooManySprites).
      #
      # +mix_rates+ is the rates in samples a second a console's sound card can play a mix at, for a card
      # fed by the processor from a buffer at a rate its own clock keeps (the Sound Blaster's, set by a
      # time constant: Console::DOSHardware::SOUND_BLASTER_RATES), or nil for a console whose mix runs
      # on a timer (+samples_a_copy+) or on voices of its own (+recording_voice_hz+). The mix runs at the
      # nearest of them to what the game's recordings ask for (SampleClock.on_rates).
      #
      # +narrow_list_slots+ marks a console that reads and writes a list kept in bytes in place, where a list of whole
      # numbers goes through general code: the compiler then keeps an Array of objects (a list of slot numbers) in the
      # fewest bytes its slots need (RubyCompiler::ObjectArrayRoom#item_width). Where it is false such a list is
      # whole numbers, which cost less code there.
      #
      # +kept_digits_in_bytes+ marks a console where the variables a tiled number keeps its
      # digits in (Builder::Text#finalize_number_digits) are cheaper to copy at a byte each.
      # Elsewhere a byte costs more code than a whole number.
      #
      # +pool_layouts+ is the ways the console's build can keep a pool in memory (Backends::PoolLayout):
      # :lists, a list for each field, which every console has; :tables, the fields side by side, each
      # read with one index; :records, a record for each thing. A game may name one
      # (`pool :enemy, ..., layout: :tables`); one the console lacks is refused.
      #
      # +sprites_read_pool_order+ marks a console whose pool sprites read each thing's fields through
      # the pool's order of slots (DSL::Pool#read_through_order?, which lists each with its reason),
      # where the others copy each thing into lists kept in that order.
      #
      # +sound_phase_read+ is how Diagnostics::SoundPhase reads where the console's sound frame sequencer
      # falls (:advance or :color), or nil where it is not read.
      #
      # +unused_voice_db+ is how loud a voice played alone may be, in decibels from full scale, and be
      # silent: a pop the chip makes as a voice's sound is switched on, or nil where it makes none.
      #
      # +sound_shapes_step_by_time+ marks a console whose build moves a note's vibrato, list of
      # duties and held swell on by the time a wake of the sound program's timer takes
      # (Audio::ShapeClock), and not once a wake. Where it is false a game on a timer that does
      # not wake once a frame hears them too fast or too slow, in its build and in the interpreter
      # alike. It is true for each console whose sound program counts that time.
      #
      # +sound_player_steps_slides+ marks a console whose sound program slides a note's pitch
      # itself, having no circuit that does it: a step of the note's slide for each frame. There a
      # timer that does not wake once a frame counts the frames of slides too. It is false where the
      # voice slides by its own circuit (the Advance and the Color), and where the player steps
      # slides at the frame's blank (the PlayStation).
      #
      # +background_lines_hidden_while_painted+ says which `background` lines a console shows
      # nothing of while a painted screen is up, where the interpreter shows the background over the
      # picture (Guardrails::Checks::BackgroundHiddenByPaintedScreen): +:every_line+,
      # +:outside_scenes+ for a console that shows a line a scene runs and hides one the game loop
      # runs, or +:none+.
      #
      # +loop_draws_for_own_screen_only+ marks a console whose build writes what the game loop draws
      # for the game's own screen, whatever screen a scene has up
      # (Guardrails::Checks::LoopDrawingOnAnotherScreen).
      #
      # +loses_painting_on_tiles+ marks a console that shows nothing a painting line draws while a
      # tiled screen is up, where the interpreter paints it over the tiles (the same check).
      #
      # +drops_backgrounds_across_turning_screen+ marks a console that loses a background where the
      # setting up changes between the tiled screen and the turning one
      # (Guardrails::Checks::BackgroundAcrossTurningScreen).
      #
      # +beep_has_own_voice+ marks a console whose own build plays `beep` on a voice that no part
      # of a song uses, so a beep and a song never interrupt each other there. Where it is false a
      # beep plays on the voice of a song's second square part, and the build warns of a game that
      # has both (Guardrails::Checks::ChannelConflict). A computer's build keeps no voice for beeps
      # whatever this says, so it warns too (IR::Nodes::Program#described_build).
      #
      # +speaker_output+ is how loud a computer's build plays the console's voices and recordings,
      # and the capacitor it hears them through (SpeakerOutput).
      #
      # +own_mix_levels+ is how loud a game's `play` of a recording is at each volume it names, out of
      # 512, where the console's own cartridge plays them at other shares than
      # Audio::Sound::MIX_LEVELS, which is what nil stands for.
      #
      # +wave_plays_three_quarters+ marks a console whose wave voice has a loudness of three
      # quarters. Where it is false the cartridge plays that one at full, and a computer's build
      # does too.
      def initialize(code_cache_bytes: nil, quick_code_bytes: nil, variable_read_nodes: 1, slot_at_variable_nodes: 1, face_fill_skips_outside_window: false, face_fill_by_row_middles: true,
                     pixel_size: 1, shows_bigger_pixels: false, bigger_pixels_fade_areas: false, bigger_pixels_pixelate: false, bigger_pixels_camera: false, pose_lists: :one, sprites_in_blocks: true,
                     voices_read_sound_memory: false, big_background_tiles: false, shown_rows: nil,
                     gives_up_rows: false, makes_turning_backgrounds: false, sprite_pieces_drawn_a_screen: nil, sprite_slivers_drawn_a_line: nil,
                     sprite_pixels_drawn_a_line: nil, sprite_piece_shape: :small, sprite_table_filled_from: :front, text_sprite_width: nil,
                     lowering_warns_of_full_sprite_table: false,
                     save_memories: ADVANCE_SAVE_MEMORIES, save_memory_by_need: false, layer_for_held_rows: false, cells_in_front: false, sprites_over_cells_in_front: false,
                     sprite_rows_settled: false, pool_layouts: %i[lists].freeze, sprites_read_pool_order: false, screen_of_its_own: false, largest_list_bytes: nil, sound_unit_hz: nil,
                     cycles_a_line: nil, draws_solid_first_colour: false, save_snapshots_in_save_memory: false, mix_rates: nil,
                     fm_voices: 0, narrow_list_slots: false, sound_requests_wait_for_pass_end: false,
                     timer_requests_wait_for_pass_end: false, timer_makes_at_call_requests: true,
                     blank_wake_makes_at_call_requests: false, timer_at_call_requests_unstamped: false,
                     timer_takes_effects_at_call: false, call_rounds_ticks: false,
                     timer_hears_last_request_alone: true, timer_rows_end_with_frame: false, holds_colors_on_bitmap: false,
                     fogs_with_listed_colors: false,
                     own_build_name: nil, own_sentence_name: nil,
                     sound_timer_rate: nil, sound_timer_by_default: false, frame_rate_wake_from_blank: false, mix_lines_before_blank: 0, sound_walks_every_due_tick: false,
                     sound_most_ticks_a_wake: nil, sound_shapes_step_by_time: false,
                     sound_player_steps_slides: false, background_lines_hidden_while_painted: :none, loop_draws_for_own_screen_only: false,
                     loses_painting_on_tiles: false, drops_backgrounds_across_turning_screen: false,
                     start_number_statement_bytes: 20, start_table_copy_bytes: 114,
                     sound_phase_read: nil, unused_voice_db: nil, speaker_output: CENTRED_SPEAKER, wave_plays_three_quarters: true, own_mix_levels: nil, kept_digits_in_bytes: false,
                     beep_has_own_voice: false, light_steps: 8,
                     **rest) = super

      # How loud a game's `play` of a recording is here at each volume (+own_mix_levels+).
      def mix_levels = own_mix_levels || VBlank::Audio::Sound::MIX_LEVELS

      # What one wake of this console's sound program adds to its count of the frames of a note's
      # shapes, at +wakes_a_second+ (Audio::ShapeClock), or nil where it steps them once a wake.
      def sound_shape_step(wakes_a_second)
        VBlank::Audio::ShapeClock.step(wakes_a_second) if sound_shapes_step_by_time
      end

      # Whether a game whose sound driver has a timer can ask for a sound effect with `now:
      # true`.
      def takes_at_call_effects_on_timer?
        timer_makes_at_call_requests && (!timer_at_call_requests_unstamped || timer_takes_effects_at_call)
      end

      # Whether one sprite can show poses drawn from different lists of colours (see +pose_lists+).
      def poses_keep_own_lists? = pose_lists != :one

      # Whether such a sprite can follow the lists its poses are drawn from.
      def poses_follow_lists? = pose_lists == :followed

      # What a message calls this console's build: "the Super Nintendo's build". A title that takes
      # no "'s" gives its own words.
      def build_name = own_build_name || "the #{title}'s build"

      # What a message calls this console inside a sentence: "built for the Super Nintendo". A title
      # that takes no "the" gives its own words.
      def sentence_name = own_sentence_name || "the #{title}"

      # What a message calls a console of this kind, any one of them: "a Super Nintendo cannot".
      # A title that takes no "the" takes no "a" either.
      def indefinite_name = own_sentence_name || "a #{title}"

      # Several consoles as a sentence lists them, from their descriptions: "the Game Boy Advance,
      # the Super Nintendo and DOS".
      def self.listed(consoles)
        *first, last = consoles.map(&:sentence_name)
        first.empty? ? last : "#{first.join(', ')} and #{last}"
      end

      def screen_size = [screen_width, screen_height]

      # This console with each of the game's pixels shown +size+ pixels across and down: its screen,
      # as the game sees it, that many times smaller. The console as it is for a size of 1 or nil.
      # A desktop build of it plays no start-up, whose logo is drawn for the whole screen.
      def with_pixel_size(size)
        return self if size.nil? || size == 1

        with(screen_width: screen_width / size, screen_height: screen_height / size, pixel_size: size,
             plays_bios_start_up: false)
      end

      # This console as a computer's build plays it for a game that asks a screen of its own
      # (`screen :bitmap, size: [320, 200]`): +size+ is [width, height], and nil leaves the console
      # as it is. A computer's window is any size, so the screen is the size asked and the window
      # opens that big. Nothing else changes: the buttons, the sound and the clock are still the
      # console the program is made as, which is what --console promises. A border is the
      # console's way of showing a smaller screen inside its own, and the start-up's logo is drawn
      # for the console's screen, so a screen of its own has neither.
      def with_screen_size(size)
        return self if size.nil?

        with(screen_width: size[0], screen_height: size[1], whole_screen_size: nil, plays_bios_start_up: false,
             screen_of_its_own: true)
      end

      # This console showing only the rows [first, past] of +rows+ (see +shown_rows+); the console
      # as it is for nil.
      def with_shown_rows(rows) = rows ? with(shown_rows: rows) : self

      # The first row the picture shows and the one past its last: the whole screen where the game
      # gives up none.
      def shown_row_bounds = shown_rows || [0, screen_height]

      # Whether a pixel of the game's picture is shown bigger than one of the console's.
      def bigger_pixels? = pixel_size > 1

      # The size of the picture the console shows, in its own pixels: the game's screen with each of
      # its pixels shown #pixel_size times across and down.
      def shown_screen_size = [screen_width * pixel_size, screen_height * pixel_size]

      # Whether the game's screen is shown in a border, inside a bigger screen (#whole_screen_size).
      def bordered? = !whole_screen_size.nil?

      # The size of the picture a window shows the game in, [width, height]: the whole screen, with
      # the border round the game's where it has one, or else the game's screen.
      def framed_screen_size = whole_screen_size || screen_size

      # Where the game's screen starts inside the whole screen, [left, top] in pixels: the middle.
      # [0, 0] for a console showing the game's screen whole.
      def border_corner
        return [0, 0] unless bordered?

        [(whole_screen_size[0] - screen_width) / 2, (whole_screen_size[1] - screen_height) / 2]
      end

      # How much of the work memory is free for a game's own variables and lists.
      def free_work_memory_bytes = work_memory_bytes - work_memory_kept_bytes

      # +color+ (a 15-bit value) as this console shows it: with the top #color_bits of each channel.
      def shown(color) = Graphics::Color.kept(color, bits: color_bits)

      # Whether there is a roomier memory beside the work memory for lists and pools to move to.
      def roomier_memory? = roomier_memory_bytes.positive?

      # How much faster the console's sound unit really runs than the rate its documentation names
      # (+voice_output_hz+): +sound_unit_hz+ over that, or one where it names none. A driver's timer
      # divides that clock, so its interrupts come this much more often (IR::Tunes.effect_clock_step).
      def sound_clock_ratio = sound_unit_hz ? Rational(sound_unit_hz, voice_output_hz) : 1

      # How long one frame is, in seconds.
      def frame_seconds = Rational(cycles_a_frame, cycles_a_second)

      # The clock a mix of recordings runs at, as near +hz+ as this console's sound can keep up
      # with (see Console::SampleClock) — or, where each recording plays on a voice of the sound
      # chip, the rate those voices read at, whatever +hz+ is.
      def sample_clock(hz)
        return SampleClock.on_rates(mix_rates, hz, self) if mix_rates

        recording_voice_hz ? SampleClock.on_voices(recording_voice_hz, self) : SampleClock.nearest(hz, self)
      end

      # Whether it has a clock to play a recording by: voices that read one, or a timer that hands
      # the sound samples. A console with neither cannot give how a recording plays yet.
      def sample_clock? = !recording_voice_hz.nil? || !samples_a_copy.nil? || !mix_rates.nil?

      # Whether any of its backgrounds can turn and resize.
      def turns_backgrounds? = turning_backgrounds.positive?

      # How many backgrounds scroll at one time, on a screen where one turns or where none does.
      def scrolling_backgrounds(turning:) = turning ? backgrounds_beside_turning : backgrounds

      # The middle of the screen, in whole pixels.
      def middle = [screen_width / 2, screen_height / 2]
    end

    # The sizes of pixel a game can ask for (`screen :bitmap, pixel_size:`). Each divides every
    # console's screen into whole pixels.
    Description::PIXEL_SIZES = [1, 2].freeze

    # The Game Boy Advance.
    ADVANCE = Description.new(name: :gba, title: "Game Boy Advance", screen_width: 240, screen_height: 160,
                              sprite_rows_settled: true,
                              sound_phase_read: :advance,
                              # A line a scene runs is painted into that scene's painted screen. One
                              # the game loop runs is built for the tiled screen, and writes nothing
                              # over a painted one.
                              background_lines_hidden_while_painted: :outside_scenes,
                              # A plain painted screen keeps a colour a pixel and a tear-free one a
                              # colour's number in two pages, so a line is built to draw on one.
                              loop_draws_for_own_screen_only: true,
                              loses_painting_on_tiles: true,
                              drops_backgrounds_across_turning_screen: true,
                              # What a pass asks of its sound waits in a list until the pass ends
                              # (IR::Backends::GBA::SoundRequests).
                              sound_requests_wait_for_pass_end: true, timer_makes_at_call_requests: false,
                              blank_wake_makes_at_call_requests: true,
                              timer_at_call_requests_unstamped: true, call_rounds_ticks: true,
                              buttons: %i[a b select start right left up down r l].freeze, controllers: 1,
                              holds_background_above_row: false, background_box: :shared_windows, glides_recordings: true, sets_main_volume: true, sprites: 128,
                              # Each shape is clipped against the area's edges as the ARM is
                              # written (Backends::GBA::Statements#emit_inside).
                              area_clips_called_routines: false,
                              # The most the desktop and web builds draw in one frame, too.
                              sprite_places: 512,
                              # What limits a row on the Advance is the time the display has to
                              # draw it, which depends on how wide each sprite is and whether it
                              # turns, and the build does not work that out.
                              sprites_a_row: nil, sprite_pieces_drawn_a_line: nil, turning_sprites: true, sprite_sizes: Hardware::OBJ_SIZES.keys, tile_planes: nil,
                              # Four layers that scroll, or two that scroll and one that turns.
                              backgrounds: 4, turning_backgrounds: 1, makes_turning_backgrounds: true, backgrounds_beside_turning: 2,
                              # A status bar is one of those layers.
                              bar_is_a_background: true, bar_shares_display: true,
                              changes_cells_while_drawing: true,
                              blends: true, fades_by_brightness: false, mixes_by_half: false, subtracts_behind: false, list_colors: 16, color_bits: 5, painted_pages: 2, clock_keeps_date: true, clock_always_present: false,
                              holds_colors_on_bitmap: true, fogs_with_listed_colors: true,
                              # 228 lines of 1232 cycles: 160 drawn, and 68 the gap after. A plain
                              # sound driver wakes twice a frame. The Advance's own habit is once a
                              # frame: its common driver (MP2K) is called once from the vertical
                              # blank interrupt (pret/pokeemerald, src/main.c VBlankIntr calling
                              # m4aSoundMain). The timer wakes twice in each frame instead, 140,448
                              # cycles apart (GBATEK, "GBA Timers"), a rate kept from when a wake
                              # walked one tick at most and a Score ticks 60 times a second
                              # (Audio::Score::FRAME_RATE). A wake now walks every tick that is due,
                              # so a wake once a frame would also play it.
                              sound_timer_rate: Rational(16_777_216, 140_448), mix_lines_before_blank: 160,
                              sound_walks_every_due_tick: true, sound_shapes_step_by_time: true,
                              cycles_a_second: 16_777_216, cycles_a_frame: 280_896, cycles_a_line: 1232,
                              # The sound copy moves four 32-bit words at a time: sixteen 8-bit samples.
                              samples_a_copy: 16,
                              # ...on a timer counting every cycle, up to its 16 bits.
                              sample_timer_step: 1, sample_timer_counts: 65_536,
                              # The framework's number, not the hardware's (Audio::Sound::MIXER_VOICES).
                              recordings_at_once: 16, mixes_recordings: true,
                              # The voices are mixed into the speaker's output at the rate the
                              # sound's bias register starts at, which no cartridge built here changes.
                              recording_voice_hz: nil, lowest_square_hz: 64, voice_output_hz: 32_768,
                              # The 256K of roomier memory beside the 32K quick one.
                              largest_memory_bytes: 256 * 1024,
                              # The 32K quick memory, 4K of it the stack and the framework's own.
                              work_memory_bytes: 32 * 1024, work_memory_kept_bytes: 4 * 1024,
                              roomier_memory_bytes: 256 * 1024,
                              # A number written in an instruction takes no time of its own, and a
                              # load is three cycles where most instructions are one (GBATEK, "ARM
                              # CPU Instruction Cycle Times"). A slot at a written index is one load
                              # too. At a variable's, a store takes seven instructions more: the
                              # index is loaded, held to the list's size (two), scaled and added,
                              # and the place is put by while the value is loaded (two). That is
                              # twelve cycles, where a node of other work takes one or two.
                              variable_read_nodes: 2, slot_at_variable_nodes: 8,
                              quick_code_bytes: 28 * 1024, # that memory, less the 4K kept
                              # A variable is reached by its distance from the quick memory's start.
                              variables_go_far: false,
                              # The sprite table and the scroll are written straight into the
                              # console in the gap after the wait, and show on the frame after it.
                              sprites_placed_before_wait: false,
                              # A cartridge with a motor, for a game that rumbles (Backends::GBA::Rumble).
                              rumbles: true,
                              # The logo and its chime, played from the player's own BIOS.
                              plays_bios_start_up: true, whole_screen_size: nil, extension: ".gba",
                              # The fill in ARM (Backends::GBA::Faces) tests a face's corners against
                              # its window itself, in fewer instructions than the shared test.
                              face_fill_skips_outside_window: true,
                              # The painted screen is drawn through a background that resizes, so
                              # told to read half a pixel a step it shows each pixel as four.
                              shows_bigger_pixels: true,
                              # The display's window is cut by the console's pixels, so the edges the
                              # game gives are doubled as they are written (ScreenEffects#emit_fade_window).
                              bigger_pixels_fade_areas: true,
                              # The display's mosaic is counted in the console's pixels, so the game's
                              # block is written times pixel_size and the biggest is 16 over it
                              # (Backends::Blocks.largest_for).
                              bigger_pixels_pixelate: true,
                              # The camera moves the window over the picture by the game's pixels, a
                              # half step each (ScreenEffects#emit_camera).
                              bigger_pixels_camera: true,
                              # A record for each thing where it fits, else as lists; tables side by
                              # side where a game asks (Backends::PoolLayout::OWN_LAYOUTS says why).
                              pool_layouts: %i[records lists tables].freeze)

    # The Game Boy Color: a smaller screen, eight buttons, forty sprites and ten on a row, one
    # background, nothing that turns, lists of four colours, and a clock that counts days. What
    # each verb does on it is Console::Answers::Color's to say.
    COLOR = Description.new(name: :gbc, title: "Game Boy Color", screen_width: 160, screen_height: 144, narrow_list_slots: true,
                            kept_digits_in_bytes: true,
                            sound_phase_read: :color,
                            # The pop of the Color's chip as a voice's sound is switched on,
                            # measured in libmgba beside the power-on settling on a voice the game
                            # never plays: -68.1737 dB, which is 12.8 samples in 32,768
                            # (SoundMatch's loudness of the pop's 20 ms), held to two places. The
                            # quietest note the chip plays (the wave voice's smallest wave, at a
                            # quarter of its volume, under the lowest main volume that sounds)
                            # measures -57.12 dB, 11 dB over it, so a note is over it
                            # (test_gbc_quietest_note.rb); only a click as quiet as that pop is not
                            # a note.
                            unused_voice_db: -68.17,
                            speaker_output: COLOR_SPEAKER,
                            # NR32 has full, half, a quarter and nothing (Pan Docs, "Audio
                            # Registers").
                            wave_plays_three_quarters: false,
                            # A recording plays on that voice (GBC::Runtime::Clips::LEVELS): its
                            # fifteen levels at full and at three quarters, 7 of them at half and 3
                            # at a quarter, the chip dropping the remainder. Three quarters is one
                            # short of 512 so that a run can still name the volume a sounding voice
                            # was played at.
                            own_mix_levels: { full: 512, three_quarter: 511, half: 239, quarter: 102, mute: 0 }.freeze,
                            buttons: %i[a b select start right left up down].freeze, controllers: 1,
                            holds_background_above_row: false, background_box: nil, cells_in_front: true, sprites_over_cells_in_front: false,
                            draws_solid_first_colour: true,
                            # A tiled screen shows the tiles, and a painting line writes nothing
                            # while one is up (IR::Backends::GBC::Runtime::Paint).
                            loses_painting_on_tiles: true,
                            # The Color's 8K of work memory has no room beside the record's own lists
                            # for two snapshots of it (Builder::SaveJobs).
                            save_snapshots_in_save_memory: true,
                            glides_recordings: false, sets_main_volume: true, sprites: 40, sprite_places: 40,
                            # rt_paint_area keeps the area in memory (GBC::Lowering::Picture#emit_inside).
                            area_clips_called_routines: true,
                            # The first ten pieces its table holds on a line, every other left out
                            # (each piece is a sprite of its own, 8 wide), and forty pieces on the
                            # whole screen, the forty entries of its table.
                            sprites_a_row: 10, sprite_pieces_drawn_a_line: 10, sprite_pieces_drawn_a_screen: 40,
                            turning_sprites: false, sprite_sizes: nil, tile_planes: 2,
                            backgrounds: 1, turning_backgrounds: 0, backgrounds_beside_turning: 0,
                            # A status bar is the window, a layer beside the one background.
                            bar_is_a_background: false, bar_shares_display: true,
                            changes_cells_while_drawing: true,
                            blends: false, fades_by_brightness: false, mixes_by_half: false, subtracts_behind: false, list_colors: 4, color_bits: 5, painted_pages: 1, clock_keeps_date: false, clock_always_present: false,
                            # 154 lines of 456 cycles: the Advance's frame exactly, on a clock a
                            # quarter as fast. Double speed doubles the cycles, not the frames. A
                            # plain sound driver wakes twice a frame. The Color's own drivers wake
                            # once a frame: pret/pokecrystal home/vblank.asm calls _UpdateSound from
                            # every vertical blank handler, and pret/pokered home/vblank.asm calls
                            # its Audio update the same way. The timer wakes twice in each frame
                            # instead, 35,112 cycles apart (Pan Docs, "Rendering": 70,224 dots a
                            # frame), a rate kept from when a wake walked one tick at most and a
                            # Score ticks 60 times a second (Audio::Score::FRAME_RATE). A wake now
                            # walks every tick that is due, so a wake once a frame would also play
                            # it.
                            sound_timer_rate: Rational(4_194_304, 35_112), sound_walks_every_due_tick: true,
                            sound_shapes_step_by_time: true,
                            cycles_a_second: 4_194_304, cycles_a_frame: 70_224,
                            timer_requests_wait_for_pass_end: true, timer_rows_end_with_frame: true,
                            frame_rate_wake_from_blank: true,
                            # A pass's sound words are heard from the blank that ends it, on the
                            # blank's clock too (Runtime::DriverTimer's request list, published as
                            # the pass ends).
                            sound_requests_wait_for_pass_end: true,
                            # A screen line's dots (Pan Docs, "Rendering": 456 dots a scanline).
                            cycles_a_line: 456,
                            # One recording at a time, a sample each time the timer runs out,
                            # handed to the sound chip by the processor itself. The timer counts
                            # every sixteenth cycle of the processor, which runs at double speed:
                            # every eighth of these. It holds a byte, so it waits 256 counts at most.
                            samples_a_copy: 1, sample_timer_step: 8, sample_timer_counts: 256,
                            recordings_at_once: 1, mixes_recordings: false,
                            # Nothing stands between the voices and the speaker: every step of the
                            # hiss is heard, which is every tick of the noise voice's own clock
                            # (Audio::Sound::NOISE_CLOCK_HZ) at the most. The emulator the tests
                            # play in takes a sample every 32 cycles instead and averages the hiss
                            # over each, which is its own approximation of the same thing.
                            recording_voice_hz: nil, lowest_square_hz: 64, voice_output_hz: 524_288,
                            # The 8K of work memory in view at once (see Backends::GBC::Memory),
                            # and nothing beside. The stack, the copy of the sprite table and the
                            # runtime's own state are in it before any variable, which the Color
                            # lowering's tests hold this to (test_gbc_memory.rb).
                            largest_memory_bytes: 8 * 1024,
                            # A list never spans the two halves, and the always-there half is the
                            # smaller, so the banked half's 4K is the most one list can take. This
                            # file must not require the lowering, so the number is written out;
                            # test_gbc_memory.rb holds it to GBC::Memory.
                            largest_list_bytes: 4 * 1024,
                            work_memory_bytes: 8 * 1024, work_memory_kept_bytes: 1952,
                            roomier_memory_bytes: 0, variables_go_far: false,
                            # The painted picture is the console's one map of tiles.
                            background_lines_hidden_while_painted: :every_line,
                            # The sprite table and the scroll are sent from a copy as the wait
                            # ends, so a pass's are placed before it to show on the frame after.
                            # Each piece's attributes name its list (Backends::GBC::Lowering::Picture
                            # #pose_rows). A sprite that follows its poses' lists is not made yet.
                            pose_lists: :own,
                            # A pool as tables side by side where it fits, else as lists; a record
                            # for each thing where a game asks (Backends::PoolLayout::OWN_LAYOUTS
                            # says why).
                            pool_layouts: %i[tables lists records].freeze,
                            sprites_placed_before_wait: true,
                            # A cartridge with a motor, for a game that rumbles (Runtime::Rumble).
                            rumbles: true,
                            # Its own start-up is not played: the game starts at once.
                            plays_bios_start_up: false, whole_screen_size: nil, extension: ".gbc",
                            # It has no mosaic.
                            sprites_in_blocks: nil)

    # The Super Nintendo: a wider and taller screen than the Advance's, twelve buttons (a game reads
    # the ten the Advance has), 128 sprites and 34 pieces of them on a row, backgrounds of tiles,
    # nothing that turns but one layer the build does not use, lists of sixteen colours. Four
    # controllers: the first port's, and three through a Super Multitap in the second
    # (SNES::Runtime::Frame#emit_tap_bits). What each verb does on it is Console::Answers::SNES's to
    # say.
    SUPER_NINTENDO = Description.new(name: :snes, title: "Super Nintendo", screen_width: 256, screen_height: 224,
                                     buttons: %i[a b select start right left up down r l x y].freeze, controllers: 4,
                                     holds_background_above_row: true, background_box: :own_window, glides_recordings: true, sets_main_volume: true, sprites: 128,
                                     cells_in_front: true,
                                     draws_solid_first_colour: true,
                                     # rt_paint_area keeps the area in memory, and a routine on a
                                     # Super FX chip is handed it (SNES::Lowering::Paint#emit_inside,
                                     # SNES::ChipCode#area_places).
                                     area_clips_called_routines: true,
                                     sprite_places: 128,
                                     # A row of the screen shows at most 32 entries of the sprite
                                     # table and 34 slivers 8 pixels wide of them; a sliver is what
                                     # the build's warning counts. The first 32 entries that reach the
                                     # line are kept, front-most first, and their slivers fetched from
                                     # the back, so past 34 the entries in front lose theirs. A square
                                     # of 16×16 is one entry and two slivers, and a sliver off the
                                     # screen is not fetched (measured in bsnes).
                                     sprites_a_row: 34, sprite_pieces_drawn_a_line: 32, sprite_slivers_drawn_a_line: 34,
                                     sprite_piece_shape: :squares,
                                     # The table's 128 rows, filled from the sprite furthest back,
                                     # so past them the pieces in front are not drawn (measured in
                                     # bsnes).
                                     sprite_pieces_drawn_a_screen: 128, sprite_table_filled_from: :back,
                                     lowering_warns_of_full_sprite_table: true,
                                     turning_sprites: false,
                                     # Every sprite picture is cut into 8×8 pieces (Backends::SNES::Art).
                                     sprite_sizes: nil, tile_planes: 4,
                                     # The build shows a game's backgrounds on the arrangement of
                                     # layers called mode 1: two of sixteen colours and one of four.
                                     # The build puts a status bar, or a background held above a
                                     # row, on the one of four, beside two other backgrounds
                                     # (Backends::SNES::Lowering::Picture.third_layer?), so that is
                                     # the layer for held rows; a third plain background is refused.
                                     # Mode 7 turns one layer, alone; the build uses it only to
                                     # show a painted screen of big pixels.
                                     backgrounds: 2, turning_backgrounds: 0, backgrounds_beside_turning: 0,
                                     bar_is_a_background: true, layer_for_held_rows: true, bar_shares_display: true,
                                     # Its colour maths adds, subtracts or halves, never the
                                     # Advance's sixteen steps, so a fade is walked colour by colour.
                                     changes_cells_while_drawing: false,
                                     blends: false, fades_by_brightness: true, mixes_by_half: true, subtracts_behind: true, list_colors: 16, color_bits: 5,
                                     # A painted screen is copied whole to the console before it
                                     # is shown, as the Color's is.
                                     painted_pages: 1, clock_keeps_date: false, clock_always_present: false,
                                     # 262 lines of 1364 cycles of the console's master clock, less
                                     # four cycles every other frame: sixty frames a second and a
                                     # little. A plain sound driver wakes 125 a second: timer 0 of
                                     # the SPC700, which counts 8000 a second (fullsnes, "SNES APU
                                     # Timers"), at a divisor of 64. The SNES Development Wiki's
                                     # N-SPC page gives 16 and 32 for the console's own drivers, and
                                     # this library's sound program does more in a wake: at 32, a
                                     # plain song of four parts, a fade, or effects asked as a note
                                     # starts make a wake run past its period. At 64 only the
                                     # dearest games do, such as six effects started again on every
                                     # pass over four parts, and the build warns of them, so a wake
                                     # is not promised to end in its period
                                     # (test_snes_slow_sound_wakes.rb). A wake walks one tick, so a
                                     # game whose song ticks faster than this takes the slowest
                                     # timer that holds its ticks, as does one with an effect that
                                     # fast on a driver that counts its effects
                                     # (Console::SNESKit#default_sound_rate). The sound unit has no
                                     # vertical blank, so a timer is the Super Nintendo's habit and
                                     # not a change from once a frame. The tempo is added to a
                                     # count on each wake, as N-SPC does.
                                     sound_timer_rate: Rational(8000, 64), sound_shapes_step_by_time: true,
                                     sound_player_steps_slides: true,
                                     cycles_a_second: 21_477_270, cycles_a_frame: 357_366, samples_a_copy: nil,
                                     # ...a screen row each, the vertical blank starting at row 225
                                     # (fullsnes, "SNES Timing H/V Counters"); a sound request's row is counted from there.
                                     cycles_a_line: 1364,
                                     # No timer hands the sound chip samples: its eight voices each
                                     # read a recording of their own, and loop it, pitch it and
                                     # scale it themselves.
                                     sample_timer_step: nil, sample_timer_counts: nil,
                                     recordings_at_once: 8, mixes_recordings: true,
                                     # The sound chip's voices are mixed 32000 times a second, and
                                     # each plays a recording of its own at that rate.
                                     recording_voice_hz: 32_000, lowest_square_hz: nil, voice_output_hz: 32_000,
                                     # ...nominally. The sound unit's ceramic resonator runs fast, its voices
                                     # mixed nearer 32040 times a second, and its timers with them (the
                                     # SNESdev wiki, "S-SMP"; fullsnes, "SNES APU"): bsnes runs it at
                                     # apuFrequency = 32040 x 768.
                                     sound_unit_hz: 32_040,
                                     # A pass's sound requests are handed over as it ends, to the
                                     # sound program (SNES::Runtime::SoundProgram). The console's
                                     # own player (SNES::Runtime::Sound's rt_sound_frame) still
                                     # takes a long pass's at its first frame; the sound program is
                                     # replacing it.
                                     sound_requests_wait_for_pass_end: true,
                                     # Lists and pools go in the 120K of work RAM past the first
                                     # 8K, 64K of it to one.
                                     largest_memory_bytes: 64 * 1024,
                                     # The first 8K of work RAM is in view from the cartridge's code, so
                                     # the variables go there first; the stack and the runtime's own
                                     # state take some of it before them. The variables the game names
                                     # least go past it when it is full, each reached by its whole
                                     # address (see Backends::SNES::Memory).
                                     work_memory_bytes: 8 * 1024, work_memory_kept_bytes: 2048,
                                     roomier_memory_bytes: 120 * 1024, variables_go_far: true,
                                     # The wait sends the sprite table and the scroll from a copy, so
                                     # a pass places them in it before its wait, as the Color's does.
                                     # Each picture's pieces name its palette (Backends::SNES::Art). A
                                     # sprite that follows its poses' lists is not made yet.
                                     pose_lists: :own,
                                     # A pool as tables side by side where it fits, else as lists;
                                     # a record for each thing where a game asks
                                     # (Backends::PoolLayout::OWN_LAYOUTS says why).
                                     pool_layouts: %i[tables lists records].freeze,
                                     # A pool's sprites read its order: copying 97 things into
                                     # lists of their own cost two fifths of a frame
                                     # (DSL::Pool::OWN_DRAW_ORDER_WAYS).
                                     sprites_read_pool_order: true,
                                     sprites_placed_before_wait: true,
                                     # No cartridge with a motor is made for it.
                                     rumbles: false, plays_bios_start_up: false, whole_screen_size: nil,
                                     # Its mosaic (MOSAIC, $2106) has a switch for each background
                                     # and none for the sprites.
                                     sprites_in_blocks: false,
                                     big_background_tiles: true,
                                     # Video memory takes writes only in the blank or with the screen
                                     # off, and the screen can be switched off line by line.
                                     gives_up_rows: true,
                                     # A painted screen of big pixels is shown on Mode 7's layer,
                                     # whose matrix reads half a pixel a step
                                     # (Backends::SNES::Runtime::PaintDoubled).
                                     shows_bigger_pixels: true,
                                     # 32K of battery-backed RAM: the most a plain LoROM board of the
                                     # console's day carries, in one bank, $70 (SNES::Runtime::Saving).
                                     # A Super FX cartridge keeps more (SNES_VARIANTS).
                                     save_memories: SNES_PLAIN_SAVE_MEMORIES,
                                     extension: ".sfc")

    # The Sega Genesis: a 320×224 screen, pads of seven buttons each (the D-pad, A, B, C and Start:
    # no Select and no shoulder buttons; a six-button pad adds X and Y, which a game can read, and Z
    # and Mode, which it cannot), 80 sprites and 20 of them on a row, two backgrounds of tiles,
    # nothing that turns, four lists of sixteen colours, and colours of 9 bits, three to a channel.
    # Five pads: the first port's, and four on a Team Player in the second
    # (Genesis::Runtime::Frame#emit_team_player_read). What each verb does on it is
    # Console::Answers::Genesis's to say.
    GENESIS = Description.new(name: :genesis, title: "Sega Genesis", screen_width: 320, screen_height: 224,
                              buttons: %i[a b c start right left up down x y].freeze, controllers: 5,
                              holds_background_above_row: false, background_box: nil, cells_in_front: true,
                              draws_solid_first_colour: true,
                              sprites_over_cells_in_front: true, save_memories: GENESIS_SAVE_MEMORIES, glides_recordings: true,
                              sets_main_volume: false, sprites: 80, sprite_places: 80, fm_voices: 6,
                              # The area is kept in memory (Genesis::Lowering::Paint#emit_inside).
                              area_clips_called_routines: true,
                              # A row of the screen shows at most 20 entries of the sprite table (16
                              # on a screen of 256 across), and an entry here is one piece of a
                              # picture, up to 32×32. The first 20 that reach the line are kept,
                              # front-most first, and drawn front-most first until 320 pixels are
                              # spent: each spends its whole width, its blank pixels and those off
                              # the screen too (measured in Genesis Plus GX).
                              sprites_a_row: 20, sprite_pieces_drawn_a_line: 20, sprite_pixels_drawn_a_line: 320,
                              sprite_piece_shape: :rectangles,
                              # One entry holds up to four tiles across, so words written in the
                              # game are drawn as sprites of that width, not one for each letter.
                              text_sprite_width: GenesisHardware::SPRITE_MOST_CELLS * GenesisHardware::CELL_PIXELS,
                              # The table's 80 rows, filled from the sprite furthest back, so past
                              # them the pieces in front are not drawn (measured in Genesis Plus GX).
                              sprite_pieces_drawn_a_screen: 80, sprite_table_filled_from: :back,
                              turning_sprites: false,
                              # Every sprite picture is covered by pieces of whole 8×8 tiles, up to
                              # four across and four down (Backends::SpritePieces.cover).
                              sprite_sizes: nil, tile_planes: nil,
                              # Two planes of tiles that scroll. The window plane is a third, but it
                              # only covers whole rows of tiles and the build does not use it.
                              backgrounds: 2, turning_backgrounds: 0, backgrounds_beside_turning: 0,
                              bar_is_a_background: false, bar_shares_display: true,
                              # The build writes video RAM only in the gap between frames.
                              changes_cells_while_drawing: false,
                              # Nothing mixes one layer into another by degrees, and the shadow and
                              # highlight modes halve and brighten the whole picture, not a layer.
                              blends: false, fades_by_brightness: false, mixes_by_half: false, subtracts_behind: false, list_colors: 16, color_bits: 3,
                              # A painted screen is kept in work RAM and copied to the console
                              # whole before it is shown, so it holds one picture.
                              painted_pages: 1, clock_keeps_date: false, clock_always_present: false,
                              # 262 lines of 3420 cycles of the console's master clock: sixty frames
                              # a second and a little under. A plain sound driver wakes twice a
                              # frame. The Genesis's own Z80 drivers wake once a frame: the Z80's
                              # one interrupt is the vertical blank and the driver runs from it
                              # (sonicretro/s2disasm, s2.sounddriver.asm zVInt; sonicretro/skdisasm,
                              # Sound/Z80 Sound Driver.asm zVInt). The timer wakes twice in each
                              # frame instead, 448,020 master cycles apart, a default kept from
                              # when a wake walked one tick at most. A wake walks every tick that
                              # is due, up to 14: in a song with a sound effect, a moving music
                              # volume and a wave sounding, at 60 wakes a second, 15 made a pass
                              # late, and 17 disagreed with the interpreter without the wave.
                              sound_timer_rate: Rational(53_693_175, 448_020),
                              sound_shapes_step_by_time: true, sound_player_steps_slides: true,
                              sound_walks_every_due_tick: true, sound_most_ticks_a_wake: 14,
                              cycles_a_second: 53_693_175, cycles_a_frame: 896_040,
                              # The sound program's requests wait for their pass's end in a game on
                              # a sound timer (Genesis::Runtime::Wakes). A request with
                              # `now: true` plays at the call, as the old sound does, with
                              # the requests the pass sent before it (Wakes' rt_wakes_call).
                              cycles_a_line: 3420, timer_requests_wait_for_pass_end: true,
                              timer_at_call_requests_unstamped: true, timer_takes_effects_at_call: true,
                              call_rounds_ticks: true,
                              # A game with no timer holds its sound requests in the queue until its
                              # pass ends too, while the blank interrupt moves the old sound on
                              # (Genesis::Runtime::Wakes.emit_held).
                              sound_requests_wait_for_pass_end: true,
                              # Only the Genesis's wakes do not hear the last request alone.
                              timer_hears_last_request_alone: false,
                              # No timer hands the sound chip samples: the sound processor writes a
                              # recording to the FM chip's sixth voice, a byte at a time, and its program
                              # (IR::Backends::Genesis::Runtime::Recordings) takes this many a second.
                              samples_a_copy: nil, sample_timer_step: nil, sample_timer_counts: nil,
                              recordings_at_once: 1, mixes_recordings: false,
                              recording_voice_hz: 13_000, lowest_square_hz: 109, voice_output_hz: 223_722,
                              # Lists and pools go in the work RAM past the runtime's own places.
                              largest_memory_bytes: 64 * 1024,
                              # All 64K of work RAM is in view from the cartridge's code, so every
                              # variable is there; the stack, the runtime's own state and a painted
                              # screen's copy of the picture take some of it first (see
                              # Backends::Genesis::Memory).
                              work_memory_bytes: 64 * 1024, work_memory_kept_bytes: 4096,
                              roomier_memory_bytes: 0, variables_go_far: false,
                              # The wait sends the sprite table and the scroll from a copy, so a
                              # pass places them in it before its wait, as the Super Nintendo's does.
                              # Each picture's pieces name its palette, cut against the list it
                              # follows (Backends::Genesis::Lowering::Picture#followed_list_of).
                              pose_lists: :followed,
                              # A pool as tables side by side where it fits, else as lists; a record
                              # for each thing where a game asks (Backends::PoolLayout::OWN_LAYOUTS
                              # says why).
                              pool_layouts: %i[tables lists records].freeze,
                              sprites_placed_before_wait: true,
                              # No cartridge with a motor is made for it.
                              rumbles: false, plays_bios_start_up: false, whole_screen_size: nil,
                              # It has no mosaic.
                              sprites_in_blocks: nil,
                              extension: ".gen")

    # The PlayStation: a 320×240 screen, a pad whose buttons a game names by the shared names (Cross
    # is :a, Circle :b, Triangle :x, Square :y, L1 and R1 :l and :r, and L2 and R2 :l2 and :r2),
    # pictures drawn by a graphics chip with no limit of sprites on a row, colours of fifteen bits
    # and lists of 256 of them. What each verb does on it is Console::Answers::PS1's to say.
    PLAYSTATION = Description.new(name: :ps1, title: "PlayStation", screen_width: 320, screen_height: 240,
                                  # An NTSC frame is 263 lines (psx-spx, "GPU Timings").
                                  cycles_a_line: Rational(566_122, 263),
                                  buttons: %i[a b select start right left up down r l x y l2 r2].freeze,
                                  # Four pads: the first port's, and three on a Multitap in the second
                                  # (PS1::Runtime::Pads).
                                  controllers: 4,
                                  # A background is a picture the graphics chip draws, so it can be held to
                                  # a box (the chip's drawing area) that nothing else uses. A recorded note
                                  # can glide: its voice's pitch is a register written while it plays.
                                  holds_background_above_row: false, background_box: :own_window, glides_recordings: true, sets_main_volume: true,
                                  # The chip draws whatever it is sent in the order sent, so the
                                  # cells a map marks in front are sent again after the sprites
                                  # (PS1::Runtime::Tiles).
                                  cells_in_front: true, sprites_over_cells_in_front: true,
                                  draws_solid_first_colour: true,
                                  # The area is kept in memory (PS1::Lowering::Paint#emit_inside).
                                  area_clips_called_routines: true,
                                  # The graphics chip draws every sprite each frame as a textured rectangle,
                                  # so the number is the framework's, not the hardware's: every place a game
                                  # can keep is drawn, as the interpreter draws every sprite a frame shows.
                                  # The build's table of a pass's sprites has a row for each place, and
                                  # the build refuses more places (PS1::Runtime::Tiles::MOST_SPRITES), so
                                  # sprite_pieces_drawn_a_screen stays nil.
                                  sprites: 512, sprite_places: 512,
                                  # Nothing limits a row: the chip draws whatever it is sent.
                                  # The chip draws a turned or resized sprite as a textured quad.
                                  sprites_a_row: nil, sprite_pieces_drawn_a_line: nil, turning_sprites: true,
                                  sprite_sizes: nil, tile_planes: nil,
                                  # ...and a turned background the same way, beside the others, as the Advance shows it.
                                  backgrounds: 4, turning_backgrounds: 1, backgrounds_beside_turning: 2,
                                  # A status bar is one more plane the chip draws, kept to its rows by where it
                                  # is drawn, so it shares nothing with anything else.
                                  bar_is_a_background: true, bar_shares_display: false,
                                  # Video RAM can be written while a frame is drawn.
                                  changes_cells_while_drawing: true,
                                  # The chip mixes by halves and sums, never by sixteen steps, so a fade is
                                  # walked colour by colour.
                                  blends: false, fades_by_brightness: false, mixes_by_half: true, subtracts_behind: false, list_colors: 256,
                                  color_bits: 5,
                                  # A tear-free painted screen is two pictures in video RAM, one drawn
                                  # while the other is shown.
                                  painted_pages: 2, clock_keeps_date: false, clock_always_present: false,
                                  # The processor's clock, and the cycles of it one NTSC frame
                                  # takes, as measured in Beetle PSX (the sound chip makes a pair of
                                  # samples every 768 cycles: test_ps1_boot.rb). A plain sound
                                  # driver wakes once a frame, libsnd's SS_TICK60, the vertical
                                  # blank, as games do (SotN and Tomba call SsSetTickMode(
                                  # SS_TICK60): sotn-decomp, src/dra/sound.c; psx_tomba,
                                  # src/main/audio/sound.c). A frame comes a little under 60 times
                                  # a second and a Score ticks 60 times (Audio::Score::FRAME_RATE),
                                  # which a wake that walks every tick that is due keeps. At that
                                  # one wake a frame a wobble, a swell and a shape are stepped once
                                  # a wake; a game's own rate steps them by time (Audio::ShapeClock).
                                  sound_timer_rate: Rational(33_868_800, 566_122), sound_walks_every_due_tick: true,
                                  sound_timer_by_default: true, sound_shapes_step_by_time: true,
                                  sound_most_ticks_a_wake: 12,
                                  cycles_a_second: 33_868_800, cycles_a_frame: 566_122,
                                  # A pass's sound requests are applied at the blank that ends it
                                  # (PS1::Runtime::SoundClock).
                                  sound_requests_wait_for_pass_end: true,
                                  # The sound chip's 24 voices each read a recording of their own. Four of
                                  # them are the game's square, wave and noise voices
                                  # (Backends::PS1::SPUWrites::VOICES), so 20 are left for recordings, and
                                  # the build plays 16 at once, on voices 4 to 19 (Runtime::Recordings).
                                  # Sixteen, and not 20, because a recording past the console's number is
                                  # dropped and counted (Reference::Mixer#record_drop), and the desktop, web
                                  # and Ruby builds made as the PlayStation mix their recordings in a mixer
                                  # of 16 voices (Audio::Sound::MIXER_VOICES): at 20 the console would sound
                                  # a play those builds drop. Sixteen is also the framework's number on
                                  # every console that mixes, so a game sized for one fits the others.
                                  samples_a_copy: nil, sample_timer_step: nil, sample_timer_counts: nil,
                                  recordings_at_once: 16, mixes_recordings: true,
                                  recording_voice_hz: 44_100, lowest_square_hz: nil, voice_output_hz: 44_100,
                                  # Every voice reads a loop out of sound memory (Backends::PS1::SoundMemory).
                                  voices_read_sound_memory: true,
                                  # Lists and pools go in main RAM with the program after them
                                  # (Backends::PS1::Memory): 2 megabytes less the BIOS's 64K and the
                                  # stack's 32K, which the two share. The build says whether they fit
                                  # together once it knows how big the program came to.
                                  largest_memory_bytes: 1952 * 1024,
                                  work_memory_bytes: 1952 * 1024, work_memory_kept_bytes: 4096,
                                  roomier_memory_bytes: 0, variables_go_far: false,
                                  # A pass's drawing is sent to the graphics chip as its wait begins, its
                                  # sprites placed before it, so the frame after the wait shows the pass
                                  # just ended (Runtime::Tiles' rt_tiles_draw; test_frame_pairing.rb
                                  # holds it to that on the PlayStation's run). Each pose is a picture
                                  # of its own, drawn from its own list.
                                  pose_lists: :followed,
                                  # A pool as tables unless a game names another
                                  # (Backends::PoolLayout::OWN_LAYOUTS says why).
                                  pool_layouts: %i[tables lists records].freeze,
                                  sprites_placed_before_wait: true,
                                  rumbles: false, plays_bios_start_up: false, whole_screen_size: nil,
                                  extension: ".exe",
                                  # The R3000 keeps the last 4K of code it ran (psx-spx, "Memory Map").
                                  code_cache_bytes: 4096,
                                  # Its graphics chip fills a face from corners on whole pixels, not by
                                  # rows' middles (Backends::PS1::PolygonFill).
                                  face_fill_by_row_middles: false,
                                  # Nothing limits how many colors the screen holds, so the light on
                                  # a side moves a level of a color at a time.
                                  light_steps: 32)

    # DOS: a PC with a VGA card, an AdLib and a Sound Blaster, running a 32-bit program for a 486
    # (an MZ EXE). The plain console is VGA mode 13h: 320 × 200 pixels of 256 colours, each colour
    # six bits a channel through the card's palette. The card has no sprites and no tiles: the
    # processor draws everything into memory, so a sprite is pixels the processor copies and the
    # number of them is the framework's, not the hardware's. A frame is one vertical retrace, about
    # 70 a second. The keyboard is the pad: the arrows, Ctrl and Alt for A and B, Enter and Right
    # Shift for Start and Select, Z and X for L and R. What each verb does on it is
    # Console::Answers::DOS's to say; the design is written atop Backends::DOS.
    DOS = Description.new(name: :dos, title: "DOS", own_build_name: "the DOS build",
                          own_sentence_name: "DOS",
                          screen_width: 320, screen_height: 200,
                          buttons: %i[a b select start right left up down r l].freeze, controllers: 1,
                          save_memories: DOS_SAVE_MEMORIES, save_memory_by_need: true,
                          # A background is pixels in the processor's own picture, so it is held to a box
                          # as a rectangle the drawing stays inside, kept in memory the way a painted
                          # screen's area is (the same as the PlayStation's).
                          # ...and kept to the rows above a row the same way, which costs nothing more.
                          holds_background_above_row: true, background_box: :own_window, glides_recordings: false,
                          draws_solid_first_colour: true,
                          # The AdLib's chip has no main volume register, so the build lowers every voice's carrier level
                          # by it (OPL2.level_for, `main_volume:`), the beep's channel included.
                          sets_main_volume: true,
                          # The beep has channel 0 of that chip to itself (Backends::DOS::ChipWrites::BEEP_CHANNEL).
                          beep_has_own_voice: true,
                          area_clips_called_routines: true,
                          # Each picture is kept as places of the card's one palette,
                          # so each pose of a sprite is drawn in its own list's colours.
                          pose_lists: :own,
                          # Nothing in the card limits sprites: the processor draws each one, so the limit is
                          # time. 256 shown, as many as a 386 draws in a frame of small ones.
                          sprites: 256, sprite_places: 512,
                          sprites_a_row: nil, sprite_pieces_drawn_a_line: nil, turning_sprites: true,
                          sprite_sizes: nil, tile_planes: nil,
                          backgrounds: 4, turning_backgrounds: 1, makes_turning_backgrounds: true, backgrounds_beside_turning: 2,
                          bar_is_a_background: false, bar_shares_display: false,
                          # The processor writes the picture's memory whenever it likes.
                          changes_cells_while_drawing: true,
                          # The card's palette changes what a number looks like, and nothing mixes two
                          # layers, so a fade is walked colour by colour, which the palette makes cheap.
                          blends: false, fades_by_brightness: false, mixes_by_half: false, subtracts_behind: false,
                          # 256 colours at once, from the card's palette. Each palette entry holds six bits a
                          # channel (DOSHardware::DAC_BITS), more than the five a game's colour has, so every
                          # colour a game names is shown exactly as written.
                          list_colors: 256, color_bits: 5,
                          # Every painted screen is tear-free already: the game paints one picture in memory,
                          # and the rows that changed are copied to the card in the retrace. There is one such
                          # picture, not two shown in turn, so what a game paints once stays painted.
                          painted_pages: 1,
                          # The PC's clock chip (the CMOS clock) keeps the date and the time.
                          clock_keeps_date: true, clock_always_present: true,
                          # The dots the card counts, and the dots one frame takes: 449 lines of
                          # 800. A plain sound driver wakes 140 a second on the PC's interval timer,
                          # which a DOS game sets itself, as a DOS game's AdLib music driver does:
                          # two wakes in a 70 a second frame, the rate Keen Dreams plays its music
                          # at (keendreams/keen, id_sd.c t0CountTable). The timer chip counts
                          # 1,193,182 a second (OSDev wiki, "Programmable Interval Timer"), which
                          # 140 does not divide, so a game's wakes are a little off the rate it
                          # names, as they were in DOS games. A wake walks up to 8 ticks, measured
                          # at 60 and 140 wakes a second: 10 or more come late or disagree with
                          # the interpreter, and 9 held only at 140.
                          sound_timer_rate: Rational(140), sound_walks_every_due_tick: true,
                          sound_most_ticks_a_wake: 8,
                          cycles_a_second: DOSHardware::DOT_CLOCK,
                          # A driver's timer hears what a pass asked from the first wake after
                          # the pass ends: the runtime keeps the requests until the pass's wait
                          # ends (Runtime::Music, rt_music_pass_close).
                          timer_requests_wait_for_pass_end: true,
                          # The only console still to play the old way.
                          timer_at_call_requests_unstamped: true,
                          # Measured on the programs this build writes.
                          start_number_statement_bytes: 14, start_table_copy_bytes: 300,
                          cycles_a_frame: DOSHardware::LINES_A_FRAME.fetch(:mode_13h) * DOSHardware::DOTS_A_LINE,
                          # The processor mixes recordings into one stream the Sound Blaster plays by DMA,
                          # so a recording can be shaped, and no sound chip's timer hands out samples.
                          samples_a_copy: nil, sample_timer_step: nil, sample_timer_counts: nil,
                          recordings_at_once: 8, mixes_recordings: true,
                          recording_voice_hz: nil, lowest_square_hz: nil,
                          mix_rates: DOSHardware::SOUND_BLASTER_RATES,
                          # The AdLib's chip makes a sample 49716 times a second.
                          voice_output_hz: DOSHardware::ADLIB_RATE,
                          # A list or a pool lives in a segment, which holds 64K.
                          largest_memory_bytes: DOSHardware::SEGMENT_SIZE,
                          # The variables are in one segment (64K, less the stack and the runtime's own
                          # state); lists and pools that do not fit go in segments of their own, in the
                          # 640K less DOS and the program: 384K are kept for them.
                          work_memory_bytes: DOSHardware::SEGMENT_SIZE, work_memory_kept_bytes: 8192,
                          roomier_memory_bytes: 384 * 1024, variables_go_far: false,
                          # The pass draws into a back picture and the wait copies it to the card, so a
                          # pass places its sprites and scroll before the wait.
                          sprites_placed_before_wait: true,
                          rumbles: false, plays_bios_start_up: false, whole_screen_size: nil,
                          extension: ".exe",
                          # The 486's cache is 8K, shared by code and data.
                          code_cache_bytes: 8192,
                          # The processor fills a face as the interpreter does, from rows' middles.
                          face_fill_by_row_middles: true)

    # Each console's description is reached through its kit (Console::Kit, Console.described).

    # The consoles a game names as the ones it is for, as a frozen list of names: one name or a list of them.
    # A name no console has, or no name at all, is refused, since no console is the one a game is
    # for when it names none. +setting+ is what the game wrote them in (`consoles:` where the
    # game is named, `t.consoles` in its Rakefile), so both are checked alike and the refusal says
    # which.
    def self.refuse_unknown_consoles!(consoles, setting:)
      named = Array(consoles).map(&:to_sym)
      named.each { |name| described(name) }
      if named.empty?
        raise ArgumentError, "#{setting} names no console. Name the consoles the game is for: #{Console.how_to_name_consoles}"
      end

      named.freeze
    end
  end
end
