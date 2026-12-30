# frozen_string_literal: true

module VBlank
  module DSL
    # The copy of a place that a turned, lit drawing of it draws, so that the light of its shapes
    # can change as they turn (IR::ShapeLight). The place itself, and every drawing of it that is
    # not turned, stays as it was declared.
    #
    # The copy has the same faces by number, on the same points in space. It differs in what the
    # light routine writes:
    #
    #   - with no shading, each side of a shape in one color shows a slot of its own, shared by the
    #     sides of one color that look one way. The slot starts at the color as declared, and can
    #     show any step of it, from the pictures listed after the slots.
    #   - with a shading, a point that two sides of a shape light differently is two points here,
    #     one for each, and the light is what the copy's point lights add.
    class RelitPlace < Place # :nodoc:
      # +place+ is the declared Place, +light_steps+ its console's. The block gives the name of
      # the picture of one pixel for a color, as Place's does.
      def initialize(place, light_steps:, &one_color_picture)
        name_end = place.shading ? Messages::MadeNames::SPLIT_PLACE_END : Messages::MadeNames::LIT_PLACE_END
        super(:"#{place.name}#{name_end}", nil, light_steps: light_steps, shape_light: place.shape_light,
                                             shaded: !place.shading.nil?, &one_color_picture)
        @written_name = place.name
        @shading = place.shading
        @listed_pictures = place.listed_pictures
        @color_pictures = place.color_pictures
        @see_through = place.see_through?
        @slot_rows = []
        @way_rows = []
        @point_rows = []
        @slot_pictures = []
        @ramp_pictures = []
        @shaded ? split_points(place) : give_slots(place)
      end

      attr_reader :written_name

      # With no shading: four numbers for each slot the light points, the way its sides look and
      # where the pictures of its color start, less their darkest step (IR::ShapeLight).
      attr_reader :slot_rows

      # With a shading: the ways the sides of the place's shapes look, three numbers each.
      attr_reader :way_rows

      # With a shading: three numbers for each point, which of #way_rows its side looks there,
      # below nought where no shape lights it, the point of the place it is, and the light its
      # faces hold.
      attr_reader :point_rows

      # The slot the first row of #slot_rows points: after the listed pictures and the colors.
      def first_lit_slot = @listed_pictures.length + @color_pictures.length

      def drawn_pictures = @listed_pictures + @color_pictures + @slot_pictures + @ramp_pictures

      def slot_count = first_lit_slot + @slot_pictures.length

      # The slots from this one on only ever show pictures of one pixel: the colors, which no
      # verb of the game's points elsewhere, and the light's own.
      def one_pixel_slots_from = (@listed_pictures.length unless @shaded)

      def faces_table
        slots = drawn_pictures.each_with_index.to_h
        @faces.each_with_index.flat_map do |(picture, corners), face|
          [@face_slots&.fetch(face, nil) || slots.fetch(picture), *corners.flatten]
        end
      end

      private

      # Each side of a shape in one color given the slot of its color and the way it looks.
      def give_slots(place)
        @points = place.points
        @faces = place.faces
        sides = place.shape_faces.map { |face, lit| [face, [[lit.color, lit.shares], lit.ways.first]] }
        groups = sides.map(&:last).uniq
        @face_slots = sides.to_h { |face, group| [face, first_lit_slot + groups.index(group)] }
        @slot_pictures = groups.map { |group| @faces[sides.to_h.key(group)].first }
        ramps = add_color_ramps(groups.map(&:first).uniq)
        @slot_rows = groups.map { |look, way| [*way, ramps.fetch(look)] }
      end

      # For each of +looks+, [color, shares], the pictures of the color's steps added, darkest
      # first, and returns where they start, less the darkest step.
      def add_color_ramps(looks)
        darkest = shape_light.darkest_step(@light_steps)
        first = first_lit_slot + @slot_pictures.length
        looks.to_h do |color, shares|
          start = first + @ramp_pictures.length
          (darkest..@light_steps).each do |step|
            @ramp_pictures << @one_color_picture.call(shape_light.shade(color, step, @light_steps), true, shares)
          end
          [[color, shares], start - darkest]
        end
      end

      # The faces' corners given a point for each way a shape lights them, the place's own
      # numbers kept for the first of each, so the points are in the same spots.
      def split_points(place)
        @points = place.points.dup
        rows = place.points.each_index.map { |point| [-1, point, 0] }
        ways_at = {}
        numbers = {}
        claimed = Set.new
        @faces = place.faces.each_with_index.map do |(picture, corners), face|
          ways = place.shape_faces[face]&.ways
          moved = corners.each_with_index.map do |(point, u, v, light), k|
            way = ways && ways[k]
            number = numbers[[point, way]] ||= begin
              number = claimed.add?(point) ? point : @points.push(place.points[point]).length - 1
              rows[number] = [way ? ways_at[way] ||= ways_at.size : -1, point, light]
              number
            end
            [number, u, v, light]
          end
          [picture, moved]
        end
        @way_rows = ways_at.keys
        @point_rows = rows
      end
    end
  end
end
