# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class GBA
        # One sprite's pictures, as the console will hold them — worked out once per build, since
        # nothing about them depends on where in sprite memory they land or on which sprites end
        # up kept to one frame at a time.
        #
        # +encoded+ is each pose's pieces as tile bytes, or nil for a pose that is another one
        # mirrored (it is drawn from that pose's tiles, reversed). +boxes+ is each pose's pieces
        # as boxes in its canvas, the short poses filled out with blank pieces so every pose has
        # as many as the most any has. +stored+ is what the sprite keeps in sprite memory when it
        # keeps every frame — each distinct piece once — and +starts+ where each pose's pieces
        # begin inside that; +repeats+ is the bytes those repeated pieces did not cost. +place+
        # is the colour storage the sprite draws from, and +animates+ whether the game picks
        # among more than one pose while it runs.
        #
        # +grouped+ is each pose whose picture is in a set of picture groups, by its number (see
        # GroupedPose): such a pose is not in +stored+, since it is copied into sprite memory as
        # one of its groups comes up rather than kept there for the whole scene, and its
        # +starts+ count from the start of its own pictures.
        #
        # +tile_set+ is, for a sprite whose poses are drawn from a set of sprite tiles the game
        # loads (Nodes::TilePose), the set's name and how many pieces of each pose are its own;
        # nil for any other sprite. Such a pose stores nothing: each of its own pieces' +starts+
        # is the number of its tile in the set, and the set's room is where they are counted from
        # (SpriteLayout#tile_set_placement).
        #
        # +piece_banks+ is, for a sprite whose pieces name banks of their own, the bank each of each
        # pose's pieces names, a list for each pose, padded as +boxes+ is: a sprite of poses of
        # several banks of colours (ScreenLayout#sprite_bank_parts), or of several lists of colours
        # (ScreenLayout#pose_colors), where all a pose's pieces name one bank. nil for any other.
        SpritePictures = Data.define(:node, :place, :boxes, :mirrors, :encoded, :stored, :starts,
                                     :repeats, :width, :height, :animates, :grouped, :tile_set, :piece_banks) do
          def name = node.name
          def scene = node.scene
          def animates? = animates
          def grouped? = grouped.any?
          def tile_set? = !tile_set.nil?
          def pieces = boxes.first.size
          def stored_bytes = stored.bytesize

          # Every pose drawn out of one box, and none of them another reversed. Then the sprite's
          # own entry can carry that one size and the draw needs no table of poses. A sprite whose
          # pieces name banks of their own carries a table, which holds each piece's bank.
          def one_shape? = pieces == 1 && boxes.map(&:first).uniq.size == 1 && mirrors.none? && piece_banks.nil?

          # Does one pose's tiles follow the last's, all the way down? That is what the plain
          # draw assumes: it multiplies the pose the game is showing by a fixed stride, so
          # the poses have to sit an even distance apart in the order they were declared. A
          # pose that repeats an earlier one is stored once and points back at it, which
          # usually breaks the run — so such a sprite carries the pose table instead, where
          # each pose holds where its own tiles are. Usually, and not always: a cycle whose
          # frames are all the same picture shares one run, which is an even distance of
          # nothing, and it keeps the plain draw.
          #
          # That trade is the one decision here, and it goes this way because the two sides
          # are not the same kind of thing. Falling to the table measured 12 instructions a
          # frame on a four-pose sprite; what it buys is at least one whole pose of picture
          # memory, and picture memory is a WALL — a game that runs out does not build at
          # all, where a frame that is 12 instructions longer is a frame nobody can see.
          # Keeping the plain draw and looking the pose up in a table of its own would cost
          # about two instructions instead of twelve, and it was not worth a third way
          # through the hottest code in the frame to save ten.
          def evenly_spaced? = one_shape? && starts.each_with_index.all? { |at, k| at.first == k * stride }

          # The stride from one pose's tiles to the next, read off where the second one landed
          # rather than divided out of the total: a cycle whose frames are all the same picture
          # shares one run between them, and its stride is then 0, which is the truth.
          def stride = starts.length > 1 ? starts[1].first : 0

          # The room one frame takes, for a sprite kept to one frame at a time: the most any
          # pose's pieces come to together.
          def frame_bytes = frame_piece_bytes.map(&:sum).max

          # Where each pose's pieces sit in that room, in the 32-byte units a tile number counts
          # in. A pose's pieces follow one another, and the pose table names each one's place.
          def room_starts
            frame_piece_bytes.map { |sizes| sizes.each_index.map { |piece| sizes.first(piece).sum / 32 } }
          end

          # Every frame, laid out the way the room is and back to back, for the cartridge: a
          # mirrored pose holds the pictures of the pose it mirrors, and a piece a pose does not
          # have holds nothing, which the console draws as nothing.
          def frames
            room = frame_bytes
            frame_piece_bytes.each_with_index.map do |sizes, k|
              list = frame_pieces(k)
              sizes.each_with_index.map { |bytes, piece| (list[piece] || "".b).ljust(bytes, "\0".b) }.join
                                   .ljust(room, "\0".b)
            end.join.b
          end

          private

          def frame_pieces(k) = encoded[mirrors[k]&.source || k]

          # The bytes of each piece of each pose in its frame, a blank tile where it has none.
          def frame_piece_bytes
            blank = place.narrow? ? 32 : 64
            node.poses.each_index.map do |k|
              list = frame_pieces(k)
              (0...pieces).map { |piece| list[piece]&.bytesize || blank }
            end
          end
        end

        # One pose of a sprite whose picture is in a set of picture groups: the name of the set,
        # the pose's pieces as the bytes copied in when one of its groups comes up, and how many of
        # its pieces are its own. The rest are the blank pieces a short pose is filled out with,
        # which draw the blank tile kept with the sprite's other pictures.
        GroupedPose = Data.define(:set, :bytes, :pieces)

        # A set of pictures and every sprite showing it. Two sprites showing the same pictures
        # store them once (see ObjectArt) — every slot of a pool does — so the set, not the
        # sprite, is what can give sprite memory back.
        PictureSet = Data.define(:sprites) do
          def names = sprites.map(&:name)

          # Every sprite showing it picks among more than one pose while the game runs. One that
          # always shows the same picture has no frames to give up, and it keeps the set whole.
          def can_keep_to_one_frame? = sprites.all?(&:animates?)

          # What keeping every sprite showing it to one frame gives back where memory is over:
          # the pictures every screen shows, and +scene+'s. The set is stored once there however
          # many of them show it, and each costs a frame's room instead.
          def bytes_freed_by_one_frame(scene)
            counted = sprites.count { |sprite| [nil, scene].include?(sprite.scene) }
            return 0 if counted.zero?

            sprites.first.stored_bytes - (sprites.first.frame_bytes * counted)
          end

          # Is the set smaller kept to one frame, on the fullest screen that shows it? A screen
          # keeps a frame's room for each sprite of it that shows the set, and the sprites every
          # screen shows are on all of them.
          def smaller_kept_to_one_frame?
            everywhere = sprites.count { |sprite| sprite.scene.nil? }
            most = sprites.reject { |sprite| sprite.scene.nil? }.group_by(&:scene).values.map(&:size).max || 0
            sprites.first.stored_bytes > sprites.first.frame_bytes * (everywhere + most)
          end
        end
      end
    end
  end
end
