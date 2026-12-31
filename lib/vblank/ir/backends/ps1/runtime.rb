# frozen_string_literal: true

require_relative "runtime/boot"
require_relative "runtime/draw_list"
require_relative "runtime/int32"
require_relative "runtime/frame"
require_relative "runtime/pads"
require_relative "runtime/card"  # A memory card's frames, through the port the pads share
require_relative "runtime/saving"  # Save memory in RAM, its changed frames queued for the card
require_relative "runtime/card_file"  # The game's file on the card
require_relative "runtime/lists"
require_relative "runtime/paint"
require_relative "runtime/painted_blocks"  # A painted screen shown in flat blocks
require_relative "runtime/columns"  # A column of a picture stretched to a height
require_relative "runtime/tiles"
require_relative "runtime/big_maps"  # A plane as a ring round the view of a big map
require_relative "runtime/colors"
require_relative "runtime/collide"
require_relative "runtime/faces"
require_relative "runtime/place_loop"  # A place's faces drawn with the maths chip
require_relative "runtime/place_kept"   # A run's faces, sent farthest first
require_relative "runtime/place_order"  # A run's shapes put in the order they are drawn in
require_relative "runtime/place_pieces" # A near face cut into equal pieces
require_relative "runtime/sound"
require_relative "runtime/driver_timer"
require_relative "runtime/sound_clock"
require_relative "runtime/music"
require_relative "runtime/effects_at_once"
require_relative "runtime/recordings"
require_relative "runtime/disc"

module VBlank
  module IR
    module Backends
      class PS1
        # The runtime every PlayStation program carries: from power-on to the game's first line
        # (Boot), the arithmetic too long to write in place (Int32), the frame, the interrupt and
        # the pads (Frame, Pads), the lists (Lists), the list of drawing commands the DMA hands to
        # the graphics chip (DrawList), the painted screen (Paint), the faces of a place (Faces),
        # and the sound chip (Sound).
        #
        # How its routines are called. With JAL, from anywhere in the program, and they return with
        # `jr ra`. Their numbers are in ARGUMENTS (a0, a1, a2, a3, then t4 to t7) and their answer
        # in v0. A routine may change at, v0, v1, the argument registers and t0 to t9, and keeps s0
        # to s7, gp and sp as it found them; one that calls another keeps its own return address on
        # the stack. gp points into the region the game keeps its numbers in (Memory::BASE), fp at
        # the scratchpad (Memory::SCRATCHPAD_FIRST), and nothing changes either; k0 and k1 are the
        # interrupt's.
        module Runtime
          ARGUMENTS = %i[a0 a1 a2 a3 t4 t5 t6 t7].freeze

          module_function

          # The runtime's own places in RAM, asked for before the game's; Faces's only for a game
          # that fills faces (+faces+), Sound's for one that makes sound (+sound+), and Music's for
          # one with songs (+songs+): as much of them as its songs ask for, by whether it sets the
          # music volume (+follows_level+), how many sound +effects+ it has, whether it holds its
          # tune (+holds_music+), and what its notes do as they play (+notes+, Music.reserve's
          # wobbles:, steps_shapes:, swells:, slides:); and Recordings' for one that plays
          # recordings (+samples+), with each place's sides for one with a recorded note off the
          # middle of the speakers (+recorded_pans+); and Tiles' for one whose screen is drawn from
          # tiles (+tiles+), and Colors' for one whose colours change as it runs (+colors+); and
          # Paint's for a painted screen drawn by number (+by_number+, PS1::PaintedNumbers) or with
          # sprites over it (+over_picture+) or a camera (+camera+), each shown from pages of its
          # own; and Frame's count of the frames setting up took for one that reads how many frames
          # it has shown since power-on (+counted+); and the places of the pads it reads (+pads+,
          # Pads.pads_read). +place_loop+ is whether the maths chip's loop draws a place's line.
          # +card+ is the file on the memory card of a game that saves (CardFile::File), nil for any
          # other.
          def reserve(memory, faces:, fogged: false, sound: false, songs: false, follows_level: false, effects: 0, holds_music: false, notes: {},
                      samples: false, recorded_pans: false, glides: false, tiles: false, colors: false, by_number: false,
                      over_picture: false, camera: false, pixelates: false, counted: false, pads: 1, timer: false,
                      effects_at_once: nil,
                      counts_shape_frames: false, stamps_calls: false,
                      keeps_step: false, place_loop: false, plays_on: false, card: nil)
            Faces.reserve(memory) if faces
            Faces.reserve_fog(memory) if fogged
            PlaceLoop.reserve(memory, fog: fogged) if place_loop
            Frame.reserve(memory, counted: counted)
            Pads.reserve(memory, pads: pads)
            if card
              Card.reserve(memory)
              Saving.reserve(memory, bytes: card.bytes)
              CardFile.reserve(memory, bytes: card.bytes)
            end
            Paint.reserve(memory, shown_apart: by_number || over_picture, camera: camera, pixelates: pixelates)
            Tiles.reserve(memory) if tiles
            Tiles.reserve_sprites(memory) if over_picture
            Colors.reserve(memory) if colors
            Sound.reserve(memory) if sound
            Sound.reserve_halt_count(memory) if sound && plays_on
            if sound
              SoundClock.reserve(memory, timer: timer, stamps_calls: stamps_calls, keeps_step: keeps_step,
                                         counts_shape_frames: counts_shape_frames)
            end
            Recordings.reserve(memory, sides: recorded_pans, glides: glides) if samples
            Music.reserve(memory, follows_level: follows_level, effects: effects, holds: holds_music, timer: timer, **notes) if songs
            EffectsAtOnce.reserve(memory) if effects_at_once && effects.positive?
          end

          # The runtime's sections: the entry point, then everything else, and for a game that fills
          # faces the reciprocal table and then the face routines last (Faces.section), so the
          # game's own routines filling faces, which the game's sections start with, follow them
          # straight on. +main+ is the label of the game's main routine; +frame_begins+ the label of
          # the game's routine run at each frame boundary (its timers moving on), or nil for none.
          # +faces+ is whether the game fills the faces of a place, so carries Faces and its table;
          # +sound+ whether it makes sound, so carries Sound, its loops in sound memory first copied
          # there (the game's section "sound_memory"); +songs+ whether it plays songs, so carries
          # Music, with its +effects+ and the address of its music volume (+music_level_at+) if it
          # sets one; +samples+ whether it plays recordings, so carries Recordings, which reads the
          # game's table "recording_plays". +place_loop+ is which of PlaceLoop's loops the game
          # calls (its VARIANTS), none for a game none of whose lines it draws. +tiled+ is, for a
          # game whose screen is drawn from tiles, what Tiles draws it with (Tiles::Screen), nil for
          # any other, and +colors+ whether its colours change as it runs, so carries Colors, which
          # reads the game's tables of colours; +collides+ whether it asks whether two sprites'
          # pixels touch, so carries Collide; +by_number+ whether its painted screen is drawn by
          # number (PS1::PaintedNumbers), so is copied onto the screen as each pass ends;
          # +over_picture+ whether it shows sprites over its painted screen, so is copied onto the
          # screen as each pass ends and has the pass's sprites drawn over the copy. +camera+
          # whether it moves the camera, so what is shown is a copy of the page from where the
          # camera is. +pixelates+ whether it shows its painted screen in blocks, so what is shown
          # in blocks is a copy too (PaintedBlocks). +count_at+ is where a game that reads how many
          # frames it has shown since power-on keeps that count, which then counts setting up too
          # (Boot#emit), and nil for any other. +disc+ is whether it keeps tables in groups on a
          # disc, so carries Disc. +channel_fades+ is whether it fades by steps of a channel (`fade
          # ..., by:`), which Colors then works out too. +plays_on+ is whether its songs and sound
          # effects play on once it is over (IR::Tunes.plays_past_end?). +card+ is the file on the
          # memory card of a game that saves (#reserve), whose card is read before the game starts.
          def sections(memory, main:, frame_begins: nil, faces: false, sound: false, songs: false, effects: 0, music_level_at: nil,
                       samples: false, tiled: nil, colors: false, collides: false, by_number: false, over_picture: false,
                       count_at: nil, timer: nil, effects_cut_notes: false, disc: false, fogged: false,
                       channel_fades: false, camera: false, columns: false, pixelates: false,
                       gte: false,
                       place_loop: [], place_retextures: false, place_kept: nil, plays_on: false,
                       place_counted_lights: false, see_through_faces: false, card: nil, packs_lists: false)
            asm = R3000.new("runtime", gte: gte)
            Faces.reserve_pieces(memory) if faces
            PlacePieces.reserve(memory) if place_loop.any?(&:pieces?)
            Frame.reserve_interrupt_stack(memory) if faces
            # A game with timers whose screen can be a tear-free painted one: its handlers paint
            # ahead, on the page after the pass's (Frame#emit_ticks_on_next_page). A screen drawn
            # from tiles is never painted on, unless the game also hands over to a painted one.
            ticks_paint_ahead = !frame_begins.nil? && (tiled.nil? || tiled.crosses)
            list_bytes = DrawList.list_bytes(columns: columns, pixelates: pixelates)
            DrawList.reserve_late(memory, held_back: ticks_paint_ahead, list_bytes: list_bytes)
            shown_by = Paint.shown_by(by_number: by_number, over_picture: over_picture, camera: camera, pixelates: pixelates)
            Boot.emit(asm, memory, main: main, counted: !count_at.nil?)
            DrawList.emit(asm, memory, faces: faces, triangles: by_number, columns: columns, list_bytes: list_bytes,
                                      copies: !shown_by.nil?)
            Int32.emit(asm)
            Frame.emit(asm, memory, sound: sound, tiles: !tiled.nil?, shown_by: shown_by, ticks_paint_ahead: ticks_paint_ahead,
                                    crosses: tiled ? tiled.crosses : false, count_at: count_at,
                                    plays_on: plays_on, card: !card.nil?)
            Pads.emit(asm, memory, card: !card.nil?)
            if card
              Card.emit(asm, memory)
              Saving.emit(asm, memory, bytes: card.bytes)
              CardFile.emit(asm, memory, card)
            end
            Lists.emit(asm, memory)
            Lists.emit_pack(asm) if packs_lists # what a save's snapshot of a list is copied by
            # The wait places the sprites over a tear-free picture before the timers
            # (Frame#emit_ticks_on_next_page).
            Paint.emit(asm, memory, faces: faces, shown_by: shown_by, placed_before_ticks: ticks_paint_ahead, camera: camera,
                                    pixelates: pixelates)
            Columns.emit(asm, memory, faces: faces) if columns
            Tiles.emit(asm, memory, screen: tiled, faces: faces, colors: colors) if tiled
            Tiles.emit_sprite_places(asm, memory) if over_picture
            Colors.emit(asm, memory, backdrop: !tiled.nil?, channel_fades: channel_fades) if colors
            Collide.emit(asm) if collides
            if sound
              Sound.emit(asm, memory, songs: songs, samples: samples)
              SoundClock.emit(asm, memory, songs: songs, samples: samples, effects: effects, level_from: music_level_at, timer: timer)
            end
            Recordings.emit(asm, memory, cuts: effects_cut_notes) if samples
            Music.emit(asm, memory, level_at: (memory[SoundClock::LEVEL] if music_level_at), effects: effects) if songs
            EffectsAtOnce.emit(asm, ->(name) { at(memory, name) }, effects, timer.effects_at_once) if EffectsAtOnce.any?(memory)
            Disc.emit(asm) if disc
            # A game that shows a painted screen too starts on one page, which is what the painted
            # screen it starts on keeps. Its `screen` lines and scenes ask for two as tiles come up.
            emit_start(asm, sound: sound, tiles: !tiled.nil? && !tiled.crosses, card: !card.nil?)
            emit_frame_begins(asm, frame_begins)
            loop = { variants: place_loop, retextures: place_retextures, kept: place_kept, counted_lights: place_counted_lights,
                     see_through: see_through_faces }
            [asm.section, *(faces ? face_sections(memory, loop, fogged) : [])]
          end

          # The sections of a game that fills faces, the face routines last (#sections): the
          # reciprocal table, and the maths chip's loop where the game calls it.
          def face_sections(memory, loop, fogged)
            made = loop.fetch(:variants).empty? ? [] : [PlaceLoop.section(memory, **loop)]
            [Faces.reciprocals_section(Lowering::TABLES_HOLDING), *made, Faces.section(memory, fogged: fogged, see_through: loop.fetch(:see_through))]
          end

          # The runtime's sections placed after the game's: for a game that fills faces (+faces+),
          # the routine working out a face's cells (Faces.cells_section).
          def late_sections(memory, faces: false) = faces ? [Faces.cells_section(memory)] : []

          # The runtime place +name+, as the distance from gp an instruction names. The runtime's
          # places are reserved first, so every one is within reach of gp.
          def at(memory, name) = Memory.distance_from_base(memory[name]) || raise(LoweringError, "#{name} is out of gp's reach")

          # What a game needs before its first line: its variables that do not start at nought (the
          # table "game_starts": each place, then its number, a word each, and a place of nought
          # after the last), its lists' headers, its pictures in video RAM, its loops in sound
          # memory (+sound+), and the whole screen to draw on, two pages of it for a screen drawn
          # from tiles (+tiles+).
          def emit_start(asm, sound: false, tiles: false, card: false)
            asm.label("rt_start")
            asm.addiu(:sp, :sp, -4)
            asm.sw(:ra, 0, :sp)
            asm.la(:t0, "game_starts")
            asm.label("rt_start_next")
            asm.lw(:t1, 0, :t0)
            asm.beq(:t1, :zero, "rt_start_lists")
            asm.lw(:t2, 4, :t0)
            asm.sw(:t2, 0, :t1)
            asm.b("rt_start_next") { asm.addiu(:t0, :t0, 8) }
            asm.label("rt_start_lists")
            asm.jal("rt_lists_start")
            asm.jal("rt_card_boot") if card
            asm.jal("rt_paint_upload")
            asm.jal("rt_sound_upload") if sound
            asm.jal("rt_paint_start")
            asm.jal("rt_tiles_start") if tiles
            asm.lw(:ra, 0, :sp)
            asm.jr(:ra) { asm.addiu(:sp, :sp, 4) }
          end

          # What moves on at each frame boundary, once the buttons are read
          # (Reference#advance_frame's middle): the game's timers, through its routine +routine+, or
          # nothing for a game with none.
          def emit_frame_begins(asm, routine)
            asm.label("rt_frame_begins")
            routine ? asm.j(routine) : asm.jr(:ra)
          end
        end
      end
    end
  end
end
