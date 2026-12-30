# frozen_string_literal: true

require_relative "runtime/boot"
require_relative "runtime/int32"
require_relative "runtime/calls"
require_relative "runtime/frame"
require_relative "runtime/lists"
require_relative "runtime/picture"
require_relative "runtime/picture_groups"
require_relative "runtime/sprite_tile_loads"
require_relative "runtime/tile_copies" # The blank's copies of tiles, each looked at once it is made
require_relative "runtime/paint"
require_relative "runtime/sound"
require_relative "runtime/music"
require_relative "runtime/effects"
require_relative "runtime/effects_at_once" # The cap on effects running at once
require_relative "runtime/effect_table"
require_relative "runtime/sound_bank"    # The bank of work memory the sound program's big state is in
require_relative "runtime/driver_timer" # The sound program on a sound driver's timer
require_relative "runtime/line_wakes" # Its wakes where a recording has the timer
require_relative "runtime/clips"
require_relative "runtime/rumble"
require_relative "runtime/kept_sprites"
require_relative "runtime/big_maps"
require_relative "runtime/saving"

module VBlank
  module IR
    module Backends
      class GBC
        # The runtime every Game Boy Color cartridge carries, in bank 0 where every routine of the
        # game can reach it: from power-on to the game's first line (Boot), the arithmetic (Int32),
        # calls between banks and the runtime's numbers (Calls), the frame and the buttons (Frame),
        # the lists (Lists), the picture (Picture, and Paint for a painted screen) and the sound
        # (Sound).
        #
        # The game's code (GBC::Lowering) calls its routines by their labels (rt_wait_vblank,
        # rt_list_push, rt_far_word...), with the numbers on the stack (Runtime::Calls).
        module Runtime
          module_function

          # The runtime's own places in work memory, asked for before the game's.
          #
          # ### Which places are held in the half always in view
          #
          # In a game that switches work memory banks, a place is held there if code reads it with
          # a bank other than 1 in view. The build stops rather than put it in bank 1.
          #
          # - The recording's places: the timer's and the blank's interrupts.
          # - The sound driver's and the player's places: the wake and the blank's interrupt.
          # - What grows with the effects and did not fit the sound bank: asks and wakes, with the
          #   sound bank in view.
          # - The motor's places: the blank's interrupt.
          # - The painter's lists and state: the painter, which adds to them with a tile bank in view.
          # - The frame's, the picture's, the kept sprites' and the big map's state: held as one
          #   group, since the interrupts and the painter read parts of it.
          # - A bend's table (Lowering::Picture#keep_bend_tables): the line interrupt.
          #
          # Not held, since only the game's own side reads them, with bank 1 in view: the table of
          # the sprites placed (Picture::DRAWN), the colours drawn now, the copy of a big map's grid
          # and its cells for the blank.
          # +art+ is what the game's pictures were made into (GBC::Art), +effects+ its sound
          # effects (GBC::Music#effects). +together+ means it has picture groups with more than one
          # slot (Frame#emit_groups_together). +bar_rows+ is how many rows of the window's grid its status
          # bars fill, or nil for a game with none (Picture#emit_bar). +slides+ means a note of its music
          # slides its pitch (GBC::Music#slides?), +wobbles+ that one wobbles (GBC::Music#wobbles?), and
          # +shapes+ that a square note sets its shapes (GBC::Music#shapes?). +banked_songs+ means its
          # songs' notes are kept in the cartridge's banks (GBC::Music#banked?), +clips+ that it
          # plays a recording (GBC::Clips#any?), +clip_laps+ that it loops one (GBC::Clips#loops?), and +dark+ that it counts the frames its screen is
          # off for (Lowering#counts_dark_frames?), and +rumble+ that it runs a cartridge's motor
          # (Lowering#rumbles?). +swells+ means a song's note swells by itself in a game that
          # moves the music volume (GBC::Music#swells?). +kept_sprites+ means a sprite placed as it was
          # on the pass before is left as it is (Lowering::Picture#keeps_unchanged_sprites?), and
          # +cells_shown_now+ that it changes a cell on the frame being drawn
          # (Lowering::Picture#cells_shown_now?), and +bar_covers+ that it tells a status bar to
          # cover sprites (Lowering::Picture#bar_covers_sprites?). +tile_loads+ means it loads sprite
          # tiles from the cartridge (Lowering::SpriteTiles#loads_sprite_tiles?), and +tile_runs+
          # that it paints tiles or shows `tile_pictures` (Lowering::TileRuns#paints_tile_runs?).
          # +song_entries_in_banks+
          # means its songs' entries are kept in a bank, and copied out as each song starts
          # (GBC::Music#entries_in_banks?). +tune_plays_once+ means a song it plays as a tune plays once
          # (GBC::Music#tune_plays_once?). +walks_colors+ means it fades or tints (Lowering#walks_colors?).
          def reserve(memory, art:, effects: [], together: false, bar_rows: nil, slides: false, pans: false, wobbles: false, waves: false,
                      shapes: false, swells: false, noise_swells: false, banked_songs: false, clips: false, clip_laps: false, dark: false,
                      rumble: false, kept_sprites: false, holds_music: false, effect_table: false, cells_shown_now: false,
                      bar_covers: false, tile_loads: false, tile_runs: false, song_entries_in_banks: false, tune_plays_once: false, effect_clock_step: nil,
                      effect_tempo_step: nil, effect_tempo_now: false, driver_timer: false, walks_colors: false, grids_kept: false, shadow_map: false,
                      sets_cells: false, songs: false, lent_sprites: 0)
            # Must be first: the walk's tables share a page, and the first place there is fits them whole.
            Picture.reserve_walk_tables(memory) if walks_colors
            SpriteTileLoads.reserve(memory) if tile_loads
            Clips.reserve(memory, laps: clip_laps) if clips
            DriverTimer.reserve(memory, driver_timer) if driver_timer
            sounds = songs || clips || !effects.empty?
            banks = art.painting? || shadow_map || sets_cells || DriverTimer.requests?(memory)
            memory.switches_banks! if banks
            sound = { effects: effects, slides: slides, pans: pans, wobbles: wobbles, shapes: shapes, waves: waves, swells: swells,
                      noise_swells: noise_swells, banked: banked_songs, holds: holds_music, effect_table: effect_table,
                      entries_in_banks: song_entries_in_banks, tune_plays_once: tune_plays_once, effect_clock_step: effect_clock_step,
                      effect_tempo_step: effect_tempo_step, tempo_now: effect_tempo_now }
            # What the blank's and the lines' interrupts, the painter and the sound program read
            # stays in the half always in view, since other banks are in view while they run.
            memory.always_in_view do
              TileCopies.reserve(memory, runs: tile_runs, loads: tile_loads)
              # With a request list, the sound program's places come before the picture's, so a
              # game near the end of the always-there half puts the picture's there last.
              reserve_sound(memory, driver_timer, sound) if driver_timer
              Rumble.reserve(memory) if rumble
              KeptSprites.reserve(memory) if kept_sprites
              Frame.reserve(memory, together: together, dark: dark)
              Picture.reserve(memory, lends: art.lending, groups: art.groups?, bar_rows: bar_rows, rooms: art.rooms.any?,
                                      cells_shown_now: cells_shown_now, bar_covers: bar_covers, painting: art.painting? && !sets_cells,
                                      grids_kept: grids_kept, shadow_map: shadow_map, drawn: !banks,
                                      lent_sprites: lent_sprites)
              BigMaps.reserve(memory)
              Paint.reserve(memory, painting: art.painting?)
              reserve_sound(memory, driver_timer, sound) if !driver_timer && sounds
            end
            # A game with no sound keeps the player's places all the same and never reads them, so
            # they can go anywhere.
            reserve_sound(memory, driver_timer, sound) unless driver_timer || sounds
          end

          # The sound program's places, and the list of the effects a game holds sounding at once.
          def reserve_sound(memory, driver_timer, settings)
            Music.reserve(memory, **settings)
            return unless settings[:effect_table] && driver_timer && driver_timer.effects_at_once

            EffectsAtOnce.reserve_list(memory, settings[:effects].length)
          end

          # The runtime's sections: the processor's entry points, and everything else in one.
          # +main+ is the label of the game's main routine, called in its own bank; +art+ is what its
          # pictures were made into (GBC::Art), which the runtime puts in the console at power-on;
          # +music_level+ is where the game keeps how loud its music is (nil for at full), +songs+
          # whether it has any songs at all, +music+ its songs and sound effects (GBC::Music, nil for
          # none), and +frame_begins+ the label of the game's routine run at each frame boundary
          # (its timers moving on, GBC::Timers), or nil for none. +runs+ are the tiles it paints from
          # lists (Lowering::TileRuns#run_uploads), and +drawn_palettes+ where it keeps the colours its
          # pictures are drawn in now, for a game that draws a background in others (nil for none).
          # +big_maps+ is where a game with a map bigger than the grid keeps its copy of the grid and
          # the list of cells for the blank (Runtime::BigMaps), or nil. +together+ is as for #reserve.
          # +clips+ is the game's recordings (GBC::Clips), or nil for a game that plays none. +rows_bent+
          # means it bends a background's rows (LoweringPlan#row_bends).
          # +count_at+ is where a game that counts the frames its screen is off for keeps
          # IR::Frames::COUNT (Frame#emit_add_dark_frames). +banked_colors+ means its backgrounds' colour
          # tables are kept in banks (Runtime::Picture#emit_background_colors_far). +fills+ means
          # it fills a list through rt_list_fill (Lists#emit_fill), and +queues+ that it pushes bytes or takes
          # from a list's front (Lists#emit_queue_routines), and +half_queues+ that it pushes onto a list
          # of halves or takes one from the front (Lists#emit_queue_routines). +sprites_over_picture+
          # means its sprites are shown over a painted screen (`sprite ..., over_picture: true`), so the
          # sprite layer is on there. +indexes_in_banks+ means the tables of where its pictures, its
          # screens' tiles and colours and its maps are kept are in a bank (GBC#roomier_view).
          # +byte_divides+ means it divides by a byte written in it (Lowering#divides_by_written_bytes?).
          # +saves+ means it reads or writes save memory (Runtime::Saving). +save_list_moves+ means it moves
          # a whole list to or from save memory (Lists#emit_save_moves).
          # +list_packs+ means it copies a list's items into a list of bytes as one run (Lists#emit_list_pack).
          # +clamps_outside+ means it holds a number between ends of up to two bytes
          # (Lowering#clamps_outside?), +clamps_to_floor+ that it holds one at a floor alone
          # (Lowering#clamps_to_floor?). +far_words+ means it reads a picked cell from a banked table
          # (Lowering#reads_far_words?). +far_copies+ is the copy it carries to fill a list from a
          # table kept in the banks, or nil (Lowering#bank_copy_form), and +loads+ the forms of
          # whole-table copy the game makes (Lowering#list_load_forms). +bank_runtime_routines+
          # means its walk of the colours and its save routines are kept in a bank and called there
          # (GBC#roomier_view).
          # +paint_records+ means it paints a background on a painted screen (Lowering#paints_records?).
          # +walks_by_share+ means a fade or a tint of it moves by a share (Lowering#walks_by_share?).
          # +walks_colors+ is as for #reserve. +sprite_roles+ is how many
          # bytes of a sprite's on, scene and pose it reads (GBC::NarrowVariables::Roles), whole when none.
          # +rects_by_edges+ and +rects_by_size+ mean it paints a rectangle given its edges and one given
          # its size (Lowering#paints_rects_by_edges?), so the runtime carries the entry for each.
          # +drops_cells+ means a grid put up takes out the cells still to write on the one it replaces
          # (Lowering::Picture#drops_cells_on_put_up?), and +drops_bar_cells+ the same for the
          # window's grid (Lowering::Picture#drops_bar_cells_on_put_up?).
          # +scrolls_view+ means it scrolls a background or a camera (Lowering::Picture#scrolls_view?), and
          # +holds_big_views+ that it puts a big map up where its scroll follows at once
          # (Lowering::Picture#holds_big_views?).
          # +switches_display_off+ means the game can switch the display off after its first frame
          # (Lowering::Picture#switches_display_off_after_start?).
          # +shadow_map+ means it keeps a copy of each map in work memory (Lowering::Picture#shadow_map?), which every
          # cell it changes and every map put up is stored into (Picture::SHADOW_BANK).
          # +plays_on+ means its songs and sound effects play on once it is over (IR::Tunes.plays_past_end?).
          def sections(memory, main:, art:, music_level: nil, songs: false, plays_on: false, sounds: false, rows_bent: false, music: nil, frame_begins: nil, runs: [],
                       drawn_palettes: nil, big_maps: nil, together: false, bar_rows: nil, bar_maps: false, clips: nil,
                       count_at: nil, banked_colors: false, fills: false, queues: false, half_queues: false,
                       queue_sets: false, half_queue_sets: false,
                       sprites_over_picture: false, indexes_in_banks: false, byte_divides: false, saves: false, save_list_moves: false, list_packs: false,
                       clamps_outside: false, clamps_to_floor: false, far_words: false, walks_colors: false, channel_fades: false,
                       sprite_roles: nil, shadow_map: false, drops_cells: false, drops_bar_cells: false, rects_by_edges: false, rects_by_size: false, far_copies: nil, loads: [],
                       walks_by_share: false, bank_runtime_routines: false, painted_at_corner: false, paint_records: false,
                       scrolls_view: false, scrolls_view_down: false, holds_big_views: false, switches_display_off: false)
            # A game whose songs are kept in banks notes every bank the runtime puts in view, for the
            # music player to put back (SM83#select_rom_bank, Music::BANK_NOTED); one that plays a
            # recording writes down every bank put in view, for the timer to put back (Runtime::Clips).
            shown = memory[Clips::SHOWN] if Clips.any?(memory)
            asm = SM83.new("runtime", home: :fixed, **bank_switch_notes(memory))
            aside = SM83.new("boot_aside", home: :banked) if DriverTimer.requests?(memory)
            # What the copies of several blanks ask between them, out of the part always in view.
            shares = SM83.new("upload shares", home: :banked) if Picture.upload_shares?(memory)
            # The routines of the runtime that a game too big for the part always in view keeps in
            # a bank (GBC#roomier_view). A routine may go here only if it leaves the window into the
            # banks alone (it switches no ROM bank, and reads no bank but its own), no interrupt
            # runs it, and it is called with call_banked, or with call_far if it reads numbers off
            # the stack. Anything it calls in the part always in view can be reached from there.
            banked = SM83.new("banked runtime", home: :banked) if bank_runtime_routines && (walks_colors || saves)
            saving = banked if saves
            args_at = Calls.args_at(far: !saving.nil?)
            # Switching the display off while playing restarts its frame, so the sound timer is set
            # again (+switches_display_off+, Lowering::Picture). Must be set before the picture's
            # code is written, which asks it.
            timer = music&.driver_timer
            memory.restarts_screen_timer! if timer && !timer.blank && !clips && switches_display_off
            Boot.emit(asm, main: "rt_main", clips: !shown.nil?, backdrop: art.backdrop_at_power_on, memory: memory, aside: aside)
            Boot.emit_display_off(asm)
            Boot.emit_clear(asm)
            Int32.emit(asm, memory, byte_divides: byte_divides)
            Calls.emit(asm, memory, clamps_outside: clamps_outside, clamps_to_floor: clamps_to_floor, far_words: far_words)
            Frame.emit(asm, memory, together: together, count_at: count_at, songs: songs, rows_bent: rows_bent, plays_on: plays_on, sounds: sounds)
            Lists.emit(asm, memory, fills: fills, queues: queues, half_queues: half_queues,
                                    save_moves: save_list_moves, packs: list_packs, queue_sets: queue_sets,
                                    half_queue_sets: half_queue_sets, far_copies: far_copies, loads: loads,
                                    save_asm: saving, save_args_at: args_at)
            Picture.emit(asm, memory, sprite_tiles: art.sprite_tiles.length, background_tiles: art.background_tiles.length,
                                      runs: runs, drawn_palettes: drawn_palettes, lends: art.lending,
                                      palettes_in_use: art.palettes_in_use, groups: art.groups?, bar_rows: bar_rows,
                                      bar_maps: bar_maps, rooms: art.rooms.any?,
                                      room_colors: art.room_colors?, lent_families: art.lent_families?,
                                      backdrop: art.first_screen_backdrop, banked_colors: banked_colors,
                                      first_kept_list: art.first_kept_list, tall_pieces: art.tall_pieces?,
                                      sprites_over_picture: sprites_over_picture, indexes_in_banks: indexes_in_banks,
                                      walks_colors: walks_colors, channel_fades: channel_fades, shadow_map: shadow_map,
                                      walks_by_share: walks_by_share, walk_asm: (banked if walks_colors), share_asm: shares,
                                      lent_sprites: (art.lent_sprite_count if art.lists_paged?),
                                      drops_cells: drops_cells, drops_bar_cells: drops_bar_cells,
                                      rows_bent: rows_bent, scrolls: scrolls_view,
                                      scrolls_down: scrolls_view_down)
            BigMaps.emit(asm, memory, buffer: big_maps&.first, staged: big_maps&.last, repeats: art.big_maps_repeat?,
                                      scrolls: scrolls_view, held: holds_big_views,
                                      timed_sound: DriverTimer.any?(memory) || !clips.nil?, drops_cells: drops_cells)
            Paint.emit(asm, memory, painting: art.painting?, map_count: art.square_maps.length, bar: !bar_rows.nil?,
                                   rects_by_edges: rects_by_edges, rects_by_size: rects_by_size, at_corner: painted_at_corner,
                                   records: paint_records)
            Sound.emit(asm, memory)
            # The sound program's routines run with its own bank in view (Memory#in_sound_view).
            memory.in_sound_view { Music.emit(asm, memory, level: music_level, songs: songs, rows_bent: rows_bent, effects: music&.effects || [],
                                    by_rank: music&.effects_by_rank || [], fades: music&.fades? || false,
                                    slides: music&.slides? || false, pans: music&.pans? || false,
                                    carries: music&.carries? || false, clock_step: music&.effect_clock_step,
                                    tempo_step: music&.effect_tempo_step, count_at_song_start: music&.effect_count_at_song_start,
                                    on_tune_tempo: !music&.tune_tempo_steps.nil?, timer: music&.driver_timer, blank: music&.blank_plan) }
            if memory.restarts_screen_timer?
              restarts = SM83.new("screen restart", home: :banked)
              DriverTimer.emit_screen_restart(restarts, memory, music.driver_timer)
              DriverTimer.emit_screen_gone(restarts, memory, music.driver_timer)
            end
            Saving.emit(saving || asm, memory, args_at: args_at) if saves
            memory.in_sound_view { Clips.emit(asm, memory, counts: clips.timer_counts, entry_bytes: clips.entry_bytes, lines: clips.rows_bent?) } if shown
            Rumble.emit(asm, memory) if Rumble.any?(memory)
            KeptSprites.emit(asm, memory, lends: art.lends?, tall_pieces: art.tall_pieces?, roles: sprite_roles) if KeptSprites.any?(memory)
            SpriteTileLoads.emit(asm) if SpriteTileLoads.any?(memory)
            emit_start(asm, memory)
            emit_main(asm, main)
            emit_frame_begins(asm, frame_begins)
            [*Boot.vector_sections(clips: !shown.nil?, dark: Frame.dark?(memory),
                                   timer: DriverTimer.any?(memory) && !LineWakes.any?(memory)), asm.section, *Paint.table_sections(maps: art.square_maps, recording: Clips.any?(memory)),
             *aside&.section, *shares&.section, *banked&.section, *restarts&.section]
          end

          # Where the runtime writes down each bank it puts in view, for SM83.new: nil for what no
          # interrupt of the game's needs.
          def bank_switch_notes(memory)
            shown = memory[Clips::SHOWN] if Clips.any?(memory)
            shown ||= memory[DriverTimer::SHOWN] if DriverTimer.any?(memory)
            { bank_noted_at: (memory[Music::BANK_NOTED] if Music.banked?(memory)), bank_shown_at: shown }
          end

          # What a game needs before its first line: its variables that do not start at nought,
          # its lists' headers, and the buttons held from power-on.
          def emit_start(asm, memory)
            asm.label("rt_start")
            asm.call("rt_level_start") if DriverTimer.requests?(memory)
            asm.load(:hl, "game_starts")
            asm.label("rt_start_next")
            asm.load(:a, [:hli])
            asm.load(:e, :a)
            asm.load(:a, [:hli])
            asm.load(:d, :a)
            asm.or_a(:e)
            asm.jump_relative(:z, "rt_start_lists")
            4.times do
              asm.load(:a, [:hli])
              asm.load([:de], :a)
              asm.inc(:de)
            end
            asm.jump_relative("rt_start_next")
            asm.label("rt_start_lists")
            asm.call("rt_lists_start")
            asm.call("rt_picture_start")
            asm.call("rt_paint_start")
            asm.jump("rt_buttons_from_power_on")
          end

          # The game's main routine, in whichever bank it went to.
          def emit_main(asm, main)
            asm.label("rt_main")
            asm.call_banked(main)
            asm.ret
          end

          # What moves on at each frame boundary, once the buttons are read (Reference#advance_frame's
          # middle): the game's timers, through its routine +routine+ in whichever bank it went to,
          # or nothing for a game with none. The music moves on from the frame's interrupt instead.
          def emit_frame_begins(asm, routine)
            asm.label("rt_frame_begins")
            asm.call_banked(routine) if routine
            asm.ret
          end
        end
      end
    end
  end
end
