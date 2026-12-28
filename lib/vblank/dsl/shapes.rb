# frozen_string_literal: true

module VBlank
  module DSL
    #--
    # The points and faces of the shapes a place's block names (Place#box, #disc and #ball),
    # worked out when the game is built. A shape is only points and faces, each made through
    # Place#point and Place#face, so nothing that draws a place knows shapes exist.
    #
    # Every side goes round clockwise as seen from outside the shape, which is the face a place
    # draws. Each shape is convex, so leaving out the sides seen from behind leaves exactly the
    # part the viewer can see, in whatever order the sides are drawn.
    #++
    module Shapes # :nodoc:
      # How many sides round a disc or a ball has where the game gives no `sides:`, and the
      # fewest and the most it can give.
      SIDES = 12
      FEWEST_SIDES = 3
      MOST_SIDES = 64

      # One flat side of a shape: the numbers of its points among the shape's own, where each of
      # them falls on a picture ([across, down], a picture's width and height each counted as
      # one), and the part of the shape it is: :cap, the parts a disc's picture goes on, or :wall.
      Side = Data.define(:corners, :spots, :part)

      # A shape: its points, each [x, y, z], and its sides.
      Shape = Data.define(:points, :sides)

      # A whole picture on a side of four corners, clockwise from its top left.
      WHOLE_PICTURE = Ractor.make_shareable([[0, 0], [1, 0], [1, 1], [0, 1]])

      # Each side of a box, its corners as which way from the middle each lies (x, y, z),
      # clockwise from the top left as seen from outside. Ahead is up on the top, and near is up
      # on the bottom.
      BOX_SIDES = Ractor.make_shareable([
        [[-1, 1, -1], [1, 1, -1], [1, -1, -1], [-1, -1, -1]], # near
        [[1, 1, 1], [-1, 1, 1], [-1, -1, 1], [1, -1, 1]],     # far
        [[1, 1, -1], [1, 1, 1], [1, -1, 1], [1, -1, -1]],     # right
        [[-1, 1, 1], [-1, 1, -1], [-1, -1, -1], [-1, -1, 1]], # left
        [[-1, 1, 1], [1, 1, 1], [1, 1, -1], [-1, 1, -1]],     # top
        [[-1, -1, -1], [1, -1, -1], [1, -1, 1], [-1, -1, 1]]  # bottom
      ])

      module_function

      # A box +size+ ([across, up, ahead]) about +middle+.
      def box(size, middle)
        corners = BOX_SIDES.flatten(1).uniq
        points = corners.map do |ways|
          ways.zip(size, middle).map { |way, length, at| at + (way * length / 2.0) }
        end
        sides = BOX_SIDES.map do |side|
          Side.new(corners: side.map { |ways| corners.index(ways) }, spots: WHOLE_PICTURE, part: :cap)
        end
        Shape.new(points: points, sides: sides)
      end

      # A disc of +radius+ and +height+ with +count+ sides round, standing on its bottom, whose
      # middle is +bottom_middle+. Its points are the top ring then the bottom ring.
      def disc(radius, height, count, bottom_middle)
        x, y, z = bottom_middle
        turns = ring_turns(count)
        points = [y + height, y].flat_map do |level|
          turns.map { |across, ahead| [x + (radius * across), level, z + (radius * ahead)] }
        end
        faces = flat_faces(count)
        top = faces.map do |ring|
          Side.new(corners: ring, spots: ring.map { |k| [(1 + turns[k][0]) / 2, (1 - turns[k][1]) / 2] }, part: :cap)
        end
        bottom = faces.map(&:reverse).map do |ring|
          Side.new(corners: ring.map { |k| count + k },
                   spots: ring.map { |k| [(1 + turns[k][0]) / 2, (1 + turns[k][1]) / 2] }, part: :cap)
        end
        Shape.new(points: points, sides: top + disc_walls(count) + bottom)
      end

      # A ball of +radius+ about +middle+ with +count+ sides round, and half as many bands from
      # pole to pole: rings of points between, triangles at the poles.
      def ball(radius, count, middle)
        x, y, z = middle
        bands = (count + 1) / 2
        turns = ring_turns(count)
        rings = (1...bands).map do |band|
          tilt = (Math::PI * band / bands) - (Math::PI / 2)
          turns.map do |across, ahead|
            [x + (radius * Math.cos(tilt) * across), y + (radius * Math.sin(tilt)), z + (radius * Math.cos(tilt) * ahead)]
          end
        end
        points = [[x, y - radius, z], *rings.flatten(1), [x, y + radius, z]]
        Shape.new(points: points, sides: ball_sides(bands, count, points.length - 1))
      end

      # The way out from a ring's middle to each of its points, [across, ahead], clockwise seen
      # from above, turned so that a flat side faces the near edge.
      def ring_turns(count)
        (0...count).map do |k|
          angle = Math::PI - (Math::PI / count) + (2 * Math::PI * k / count)
          [Math.sin(angle), Math.cos(angle)]
        end
      end

      # A flat round side of +count+ points in as few faces as cover it: faces of four out from
      # point 0, and a last one of three where the count is odd.
      def flat_faces(count)
        (1..(count - 2)).step(2).map { |k| [0, k, k + 1, k + 2].select { |point| point < count } }
      end

      # The sides round a disc, from its top ring to its bottom one. A picture goes once round,
      # its middle on the side that faces the near edge.
      def disc_walls(count)
        (0...count).map do |k|
          after = (k + 1) % count
          left = 0.5 - ((k + 0.5) / count)
          right = left + (1.0 / count)
          Side.new(corners: [after, k, count + k, count + after],
                   spots: [[left, 0], [right, 0], [right, 1], [left, 1]], part: :wall)
        end
      end

      # A ball's sides. Point 0 is the bottom pole and +top+ the top one, with +bands+ - 1 rings
      # of +count+ points between.
      def ball_sides(bands, count, top)
        ring = ->(band, k) { 1 + (band * count) + (k % count) }
        below = (0...count).map { |k| [0, ring.call(0, k + 1), ring.call(0, k)] }
        between = (0...(bands - 2)).flat_map do |band|
          (0...count).map do |k|
            [ring.call(band + 1, k + 1), ring.call(band + 1, k), ring.call(band, k), ring.call(band, k + 1)]
          end
        end
        above = (0...count).map { |k| [top, ring.call(bands - 2, k), ring.call(bands - 2, k + 1)] }
        (below + between + above).map { |corners| Side.new(corners: corners, spots: nil, part: :wall) }
      end
    end
  end
end
