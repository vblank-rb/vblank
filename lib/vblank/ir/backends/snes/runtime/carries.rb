# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class SNES
        module Runtime
          # What this cartridge's runtime carries, worked out once for a build from the program and from
          # what the build chose to do. Both steps read this one value: Runtime.reserve, which has to
          # keep the runtime's places before the game's, so before the lowering exists, and
          # Runtime.sections, which writes the routines those places serve. Every fact is a field with
          # no default, so a new one is a line here and cannot be forgotten by one step and not the
          # other. A routine a game has no use for is left out, so a game that does not use a feature
          # builds the same bytes.
          #
          # +board+ is the cartridge's (Cartridge::SNESROM::BOARDS). +painted+ is a screen painted
          # rather than drawn from tiles (Paint). +saves+ is how many bytes of save memory it reaches
          # (IR::SaveLayout.memory_of), nil where it reaches none. +sound+ makes sound,
          # +songs+ has songs, whose player (Music, or the sound unit's SoundProgram) follows the music
          # volume with +follows_level+, and the console's player shares the voices with +effects+ sound
          # effects; +samples+ plays its own recordings, on +recording_voices+. +holds_music+, +wobbles+, +steps_shapes+, +swells+, +slides+ and +sides+
          # are the parts of the player its songs use. +status_bar+ has a status bar (Picture's
          # rt_bar_place), on the third layer with +third_layer+ (a screen shows it beside two other
          # backgrounds), and +row_held+ a background held above a row, which takes the same line table;
          # +alone_flag_in_line_table+ has the line table read how alone the held background is
          # (Lowering::Picture.alone_flag_in_line_table?), and +held_hides_sprites+ shows one alone
          # without sprites.
          # +bends+ bends a background row by row, a scene's own with +scene_bends+. +tile_runs+ is the
          # bytes of each run of tiles painted from lists, staged for the blank, +straight_tile_runs+ that
          # one of them keeps the console's own form, and +held_runs+ those with pictures held in the
          # cartridge. +changing_colors+ changes colours as it runs (Tint's rt_colors_hold), each scene's
          # backdrop with +scene_backdrops+, a backdrop that follows a list with +backdrop_follows+
          # (Tint's rt_backdrop_from), and +dims+ fades to black. +math_turns+ turns a see-through
          # layer solid. +bar_covers+ tells a bar to cover sprites. +tile_sizes+ has layers of two tile
          # sizes. +scene_tiles+ and +scene_background_tiles+ bring a scene's tiles in as it arrives.
          # +extra_buttons+ can ask about X and Y, +controllers+ is how many it reads (Frame#controllers_read),
          # and +counts_players+ asks how many are connected (Frame::PLAYERS_PAST_FIRST). +glides+ has a
          # recorded note that carries on the one sounding at a new pitch (Recordings). +text_layer+
          # shows text at places known when it is built on a layer over the painted one (TextLayer).
          # +paint_turns+ keeps a second painted picture to swap with (PaintTurns). +chip_envelopes+
          # has a recording shaped by the sound chip's own envelope bytes (Recordings). +mosaic+ shows
          # its backgrounds in blocks (Mosaic). +recorded_pans+ has a recorded note that sits off the
          # middle of the speakers (Recordings::SIDES). +shown_band+ is the console's first and last
          # line the game's picture shows (`screen :bitmap, shown_rows:`), the screen switched off on
          # the rest (Letterbox), or nil where it gives up none. +doubled+ is a painted screen of big
          # pixels (`screen :bitmap, pixel_size: 2`), shown on Mode 7 (PaintDoubled) in place of Paint.
          # +boxes+ holds a background to a box the game moves (BackgroundBox).
          # +sprites_over_picture+ shows sprites over a painted screen (Paint, "sprites over the picture").
          # +watches_picture+ notes where anything painted into the picture, so a repaint of the sprites
          # painted into it can be left out where nothing changed (IR::Nodes::If#sprite_repaint).
          # +collides+ asks whether two sprites' drawn pixels touch (Collide), whose scratch takes 52
          # bytes of the direct page the game's busiest variables would otherwise have.
          # +effect_clock_step+ is what the sound effects' timer adds a frame, or nil for effects that
          # count frames (IR::Tunes.effect_clock_step), and +effect_tempo_step+ what their tempo adds on each
          # of a driver's interrupts, or nil where they name none (IR::Tunes.effect_tempo_step).
          # +effects_cut_notes+ puts each recorded note of an effect's part in the place of the part's note
          # before it (IR::Tunes.effects_cut_notes?). +note_fades+ for a song or effect whose notes fade out
          # (Audio::Score's +note_fade_out+; Runtime::Recordings#fade_gain). +effect_count_at_song_start+ is
          # where a song's start sets the effects' tempo count, or nil (IR::Tunes.effect_count_at_song_start), and
          # +tune_tempo_steps+ what the count adds while each song plays, or nil (IR::Tunes.tune_tempo_steps).
          # +sound_calls+ sends a request to the sound unit where the game asks (`now: true`).
          # +driver_habits+ are the sound driver's habits that put the effects on its wakes, or nil
          # (DriverWakes::Habits). +sound_program+ plays the songs on the sound unit (SoundProgram), and
          # +songs+ is then false: the console carries no player of its own. +sprites+ is the most a pass
          # of the game can place, none for a game that shows none. +big_maps+ has a background
          # whose map is bigger than the console's grid, or whose maps differ in size (BigMaps).
          Carries = Data.define(:collides,:board, :painted, :saves, :sound, :songs, :follows_level, :effects, :samples, :recording_voices,
                                :holds_music, :wobbles, :steps_shapes, :swells, :slides, :sides, :status_bar, :row_held,
                                :alone_flag_in_line_table, :held_hides_sprites, :bends, :scene_bends, :tile_runs, :straight_tile_runs, :held_runs, :changing_colors,
                                :scene_backdrops, :backdrop_follows, :dims, :channel_fades, :only_channel_fades, :math_turns, :bar_covers, :tile_sizes, :scene_tiles,
                                :scene_background_tiles, :extra_buttons, :controllers, :counts_players, :glides, :text_layer,
                                :paint_turns, :third_layer, :chip_envelopes, :mosaic, :recorded_pans, :shown_band,
                                :doubled, :boxes, :sprites_over_picture, :effect_clock_step, :effect_tempo_step,
                                :effects_cut_notes, :note_fades, :effect_count_at_song_start, :tune_tempo_steps,
                                :driver_habits, :sound_program, :sound_timer, :keeps_last, :sound_rows, :sound_calls, :own_sounds, :plays,
                                :watches_picture, :sprites, :big_maps) do
            # What +program+ needs on +board+. The rest are what the build chose: +screen_colors+ and
            # +sprite_colors+ bring colours in by scene, +sprite_tiles+ and +background_tiles+ tiles.
            # +handover+ is what each of its scenes hands the next (SceneHandover) and +stacking+ how
            # its layers stack (Stacking.picture), each worked out once a build (BuildCache), and +row_bends+
            # its bends (LoweringPlan#row_bends). With +console_player+ the songs play from the console's own
            # player wherever the sound program could play them (SNES#build, a game whose songs do not fit beside it).
            def self.of(program, board:, screen_colors:, sprite_colors:, sprite_tiles:, background_tiles:,
                        handover: IR::SceneHandover.of(program), stacking: Stacking.picture(program), row_bends: RowBends.new(program),
                        console_player: false)
              picture = Lowering::Picture
              sound_program = !console_player && Lowering::Sound.sound_program?(program, chip: board.name == :super_fx)
              songs = Lowering::Sound.songs?(program) && !sound_program # the console's player (Music)
              backdrops = picture.scene_backdrops?(program, handover)
              walks_areas = picture.walks_areas?(program) # an area's tiles and colours come in as the scene's do
              new(board: board, painted: Lowering::Paint.painted?(program), collides: Lowering::Collision.pixels_overlap_named?(program),
                  saves: (SaveLayout.memory_of(program).size if SaveLayout.named_by?(program)),
                  sound: Lowering::Sound.sounds?(program), songs: songs, follows_level: (songs || sound_program) && SNES::Music.follows_level?(program),
                  # A game on the sound program plays its recordings there, as its songs' parts alone.
                  effects: IR::Tunes.effects(program).uniq.size, samples: !sound_program && Lowering::Sound.samples?(program),
                  recording_voices: SNES::Music.recording_voices(program), holds_music: Lowering::Sound.holds_music?(program),
                  wobbles: SNES::Music.wobbles?(program), steps_shapes: SNES::Music.steps_shapes?(program),
                  swells: SNES::Music.swells_under_level?(program), slides: SNES::Music.slides?(program),
                  sides: SNES::Music.sides_under_level?(program), status_bar: picture.status_bar?(program),
                  row_held: picture.background_rows_held?(program), alone_flag_in_line_table: picture.alone_flag_in_line_table?(program),
                  held_hides_sprites: picture.held_hides_sprites?(program),
                  bends: !row_bends.empty?,
                  scene_bends: picture.scene_bends?(row_bends, handover), tile_runs: picture.tile_run_bytes(program),
                  straight_tile_runs: picture.tile_runs(program).any?(&:console_format), held_runs: picture.held_runs(program),
                  changing_colors: screen_colors || sprite_colors || backdrops || picture.changing_colors?(program) || walks_areas ||
                                   Lowering::Paint.inks?(program),
                  scene_backdrops: backdrops, backdrop_follows: picture.backdrop_follows_list?(program),
                  dims: picture.fades_to_black?(program), channel_fades: PaletteWalk.channel_fades?(program),
                  only_channel_fades: PaletteWalk.only_channel_fades?(program),
                  math_turns: picture.see_through_turns_solid?(program, stacking), bar_covers: picture.bar_covers_sprites?(program),
                  tile_sizes: picture.two_tile_sizes?(program), scene_tiles: sprite_tiles,
                  scene_background_tiles: background_tiles || walks_areas, extra_buttons: Frame.reads_extra_buttons?(program),
                  controllers: Frame.controllers_read(program), counts_players: Frame.counts_players?(program),
                  glides: SNES::Music.glides?(program),
                  text_layer: board.name != :super_fx && Lowering::Paint.text_layer?(program),
                  paint_turns: board.name != :super_fx && Lowering::Paint.takes_turns?(program),
                  third_layer: picture.third_layer?(program),
                  chip_envelopes: Lowering::Sound.chip_envelopes?(program), mosaic: picture.pixelates?(program),
                  recorded_pans: IR::Tunes.recorded_pans?(program), shown_band: Letterbox.band_of(program),
                  doubled: Lowering::Paint.doubled?(program), boxes: picture.boxes?(program),
                  sprites_over_picture: Lowering::Paint.sprites_over_picture?(program),
                  effect_clock_step: IR::Tunes.effect_clock_step(program, program.described_console),
                  effect_tempo_step: IR::Tunes.effect_tempo_step(program),
                  effects_cut_notes: IR::Tunes.effects_cut_notes?(program),
                  note_fades: program.walk.any? { |node| node.kind == :song && node.note_fade_out },
                  effect_count_at_song_start: IR::Tunes.effect_count_at_song_start(program),
                  tune_tempo_steps: IR::Tunes.tune_tempo_steps(program),
                  driver_habits: DriverWakes::Habits.named_in(program), sound_program: sound_program,
                  sound_timer: sound_program && !SNES::Runtime::SoundProgram.timer_clock(program).nil?,
                  keeps_last: sound_program && IR::Tunes.keeps_last_request?(program),
                  sound_rows: (IR::Tunes.row_request_count(program).nonzero? if sound_program),
                  own_sounds: sound_program && program.walk.any? { |node| Lowering::Sound::OWN_SOUND_KINDS.include?(node.kind) },
                  plays: sound_program && program.walk.any? { |node| Lowering::Sound::RECORDING_KINDS.include?(node.kind) },
                  sound_calls: sound_program && program.walk.any? { |node| IR::Tunes::ROW_REQUESTS.include?(node.kind) && node.at_call },
                  watches_picture: board.name != :super_fx && !Lowering::Paint.doubled?(program) &&
                                   program.walk.any? { |node| node.kind == :if && node.sprite_repaint },
                  sprites: most_sprites_placed(program), big_maps: BigMapRules.any?(program))
            end

            # The most sprites a pass of +program+ can place: each sprite its frames name, up to the
            # table's 128 entries, or 128 for a game with a draw order's list written by hand, which
            # can name one more than once.
            def self.most_sprites_placed(program)
              frames = program.walk.select { |node| node.kind == :present_objects }
              names = frames.flat_map(&:names).uniq
              return 0 if names.empty?
              return Picture::MOST_SPRITES if frames.any? { |node| node.orders.any? { |order| !order.permutation } }

              [names.length, Picture::MOST_SPRITES].min
            end

            # A Super FX on the board (Chip).
            def chip? = board.name == :super_fx

            # A painted screen on a Super FX switched off above and below its picture (Letterbox),
            # where the picture's rows painted decide the lines. Not where the game changes its
            # colours as it runs or fades to black: the black of the bars would have to follow, and
            # the display's brightness is the fade's to set. Not where the game named its rows.
            def letterboxes? = chip? && painted && !dims && !changing_colors && shown_band.nil?

            # The screen switched off above and below the picture on lines the game named
            # (Letterbox, with a band of its own), or where the rows painted decide them.
            def screen_off_round_picture? = letterboxes? || !shown_band.nil?

            # A line table for TM to carry: a status bar's, or the same for a background held above a row.
            def bar? = status_bar || row_held
          end
        end
      end
    end
  end
end
