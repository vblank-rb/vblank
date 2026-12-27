# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class GBA
        # Where each sprite's pictures go in sprite memory, and how much of it a game needs.
        #
        # Two sprites that show the same pictures store them once.
        #
        # Sprite pictures live in 32K and every one a game might ever show is in there at
        # once. Nothing used to notice that two sprites were showing the same art, so a
        # game with twenty enemies all walking the same eight-frame walk stored that walk
        # twenty times — and a pool is the same thing written in one line, since each of its
        # slots is a sprite of its own. Thirty-two slots of a four-picture guard was
        # thirty-two copies.
        #
        # Nobody asks for this and nobody can tell. The sameness is judged on the encoded
        # bytes, so two sprites drawing the same picture out of different banks of colours
        # correctly stay apart.
        #
        # Sprite memory is counted in 32-byte units whichever way a picture is stored, so
        # a picture stored the big way — 64 bytes to a tile — has to start on an even one
        # or the console would read it starting halfway through a tile. The gap that
        # leaves is at most 32 bytes and only ever appears where a small picture is
        # followed by a big one.
        #
        # +first_unit+ is where the pictures start: the first unit of sprite memory, or halfway
        # along it in a game whose sprites are shown over a painted screen, whose picture
        # takes the first half (see ScreenLayout#first_sprite_tile).
        class ObjectArt
          def initialize(data_blobs, first_unit: 0)
            @data_blobs = data_blobs # where each picture goes in the cartridge, by name
            @first_unit = first_unit
            @units = first_unit # how far the pictures have grown, in 32-byte units
            @at = {}          # encoded bytes -> the unit they were stored at
            @saved = 0        # ...and what not storing them twice came to
            @peak = first_unit # the most ever needed at once: the resident art plus one scene's
            @resident_units = first_unit
            @resident = {}
            @scene_blobs = nil # while a scene's art is being laid out: what it has to send
          end

          # How much sprite memory the game needs at its fullest — the always-there art
          # plus the biggest single scene's, since no two scenes' pictures are wanted at
          # the same time.
          def bytes = ([@units, @peak].max - @first_unit) * 32

          # How many tiles the always-there art takes, from the first one it may use.
          def resident_units = @resident_units - @first_unit

          attr_reader :saved

          # The always-there art is finished: remember where it ended and what it holds,
          # so every scene starts from the same place and can still share it.
          def finish_resident_art
            @resident_units = @units
            @resident = @at.dup
            @peak = @units
          end

          # A scene's art starts at unit +from+: where the always-there art ends, over the room
          # other scenes' art uses, or past the art of the scenes it must not share with.
          def begin_scene(from: @resident_units)
            @units = @scene_start = from
            @at = @resident.dup
            @scene_blobs = []
          end

          # Room for a sprite that keeps one frame at a time, which is filled while the game
          # runs rather than sent: nothing is stored, and nothing can share it, since two
          # sprites showing the same pictures are not showing the same frame.
          def reserve(units, narrow:)
            @units += 1 if @units.odd? && !narrow
            at = @units
            @units += units
            at
          end

          # What the always-there art and the scene being laid out come to together.
          def bytes_so_far = (@resident_units - @first_unit + @units - @scene_start) * 32

          # The unit after the last one used so far, and after the always-there art.
          def next_unit = @units
          def resident_end = @resident_units

          # ...and this is what it has to send when it takes over: each blob, where it
          # goes, and how many units it is.
          def end_scene
            @peak = [@peak, @units].max
            sent = @scene_blobs
            @scene_blobs = nil
            sent
          end

          # Where this sprite's pictures are, storing them if they are new. Returns the
          # blob to upload (nil when the art is already there) and its first tile number.
          def place(name, tiles, narrow:)
            at = @at[tiles]
            if at
              @saved += tiles.bytesize
              return [nil, at]
            end

            @units += 1 if @units.odd? && !narrow
            at = @units
            @units += tiles.bytesize / 32
            @at[tiles] = at
            blob = :"__obj_tiles_#{name}"
            @data_blobs[blob] = tiles
            @scene_blobs&.push([blob, at, tiles.bytesize / 32])
            [blob, at]
          end
        end
      end
    end
  end
end
