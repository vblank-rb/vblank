# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class SNES
        # The one state a checked run lets a Super Nintendo cartridge differ from its game in: a
        # sprite kept to a room in video memory (Lowering::PoseRooms) showing the pose its room
        # holds while its new pose waits for a blank with room for it.
        #
        # The cartridge notes each drawing's waits (Runtime::PoseRooms::INSTEAD), and the
        # interpreter is told to draw those sprites so (Reference#show_poses_instead), and then
        # compared pixel for pixel as ever. A sprite is let show only the pose it was last drawn
        # showing on the drawing before, with its own flip, size and colours, and only for as many
        # drawings on end as the build worked out a wait can last
        # (Lowering::PoseRooms::Rooms#wait_bound), none where every pose fits one blank together.
        class PoseWaits
          # +rooms+ is what the build told of its rooms, and +waits+ the cartridge's notes: by
          # drawing, each waiting sprite's name and the number of the picture it was shown with.
          def initialize(rooms:, waits:)
            @rooms = rooms
            @waits = waits
            @last = {} # by sprite, the pose and colours it was last drawn with
            @run = Hash.new(0) # ...and how many drawings on end it has waited
            @drawn = {} # ...and the drawing it was last drawn on
            @refused = nil
          end

          # What the sprite +name+ shows at drawing +drawing+ in place of the picture +picture+ in
          # the list of colours numbered +recolor+, as a Reference::PoseShown, or nil for what the
          # game says.
          def pose_shown(name, drawing:, picture:, recolor:)
            forget(name) unless @drawn[name] == drawing - 1
            @drawn[name] = drawing
            number = @waits.dig(drawing, name)
            return noted(name, Reference::PoseShown.new(picture: picture, recolor: recolor)) unless number

            shown = held_pose(number)
            refuse_wait(name, drawing, shown)
            shown
          end

          # The first wait no cartridge keeping its rule could note, in words, or nil.
          def difference = @refused

          private

          # A sprite not drawn on the drawing before has no pose to be kept to.
          def forget(name)
            @last.delete(name)
            @run.delete(name)
          end

          # A drawing with no wait: what the room holds from here.
          def noted(name, shown)
            @last[name] = shown
            @run.delete(name)
            nil
          end

          def held_pose(number)
            picture, recolor = @rooms.pictures.fetch(number)
            Reference::PoseShown.new(picture: picture, recolor: recolor)
          end

          def refuse_wait(name, drawing, shown)
            @run[name] += 1
            @refused ||= wait_message(name, drawing, shown)
          end

          def wait_message(name, drawing, shown)
            sprite = "drawing #{drawing}: the cartridge kept sprite #{name.inspect}'s old pose"
            last = @last[name]
            return "#{sprite}, and no drawing before it had shown it one" unless last
            unless last.picture == shown.picture && last.recolor == shown.recolor
              return "#{sprite} as #{shown.picture.inspect}, where it last showed #{last.picture.inspect}"
            end
            return if @run[name] <= @rooms.wait_bound

            "#{sprite} for #{@run[name]} drawings on end, where a wait can last #{@rooms.wait_bound}"
          end
        end
      end
    end
  end
end
