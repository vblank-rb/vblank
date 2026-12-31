# frozen_string_literal: true

require_relative "runtime/carries"
require_relative "runtime/boot"
require_relative "runtime/int32"
require_relative "runtime/frame"
require_relative "runtime/blank"
require_relative "runtime/lists"
require_relative "runtime/picture"
require_relative "runtime/big_maps"
require_relative "runtime/pose_rooms"
require_relative "runtime/background_box"
require_relative "runtime/paint"
require_relative "runtime/paint_doubled"
require_relative "runtime/paint_doubled_send"
require_relative "runtime/paint_log"
require_relative "runtime/paint_turns"
require_relative "runtime/repeat_log"
require_relative "runtime/text_layer"
require_relative "runtime/tint"
require_relative "runtime/mosaic"
require_relative "runtime/collide"
require_relative "runtime/chip"
require_relative "runtime/chip_paint"
require_relative "runtime/chip_fill"
require_relative "runtime/chip_blit"
require_relative "runtime/chip_sums"
require_relative "runtime/chip_columns"
require_relative "runtime/letterbox"
require_relative "runtime/saving"
require_relative "runtime/sound"
require_relative "runtime/sound_program"
require_relative "runtime/sound_program_recordings"
require_relative "runtime/sound_program_voices"
require_relative "runtime/sound_rows"
require_relative "runtime/strikes"
require_relative "runtime/music"
require_relative "runtime/effects"
require_relative "runtime/driver_wakes"
require_relative "runtime/recordings"

module VBlank
  module IR
    module Backends
      class SNES
        # The runtime every Super Nintendo cartridge carries: from power-on to the game's first line
        # (Boot), the arithmetic (Int32), the frame and the buttons (Frame), the lists (Lists), the
        # picture (Picture), and save memory (Saving) for a game that saves.
        #
        # How its routines are called. With JSL (and they return with RTL), so a routine of the
        # game's in any bank calls them alike; with A, X and Y 16 bits wide, the direct page at
        # $0000 and the data bank at $80 (Boot sets all three, and every routine leaves them so);
        # with their numbers in the working numbers R0, R1, R2... on the direct page
        # (Memory.register), and their answer in R0. A routine may use every working number, A, X,
        # Y and the runtime's scratch as it likes.
        module Runtime
          module_function

          # The runtime's own places in work RAM, asked for before the game's, for a cartridge that
          # carries +carries+ (Carries). A cartridge with a Super FX keeps the chip's waiting loop and
          # the copy of the screen's interrupt it runs meanwhile after the rest, so a plain cartridge's places do not move.
          # +notes_apart+ holds the places the songs' notes apart are read through (Music, "A song's
          # notes apart"), for a try that knows they go apart.
          # +map_places_read+ for a try whose code reads where a map is (MapPlaces).
          def reserve(memory, carries, notes_apart: false, map_places_read: false)
            c = carries
            if c.doubled
              PaintDoubled.reserve(memory, band: c.shown_band,
                                           behind: PaintDoubledSend.behind_for?(band: c.shown_band, dims: c.dims, mosaic: c.mosaic))
            elsif c.painted
              Paint.reserve(memory, chip: c.chip?, text_layer: c.text_layer, turns: c.paint_turns,
                                    watched: c.watches_picture)
            end
            SoundProgram.reserve_blank_path(memory) if c.sound_program && c.sound_timer
            Frame.reserve(memory, controllers: c.controllers, counts_players: c.counts_players)
            Picture.reserve(memory, bar: c.bar?, row_held: c.row_held, alone_flag_in_line_table: c.alone_flag_in_line_table,
                                    bends: c.bends, scene_bends: c.scene_bends,
                                    tile_runs: c.tile_runs, held_runs: c.held_runs, math_turns: c.math_turns,
                                    bar_covers: c.bar_covers, tile_sizes: c.tile_sizes, scene_tiles: c.scene_tiles,
                                    scene_background_tiles: c.scene_background_tiles, third_layer: c.third_layer, boxes: c.boxes,
                                    sprites: c.sprites, map_places_read: map_places_read)
            BigMaps.reserve(memory, third_layer: c.third_layer) if c.big_maps
            BackgroundBox.reserve(memory) if c.boxes
            Tint.reserve(memory, changing_colors: c.changing_colors, dims: c.dims, channel_fades: c.channel_fades)
            Chip.reserve(memory, extra_buttons: c.extra_buttons, controllers: c.controllers) if c.chip?
            Letterbox.reserve(memory, band: c.shown_band) if c.screen_off_round_picture?
            Sound.reserve(memory, queued: c.songs, effects: c.effects.positive?, strikes: !c.effect_clock_step.nil?,
                                  interrupts: !c.effect_tempo_step.nil?) if c.sound
            reserve_music(memory, c, notes_apart: notes_apart) if c.songs
            SoundProgram.reserve(memory, follows_level: c.follows_level, effects: c.effects, timer: c.sound_timer,
                                                                keeps_last: c.keeps_last, own_sounds: c.own_sounds, plays: c.plays) if c.sound_program
            SoundRows.reserve(memory, places: c.sound_rows) if c.sound_rows
            Recordings.reserve(memory, glides: c.glides, chip_envelopes: c.chip_envelopes, sides: c.recorded_pans) if c.samples
            Mosaic.reserve(memory) if c.mosaic
          end

          def reserve_music(memory, carries, notes_apart: false)
            c = carries
            Music.reserve(memory, follows_level: c.follows_level, effects: c.effects, holds: c.holds_music, wobbles: c.wobbles,
                                  steps_shapes: c.steps_shapes, swells: c.swells, slides: c.slides, sides: c.sides,
                                  effect_clock_step: c.effect_clock_step, effect_tempo_step: c.effect_tempo_step,
                                  counts_tempo_now: !c.effect_count_at_song_start.nil? || !c.tune_tempo_steps.nil?,
                                  driver_habits: c.driver_habits, count_at_song_start: c.effect_count_at_song_start)
            Music.reserve_notes_apart(memory) if notes_apart
          end

          # The runtime's sections (a Made, with how much of the sound chip's memory the game uses):
          # the entry points in the first bank, and everything else in one, for a cartridge that
          # carries +carries+. +lowering+ gives what only lowering the game finds out:
          # the routine run at each frame boundary, the wave voice's waveforms, the sections of its
          # songs and of its plays of recordings, where it keeps its music volume, the layers it bends,
          # and how its layers and sprites are drawn.
          def sections(memory, carries, lowering)
            c = carries
            lowered = lowered_facts(c, lowering)
            vectors = W65816.new("runtime vectors", home: :first)
            Boot.emit_vectors(vectors, sound_rows: c.sound_rows)
            asm = W65816.new("runtime")
            count_at = lowering.variables[IR::Frames::COUNT]
            counted = lowering.counts_from_power_on?
            s = scratch(memory, c, fractions: lowering.fractions?)
            Int32.emit(asm, s.int32, divides: lowering.divides?)
            pad = s.pad
            Frame.emit(asm, memory, pad: pad, tap: s.tap, sound: c.sound, extra_buttons: c.extra_buttons,
                                    controllers: c.controllers, dims: c.dims,
                                    count_at: count_at, sound_program: c.sound_program, sound_rows: c.sound_rows,
                                    plays_on: lowering.plays_past_end?,
                                    sound_frame_idle: c.sound && Sound.frame_idle?(memory, !lowered[:music].nil?, !lowered[:plays].nil?))
            Blank.emit(asm, memory, s.blank)
            lists = s.lists
            Lists.emit(asm, memory, lists)
            Lists.emit_pack(asm, lists) if lowering.packs_lists?
            run_count = c.tile_runs.length
            Picture.emit(asm, memory, work: s.picture, painted: c.painted, bar: c.bar?, bent: lowered[:bent], banded: lowered[:banded],
                                      tile_runs: run_count, straight_tile_runs: c.straight_tile_runs, held_runs: c.held_runs,
                                      run_scratch: s.tile_runs,
                                      see_through: lowered[:see_through], sprite_depths: lowered[:sprite_depths], big_tiles: lowered[:big_tiles],
                                      sprite_squares: lowered[:sprite_squares], mostly_square: lowered[:mostly_square],
                                      changing_colors: c.changing_colors,
                                      math_turns: c.math_turns, scene_bars: lowered[:scene_bars], third_layer: c.third_layer,
                                      cells_dropped: lowered[:cells_dropped],
                                      held_hides_sprites: c.held_hides_sprites, sprites_over_picture: c.sprites_over_picture,
                                      sprites: c.sprites, big_maps: c.big_maps, map_placing: lowered[:map_placing])
            if lowering.pose_room_count.positive?
              PoseRooms.emit(asm, memory, work: s.picture, rooms: lowering.pose_room_count, depths: lowered[:sprite_depths],
                                          most: Lowering::PoseRooms::MOST, share: lowering.pose_share)
            end
            BigMaps.emit(asm, memory, s.big_maps, s.picture, lowered[:map_placing]) if c.big_maps
            BackgroundBox.emit(asm, memory, s.picture) if c.boxes
            if c.doubled
              PaintDoubled.emit(asm, memory, s.paint, band: c.shown_band, columns: lowering.paints_columns?)
            elsif c.painted
              Paint.emit(asm, memory, s.paint, chip: c.chip?, columns: lowering.paints_columns?, sprites: c.sprites_over_picture)
            end
            Tint.emit(asm, memory, s.tint, colors_shown: lowered[:colors_shown], changing_colors: c.changing_colors, dims: c.dims,
                               scene_backdrops: c.scene_backdrops, backdrop_follows: c.backdrop_follows, channel_fades: c.channel_fades,
                               only_channel_fades: c.only_channel_fades)
            Collide.emit(asm, memory, s.collide) if c.collides
            Mosaic.emit(asm, memory, backgrounds: lowering.mosaic_backgrounds) if c.mosaic
            Chip.emit(asm, memory, pad: pad, tap: s.tap, extra_buttons: c.extra_buttons, controllers: c.controllers) if c.chip?
            if c.letterboxes?
              Letterbox.emit(asm, memory, black_places: lowering.painted_art.black_places)
            elsif c.shown_band
              Letterbox.emit_named_band(asm, memory, c.shown_band, dims: c.dims)
            end
            if c.saves
              saving = s.saving
              Saving.emit(asm, memory, saving, bank: c.board.save_bank, size: c.saves)
              Saving.emit_list_moves(asm, saving, lists) if lowering.moves_lists_to_save?
            end
            emit_sound_routines(asm, memory, c, lowered, counted: counted)
            emit_start(asm, chip: c.chip?, sound: c.sound, opening_recordings: lowered[:opening_recordings], interrupt_on: !counted,
                            stream_copies: c.big_maps)
            emit_frame_begins(asm, lowering.frame_begins)
            chip_paint = c.painted && c.chip? ? [ChipFill.section, ChipBlit.section] : []
            if c.sound
              sound = Sound.sections(memory, lowered[:waves], recordings: lowered[:recordings], scenes: lowered[:scene_recordings],
                                                      songs: lowered[:compact_songs])
              image = Sound.image_for(memory, lowered[:waves], recordings: lowered[:recordings], scenes: lowered[:scene_recordings],
                                              songs: lowered[:compact_songs])
            end
            # The boot last, so it clears only the work RAM everything above was placed in.
            boot = W65816.new("runtime boot")
            Boot.emit(boot, main: Lowering::MAIN, fast: c.board.fast, counted: counted,
                            cleared: Boot::Cleared.new(work_ram: memory.placed_ranges,
                                                       video_ram: Boot.video_ram_read(painted: c.painted || c.doubled,
                                                                                      third_layer: c.third_layer)))
            Boot.emit_zero(boot)
            Made.new(sections: [vectors.section, asm.section, boot.section, *chip_paint, *sound, *lowered[:music]&.sections,
                                lowered[:plays]].compact,
                     sound_memory: image && Cartridge::SNESROM::SoundMemory.new(used: image.chip_bytes, room: Sound::MEMORY_BYTES))
          end

          # What #sections made: the sections, and how much of the sound chip's memory the game uses
          # (Cartridge::SNESROM::SoundMemory), nil for a game with no sound.
          Made = Data.define(:sections, :sound_memory)

          # The runtime's scratch on the direct page, one part for each routine that works there,
          # nil for a part the cartridge does not carry.
          Scratch = Data.define(:int32, :pad, :tap, :blank, :lists, :picture, :tile_runs, :paint, :tint, :collide, :saving, :big_maps)

          # The scratch #sections works in, taken from +memory+'s direct page, for a cartridge that
          # carries +carries+, with the fractions' part where +fractions+.
          def scratch(memory, carries, fractions:)
            c = carries
            Scratch.new(int32: Int32.scratch(memory, fractions: fractions), pad: memory.scratch(4),
                        tap: (memory.scratch(8) if c.controllers == Frame::MULTITAP_CONTROLLERS),
                        blank: Blank.scratch(memory), lists: Lists.scratch(memory), picture: memory.scratch(8),
                        tile_runs: (Picture.run_scratch(memory) if c.tile_runs.length.positive?),
                        paint: (Paint.scratch(memory) if c.doubled || c.painted),
                        tint: Tint.scratch(memory), collide: (Collide.scratch(memory) if c.collides),
                        saving: (Saving.scratch(memory) if c.saves),
                        big_maps: (BigMaps.scratch(memory) if c.big_maps))
          end

          # How many bytes of the direct page #sections TAKES for its scratch, for a cartridge that
          # carries +carries+, the fractions' part counted where +fractions+. Known before the game is
          # lowered, so the rest of the page can go to the game's busiest variables
          # (Lowering#place_variables) and the scratch still finds its room after them. Scratch that
          # does not fit the page at all holds the whole page, and #sections says so in its place,
          # after any refusal the lowering makes first.
          def scratch_bytes(carries, fractions:)
            probe = Memory.new
            before = probe.scratch_free
            scratch(probe, carries, fractions: fractions)
            before - probe.scratch_free
          rescue Memory::Full
            before
          end

          # What +lowering+ reports the runtime needs, asked once and in this order, since a section
          # asked for is made then.
          def lowered_facts(carries, lowering)
            { waves: lowering.sound_waves, music: (lowering.songs_laid_out if carries.songs),
              level_at: (lowering.variables.fetch(IR::Tunes::LEVEL) if carries.follows_level),
              # Must come before the recordings: its recorded parts' notes keep theirs as they are worked out.
              compact_songs: lowering.compact_songs, songs_from_lists: lowering.songs_from_lists?,
              recordings: lowering.sound_recordings, scene_recordings: lowering.scene_recording_loads,
              opening_recordings: lowering.opening_scene_recordings_label,
              plays: (lowering.recordings_section if carries.samples),
              bent: lowering.bent_layers, banded: lowering.bends_by_bands?, see_through: lowering.see_through_layers,
              big_tiles: lowering.big_tile_layers, recorded_parts: carries.songs && lowering.recorded_parts?,
              colors_shown: lowering.colors_shown, sprite_depths: !lowering.painted? && !lowering.sprite_depths.empty?,
              sprite_squares: lowering.sprite_squares?,
              mostly_square: lowering.sprites_mostly_square?, scene_bars: lowering.scene_bars?, cells_dropped: lowering.cells_dropped?,
              map_placing: lowering.map_placing }
          end

          def emit_sound_routines(asm, memory, carries, lowered, counted: false)
            if carries.sound
              Sound.emit(asm, memory, lowered[:waves], recordings: lowered[:recordings], scenes: lowered[:scene_recordings],
                                      songs: !lowered[:music].nil?, samples: !lowered[:plays].nil?, counted: counted,
                                      compact_songs: lowered[:compact_songs])
            end
            if carries.sound_program
              SoundProgram.emit(asm, memory, level_at: lowered[:level_at], effects: lowered[:compact_songs]&.effects,
                                             from_lists: lowered[:songs_from_lists], calls: carries.sound_calls,
                                             closes_groups: lowered[:compact_songs]&.closes_groups?)
              SoundRows.emit(asm, memory, from_lists: lowered[:songs_from_lists], effects: carries.effects.positive?, places: carries.sound_rows) if carries.sound_rows
            end
            if lowered[:music]
              Music.emit(asm, memory, level_at: lowered[:level_at], effects: carries.effects, recorded: lowered[:recorded_parts],
                                      notes_apart: lowered[:music].notes_apart?, effect_clock_step: carries.effect_clock_step,
                                      effect_tempo_step: carries.effect_tempo_step,
                                      count_at_song_start: carries.effect_count_at_song_start, tune_tempo_steps: carries.tune_tempo_steps,
                                      driver_habits: carries.driver_habits)
            end
            Recordings.emit(asm, memory, voices: carries.recording_voices, cuts: carries.effects_cut_notes,
                                          fades: carries.note_fades) if lowered[:plays]
          end

          # What a game needs before its first line: its variables that do not start at nought (the
          # table "game_starts": each place as a word and its number as two, and a place of nought
          # after the last), its lists' headers, the picture's start, the screen's interrupt
          # switched on, and the buttons held from power-on. A game that makes sound sends the sound
          # unit its program first, while the screen's interrupt is off (Sound#emit_start), and then, in a
          # game that loads each scene's recordings, those of the scene it opens on, whose table is
          # +opening_recordings+: the game's first pass is then not the one that waits for them.
          # +interrupt_on+ is false for a game that counts frames from power-on, whose interrupt
          # was switched on as soon as work RAM was cleared (Boot#emit), so the frames all this
          # takes are counted too.
          def emit_start(asm, chip: false, sound: false, opening_recordings: nil, interrupt_on: true, stream_copies: false)
            asm.label("rt_start")
            asm.jsl(asm.long(BigMaps::START_LABEL)) if stream_copies
            asm.jsl(asm.long("rt_chip_start")) if chip
            asm.jsl(asm.long("rt_sound_start")) if sound
            emit_opening_recordings(asm, opening_recordings) if opening_recordings
            asm.ldx(0)
            asm.label("rt_start_next")
            asm.lda(asm.long_x("game_starts"))
            asm.beq("rt_start_lists")
            asm.tay
            asm.lda(asm.long_x("game_starts", 2))
            asm.sta(asm.abs_y(0))
            asm.lda(asm.long_x("game_starts", 4))
            asm.sta(asm.abs_y(2))
            asm.txa
            asm.clc
            asm.adc(6)
            asm.tax
            asm.bra("rt_start_next")
            asm.label("rt_start_lists")
            asm.jsl(asm.long("rt_lists_start"))
            asm.jsl(asm.long("rt_picture_start"))
            emit_interrupt_on(asm) if interrupt_on
            asm.jml(asm.long("rt_buttons_from_power_on"))
          end

          # rt_sound_load_scene handed the table labelled +label+.
          def emit_opening_recordings(asm, label)
            asm.lda(asm.imm(label))
            asm.sta(asm.direct(Sound::R0))
            asm.lda(asm.bank_of(label))
            asm.and_a(0x00FF)
            asm.sta(asm.direct(Sound::R0 + 2))
            asm.jsl(asm.long("rt_sound_load_scene"))
          end

          # The screen's interrupt switched on, once, as setting up ends (A 16 bits wide, and so
          # again after). A blank already under way is not a frame the game showed: a blank sets
          # a flag as it begins, and switching the interrupt on while it is set calls the
          # interrupt at once, so a setting up that happened to end inside a blank would count one
          # frame more from power-on. Reading RDNMI clears the flag first.
          def emit_interrupt_on(asm)
            asm.sep(0x20)
            asm.lda(asm.abs(Console::SNESHardware::RDNMI))
            asm.lda(Console::SNESHardware::NMI_ON)
            asm.sta(asm.abs(Console::SNESHardware::NMITIMEN))
            asm.rep(0x20)
          end

          # What moves on at each frame boundary, once the buttons are read (Reference#advance_frame's
          # middle): the game's timers, through its routine +routine+, or nothing for a game with none.
          def emit_frame_begins(asm, routine)
            asm.label("rt_frame_begins")
            asm.jml(asm.long(routine)) if routine
            asm.rtl unless routine
          end
        end
      end
    end
  end
end
