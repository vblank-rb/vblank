# frozen_string_literal: true

require_relative "runtime/boot"
require_relative "runtime/int32"
require_relative "runtime/frame"
require_relative "runtime/lists"
require_relative "runtime/paint"
require_relative "runtime/tiles"
require_relative "runtime/big_maps"
require_relative "runtime/tint"
require_relative "runtime/picture"
require_relative "runtime/collide"
require_relative "runtime/saving"
require_relative "runtime/sound"
require_relative "runtime/wakes"
require_relative "runtime/music"
require_relative "runtime/effects"
require_relative "runtime/recordings"
require_relative "runtime/chip_sounds"
require_relative "runtime/controller_read"
require_relative "runtime/clock_player"
require_relative "runtime/clock_effects"
require_relative "runtime/clock_recordings"
require_relative "runtime/clock_driver"

module VBlank
  module IR
    module Backends
      class Genesis
        # The runtime every Genesis cartridge carries: from power-on to the game's first line (Boot),
        # the arithmetic (Int32), the frame and the buttons (Frame), the lists (Lists), and the
        # picture (Picture).
        #
        # How its routines are called. With JSR (and they return with RTS), from anywhere in the
        # cartridge, with A5 at the middle of work RAM (Memory::BASE, which Boot sets and nothing
        # changes); with their numbers in D0, D1, D2... and their answer in D0. A routine may use every
        # data register, A0 to A4 and A6 as it likes, but never A5.
        module Runtime
          module_function

          # The runtime's own places in work RAM, asked for before the game's. A game that makes sound
          # (+sound+) keeps its log and its voices' loudness (Sound); one with songs (+songs+) their player's
          # places, as much of them as what its songs do asks for (Music), and those of its +effects+ sound
          # effects (Effects).
          # +sprites_over_picture+ for a painted screen that shows sprites over its picture (Paint).
          # +blank_ticks+ for a game whose blank interrupt moves the sound on
          # (Lowering::Sound.requests_held_by_blank?, which the interpreter reads too).
          # +counted+ for a game that reads how many frames it has shown since power-on (Frame::SETTING_UP).
          # +second_pad+ for a game that reads the second pad (Frame.reads_second_pad?), and +tap_plugs+ how
          # many of a Team Player's plugs there it reads (Frame.tap_plugs).
          def reserve(memory, picture: :none, colors: false, sound: false, songs: false, music_follows_level: false, effects: 0,
                      holds_music: false, wobbles: false, steps_shapes: false, swells: false, slides: false, fm_slides: false, sides: false, fm_variants: false, samples: false,
                      sprites_over_picture: false, scene_tiles: false, counted: false, glides: false, recorded_sides: false,
                      second_pad: false, tap_plugs: 0, bends: false, effect_clock_step: nil, effect_tempo_step: nil,
                      effect_tempo_now: false, fm: false, exact_loop: false, takes_voices: false, falls: false, part_loops: false, short_notes: false, part_exact: false, note_ends: false, wakes: nil,
                      blank_ticks: false, calls: false, chip_voices: 0, chip_borrows: false, plays_on: false)
            Frame.reserve(memory, counted: counted, second_pad: second_pad, tap_plugs: tap_plugs)
            Picture.reserve(memory, picture: picture, colors: colors, sprites: sprites_over_picture, scene_tiles: scene_tiles, bends: bends)
            if sound
              Sound.reserve(memory, falls: falls, exact_loop: exact_loop || part_exact, blank_ticks: blank_ticks,
                                    falls_on_wakes: !wakes.nil? && !Wakes.fall_count(wakes).nil?)
              Sound.reserve_halt_count(memory) if plays_on
            end
            Wakes.reserve_held(memory) if blank_ticks
            Recordings.reserve(memory, glides: glides, sides: recorded_sides) if samples
            ChipSounds.reserve(memory, chip_voices, borrows: chip_borrows) if chip_voices.positive?
            return unless songs

            Music.reserve(memory, follows_level: music_follows_level, effects: effects, holds: holds_music, wobbles: wobbles,
                                  steps_shapes: steps_shapes, swells: swells, slides: slides, fm_slides: fm_slides, sides: sides, fm_variants: fm_variants,
                                  effect_clock_step: effect_clock_step, effect_tempo_step: effect_tempo_step,
                                  tempo_now: effect_tempo_now, fm: fm, exact_loop: exact_loop, takes_voices: takes_voices, part_loops: part_loops, short_notes: short_notes, part_exact: part_exact, note_ends: note_ends)
            Wakes.reserve(memory, wakes, effects: effects, level: music_follows_level) if wakes
            Wakes.reserve_calls(memory) if calls
          end

          # The runtime's sections: the vectors' entry points first, then everything else in one.
          # +main+ is the label of the game's main routine; +frame_begins+ the label of the game's
          # routine run at each frame boundary (its timers moving on), or nil for none.
          # +picture+ is how the game draws (Picture), :painted, :tiled or :none, which carries what it
          # draws with, and +columns+ how many cells across the planes of a tiled one are.
          # +colors+ for a game that fades, tints or recolours (Tint), and +backdrop+ for one whose backdrop is
          # copied from a list it recolours (Lowering::Picture#backdrop_copied?), and +scene_backdrops+ for one
          # whose scenes differ in their backdrop (Lowering::Picture.scene_backdrops?).
          # +camera+ for a painted screen whose game moves the window over its picture (Paint), and
          # +sprites_over_picture+ for one that shows sprites over it. +scene_tiles+ for a tiled game whose
          # scenes each bring their own tiles in as they take over (Tiles#emit_scene_tiles), and
          # +scene_colors+ for one whose scenes each write their own palettes (Tint#emit_scene_colors).
          # +runs+ for a tiled game that paints tiles from a list, whose blank writes them (Lowering::TileRuns).
          # +poses+ for a tiled game with a sprite kept to one pose in video memory, whose blank copies the
          # pose it changed to (Lowering::PoseRooms).
          # +blocks+ for a tiled game that changes a block of cells in one step (Tiles#emit_block_noted).
          # +bends+ for a tiled game that bends a background row by row (Lowering::Bends), here and in #reserve.
          # +count_at+ is where a game that reads how many frames it has shown since power-on keeps that
          # count, which then counts setting up too (Boot#emit), and nil for any other.
          # +fractions+ for a game that holds numbers with a fraction (Int32).
          # +collision+ for a game that asks whether two sprites' pixels touch (Collide), and +saves+ for a game
          # that keeps save memory (Saving), which moves whole lists to or from it with +list_moves+. +six_buttons+ for a game that reads a
          # six-button pad's X or Y (Frame.reads_six_buttons?). +packs_lists+ for a game that copies a list's
          # items into a list of bytes as one run (Lowering#packs_lists?), whose runtime then carries
          # rt_list_pack.
          # +registers+ is how many words of the video chip's register table the game writes
          # ("rt_vdp_registers", which the lowering makes).
          # +sound+ for a game that makes sound; +music+ the section of its songs (Genesis::Music#section),
          # for a game with songs, whose player it then carries, with +music_level_at+ where it keeps its
          # music volume if it sets one, and +effects+ how many sound effects it has; +plays+ the sections of
          # its plays of recordings and the recordings themselves (Lowering::Sound#recordings_sections), for a
          # game that plays them, which then carries their count and the sound processor's program
          # (Recordings), and +recorded_parts+ when a song or effect has a part that plays one.
          # +plays_on+ for a game whose songs and sound effects play on once it is over
          # (IR::Tunes.plays_past_end?).
          def sections(memory, main:, registers:, frame_begins: nil, picture: :none, columns: 32, collision: false, fractions: false, camera: false,
                         colors: false, sound: false, music: nil, music_level_at: nil, effects: 0, plays: nil, recorded_parts: false,
                         backdrop: false, scene_backdrops: false, sprites_over_picture: false, scene_tiles: false, scene_colors: false, runs: false,
                         poses: false, blocks: false, bends: false, narrow_maps: false, count_at: nil, effect_clock_step: nil, effect_tempo_step: nil, effect_count_at_song_start: nil, tune_tempo_steps: nil, saves: false, list_moves: false, six_buttons: false, packs_lists: false, narrow_song_notes: false,
                         wakes: nil, level_from: nil, own_sounds: false, z80_recordings: false, channel_fades: false, chip: nil, chip_voices: 0, lent_channel: nil,
                         only_channel_fades: false, tick_handlers: false, bound_drawn: false, big_maps: nil, plays_on: false)
            entry = M68000.new("runtime entry")
            Boot.emit_vectors(entry)
            asm = M68000.new("runtime")
            Boot.emit(asm, main: main, registers: registers, held_at: memory.displacement(Frame::HELD),
                           counting: (Frame.counting_block(memory) if count_at), second: second_pad_places(memory),
                           team_player: Frame.team_player?(memory))
            Int32.emit(asm, fractions: fractions)
            Frame.emit(asm, memory, sound: sound, samples: !plays.nil?, count_at: count_at, six_buttons: six_buttons,
                                    tick_handlers: tick_handlers, plays_on: plays_on)
            Lists.emit(asm, memory, pack: packs_lists)
            Picture.emit(asm, memory, picture: picture, columns: columns, camera: camera, colors: colors, backdrop: backdrop,
                                      scene_backdrops: scene_backdrops,
                                      sprites: sprites_over_picture, scene_tiles: scene_tiles, scene_colors: scene_colors,
                                      samples: !plays.nil?, runs: runs, poses: poses, blocks: blocks, bends: bends,
                                      narrow_maps: narrow_maps,
                                      big_maps: big_maps,
                                      channel_fades: channel_fades, only_channel_fades: only_channel_fades,
                                      bound_drawn: bound_drawn)
            Collide.emit(asm, memory) if collision
            Saving.emit(asm, memory, list_moves: list_moves) if saves
            clock_driver = ClockDriver.wanted? && !(wakes.nil? || music.nil? || !plays.nil?)
            if sound
              Sound.emit(asm, memory, songs: !music.nil?, samples: !plays.nil?, clock_driver: clock_driver,
                                      fall_count: (Wakes.fall_count(wakes) if wakes && music))
            end
            Music.emit(asm, memory, level_at: music_level_at, effects: effects, recorded: recorded_parts,
                                    effect_clock_step: effect_clock_step, effect_tempo_step: effect_tempo_step,
                                    count_at_song_start: effect_count_at_song_start, tune_tempo_steps: tune_tempo_steps,
                                    narrow_notes: narrow_song_notes, wakes: wakes, lent_channel: lent_channel) if music
            Wakes.emit(asm, memory, wakes, effects: effects, level_from: level_from, samples: !plays.nil?,
                                           falls: memory.reserved?(Sound::FALL_STEPS), songs: !music.nil?, plays_on: plays_on) if wakes && music
            Wakes.emit_held(asm, memory, songs: !music.nil?, effects: effects) if sound && Sound.blank_ticks?(memory)
            Recordings.emit(asm, memory) if plays
            ChipSounds.emit(asm, memory, chip_voices, direct: !plays) if chip
            ClockDriver.emit_start(asm, wakes, level: !level_from.nil?, own_sounds: own_sounds, recordings: z80_recordings) if clock_driver
            ClockDriver.emit_begin(asm) if clock_driver
            ClockDriver.emit_blanks_start(asm) if clock_driver
            emit_start(asm, samples: !plays.nil?, counting_at: (memory.displacement(Frame::COUNTING) if count_at), wakes: !wakes.nil? && !music.nil?,
                             clock_driver: clock_driver)
            emit_frame_begins(asm, frame_begins)
            [entry.section, asm.section, music, *plays, *chip].compact
          end

          # Where Boot puts the second pad's buttons from power-on, in a game that reads it; nil for any other.
          def second_pad_places(memory)
            return unless Frame.second_pad?(memory)

            Boot::SecondPad.new(held_at: memory.displacement(Frame::SECOND_HELD),
                                connected_at: memory.displacement(Frame::PLAYERS_PAST_FIRST))
          end

          # What a game needs before its first line: its variables that do not start at nought (the
          # table "game_starts": each place as a long, then its number as a long, and a place of
          # nought after the last), its lists' headers, the picture's start, the screen's interrupt
          # switched on. In a game that counts the frames setting up takes, the interrupt is on already,
          # only counting them (Boot#emit), and is handed its whole work instead: the flag at +counting_at+
          # (Frame::COUNTING) cleared.
          def emit_start(asm, samples: false, counting_at: nil, wakes: false, clock_driver: false)
            asm.label("rt_start")
            asm.lea(asm.abs_l("game_starts"), asm.a(0))
            asm.label("rt_start_next")
            asm.move(:l, asm.post(0), asm.d(0))
            asm.branch(:eq, "rt_start_lists")
            asm.movea(:l, asm.d(0), asm.a(1))
            asm.move(:l, asm.post(0), asm.ind(1))
            asm.bra("rt_start_next")
            asm.label("rt_start_lists")
            asm.jsr(asm.abs_l("rt_lists_start"))
            asm.jsr(asm.abs_l("rt_picture_start"))
            asm.jsr(asm.abs_l("rt_recordings_start")) if samples
            asm.jsr(asm.abs_l("rt_wakes_start")) if wakes
            asm.jsr(asm.abs_l("rt_clock_driver_start")) if clock_driver
            counting_at ? asm.clr(:w, asm.disp(5, counting_at)) : emit_interrupt_on(asm)
            asm.rts
          end

          # The screen's interrupt switched on, once, as setting up ends: the chip told to raise it, and
          # the processor to take it. The screen itself stays off until the first pass is shown. The
          # chip is let copy from work RAM by itself from here on too, since the first pass's sprite
          # table goes in that way while the screen is still off (Tiles#emit_sprite_rows_copied_by_chip).
          def emit_interrupt_on(asm)
            h = Console::GenesisHardware
            asm.move(:w, asm.imm(h::VDP_REGISTER | (h::REG_MODE2 << 8) | h::MODE2_SCREEN_OFF | h::MODE2_VBLANK_INTERRUPT | h::MODE2_DMA),
                     asm.abs_l(h::VDP_CONTROL))
            asm.move_to_sr(asm.imm(Frame::INTERRUPTS_ON))
          end

          # What moves on at each frame boundary, once the buttons are read (Reference#advance_frame's
          # middle): the game's timers, through its routine +routine+, or nothing for a game with none.
          def emit_frame_begins(asm, routine)
            asm.label("rt_frame_begins")
            asm.jmp(asm.abs_l(routine)) if routine
            asm.rts unless routine
          end
        end
      end
    end
  end
end
