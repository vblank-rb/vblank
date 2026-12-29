# frozen_string_literal: true

module VBlank
  module IR
    # The light of a place's shapes (`box`, `disc` and `ball`), in whole numbers.
    #
    # One light stands in the place. A side is lit by the angle between the way it looks and the
    # way to the light: the cosine of that angle, which three products give. A side that looks
    # straight up is fully lit, and one that faces away keeps a share of its color, so that no
    # side is black.
    #
    # The build lights a shape as it is declared, and a shape drawn turned is lit again as the
    # game runs. Both work the same sums, so a shape turned to face as it was declared is the
    # same to the pixel as one drawn unturned.
    #
    # ### The sums
    #
    # They are the ones the PlayStation's maths chip works (psx-spx, "GTE Coordinate
    # Calculation Commands", MVMVA): the way a side looks and the way to the light are numbers
    # of sixteen bits with twelve of fraction, their three products are added whole, and only
    # the sum is shifted down. That PlayStation gives them to the chip, and every other console
    # works them as written.
    #
    # ### How a turned shape is lit
    #
    # The shape's sides are not turned to the light. The light is turned into the shape's own
    # arrows instead (#toward_statements), three products an arrow once a drawing, and each way
    # a side looks then costs the same three products it would unturned.
    #
    # A turned, lit shape is drawn from a copy of its place (DSL::RelitPlace) whose colors a
    # routine of its own sets before the faces are drawn:
    #
    #   - with no shading, the sides of one color that look one way have a picture slot of their
    #     own, pointed along a run of one-pixel pictures from the darkest step of the color to
    #     the color itself (#slot_statements);
    #   - with a shading, each corner has a point of its own where two sides light it
    #     differently, and the light is written as what the game adds to that point
    #     (#point_statements).
    #
    # Everything after that is the place's ordinary drawing.
    module ShapeLight
      # A level of light has twelve bits of fraction: this is fully lit.
      FULL = 1 << 12

      # The way to the light, [x, y, z]: mostly up, some toward the near edge and a little to the
      # left (-2/7, 6/7, -3/7). It is as long as the light a side gets for looking straight along
      # it, 7/10 of 7/13 of FULL: a side is fully lit where it looks as near the light as straight
      # up does.
      TOWARD = [-441, 1323, -662].freeze

      # The light of a side that looks level with the way to the light: 0.3 and 7/10 of 7/13.
      LEVEL = 2773

      # The light of a side that faces away from the light: 0.3 of its color.
      DARKEST = 1229

      # The least and most a part of the way to the light is, in sixteen bits.
      TOWARD_RANGE = [-32_768, 32_767].freeze

      module_function

      # The way +vector+ ([x, y, z], any length) points, as a unit with twelve bits of fraction.
      def direction(vector)
        length = Math.sqrt(vector.sum { |part| part * part })
        vector.map { |part| (part / length * FULL).round }
      end

      # How lit a side looking +way+ (#direction) is as declared, DARKEST to FULL.
      def level(way)
        dot = way.zip(TOWARD).sum { |part, toward| part * toward }
        (LEVEL + (dot >> 12)).clamp(DARKEST, FULL)
      end

      # The step of +steps+ a color lit to +level+ is darkened to, the nearest.
      def step(level, steps) = ((level * steps) + (FULL / 2)) >> 12

      # The darkest step any side is darkened to.
      def darkest_step(steps) = step(DARKEST, steps)

      # +color+ (15 bits) at +step+ of +steps+: each of red, green and blue to the nearest.
      def shade(color, step, steps)
        [0, 5, 10].sum { |at| (((((color >> at) & 31) * step) + (steps / 2)) / steps) << at }
      end

      # The light of a corner looking +way+, as a face of a shaded place holds it.
      def corner_light(way) = [level(way) << 4, Nodes::FillFace::LIGHTEST].min

      # The way to the light measured along a shape's right, up and ahead arrows, into the three
      # variables +into+. +arrows+ is each arrow's three variables, along x, y and z, with sixteen
      # bits of fraction. An arrow so long that the light along it leaves sixteen bits gives the
      # most they hold.
      def toward_statements(arrows, into:)
        into.zip(arrows).map do |variable, arrow|
          parts = TOWARD.zip(arrow).map { |part, name| Build.mul_fix(Build.int(part), Build.var_ref(name), 16) }
          Build.set(variable, Build.clamped(parts.reduce { |sum, part| Build.binop(:+, sum, part) }, *TOWARD_RANGE))
        end
      end

      # A shape in a place with no shading: the slot in list +slots+ of each of +sides+ ways,
      # from slot +first+ on, pointed at its color's picture at the light of that way. +table+
      # holds four numbers a way: the way, and where the pictures of its color start, less their
      # darkest step. +toward+ is the variables #toward_statements set, and +at+ and +index+
      # variables for the loop.
      def slot_statements(table:, slots:, sides:, first:, steps:, toward:, at:, index:)
        side = Build.var_ref(index)
        entry = Build.var_ref(at)
        slot = Build.binop(:+, side, first)
        step = Build.shift_right(Build.binop(:+, Build.binop(:*, level_of(table, entry, toward), steps), FULL / 2), 12)
        picture = Build.binop(:+, Build.table_get(table, Build.binop(:+, entry, 3), in_range: true), step)
        [Build.repeat(sides, index,
                      Build.set(at, Build.binop(:*, side, SLOT_ROW)),
                      Build.list_set(slots, slot, Build.binop(:-, picture, slot)))]
      end

      # A shape in a shaded place: what is added to each of +points+ points written into list
      # +lights+, its light now less the light its faces hold, and what the game adds to the point
      # it was made from (list +added+). The light of each of +count+ ways is worked out once,
      # into list +levels+, from the three numbers a way in table +ways+. +table+ holds three
      # numbers a point: which way its side looks, below nought where no light of the shape's is
      # on it, the point it was made from, and the light its faces hold.
      def point_statements(ways:, count:, levels:, table:, lights:, added:, points:, toward:, at:, index:)
        number = Build.var_ref(index)
        entry = Build.var_ref(at)
        row = ->(part) { Build.table_get(table, Build.binop(:+, entry, part), in_range: true) }
        game = Build.list_get(added, row.call(1))
        lit = Build.list_get(levels, row.call(0))
        relit = Build.if_(Build.binop(:>=, row.call(0), 0),
                          Build.list_set(lights, number, Build.binop(:+, Build.binop(:-, lit, row.call(2)), game)))
        relit.else = Build.else_(Build.list_set(lights, number, game))
        light = Build.clamped(Build.binop(:*, level_of(ways, entry, toward), 16), 0, Nodes::FillFace::LIGHTEST)
        [Build.repeat(count, index, Build.set(at, Build.binop(:*, number, WAY_ROW)), Build.list_set(levels, number, light)),
         Build.repeat(points, index, Build.set(at, Build.binop(:*, number, POINT_ROW)), relit)]
      end

      SLOT_ROW = 4  # numbers a way in #slot_statements' table
      WAY_ROW = 3   # numbers a way in #point_statements' table of ways
      POINT_ROW = 3 # numbers a point in #point_statements' table of points

      # The level of a side looking the way that starts +entry+ along +table+ (#level, as
      # statements, the way to the light in the variables +toward+).
      def level_of(table, entry, toward)
        parts = toward.each_with_index.map do |name, axis|
          Build.binop(:*, Build.table_get(table, Build.binop(:+, entry, axis), in_range: true), Build.var_ref(name))
        end
        dot = parts.reduce { |sum, part| Build.binop(:+, sum, part) }
        Build.clamped(Build.binop(:+, Build.shift_right(dot, 12), LEVEL), DARKEST, FULL)
      end
    end
  end
end
