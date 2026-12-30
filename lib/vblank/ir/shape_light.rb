# frozen_string_literal: true

module VBlank
  module IR
    # The light of a place's shapes (`box`, `disc` and `ball`), in whole numbers.
    #
    # One light stands in the place (Light). A side is lit by the angle between the way it looks
    # and the way to the light: the cosine of that angle, which three products give. A side that
    # looks toward the light is fully lit, and one that faces away keeps a share of its color, so
    # that no side is black unless the game asks for it.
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
    #
    # ### The colors of a light
    #
    # A light can have a color of its own, and another for the sides it does not reach. Where no
    # shading lights the place, the build works each step of each face color out under them
    # (Light#shade), so the colors cost nothing as the game runs. A shading decides the colors of
    # its place, so there the two can only be grays, which say how bright the brightest and the
    # darkest side are.
    module ShapeLight
      # A level of light has twelve bits of fraction: this is fully lit.
      FULL = 1 << 12

      # The way to the light a game has where it gives none, [right, up, ahead]: mostly up, some
      # toward the near edge and a little to the left. A side is fully lit where it looks as near
      # the light as straight up does.
      FROM = [-2, 6, -3].freeze

      # How much of the difference between the darkest and the brightest side one whole turn of the
      # light's cosine gives: with FROM, a side that looks straight up is just fully lit; with a way
      # the game gives, only a side that looks straight at the light is.
      GAIN = 7.0 / 13
      GIVEN_GAIN = 0.5

      # The share of its color a side that faces away from the light keeps.
      DARKEST_SHARE = 0.3

      # The least and most a part of the way to the light is, in sixteen bits.
      TOWARD_RANGE = [-32_768, 32_767].freeze

      module_function

      # The way +vector+ ([x, y, z], any length) points, as a unit with twelve bits of fraction.
      def direction(vector)
        length = Math.sqrt(vector.sum { |part| part * part })
        vector.map { |part| (part / length * FULL).round }
      end

      # The step of +steps+ a color lit to +level+ is darkened to, the nearest.
      def step(level, steps) = ((level * steps) + (FULL / 2)) >> 12

      # The light of a game: the way to it and the light of a side level with it (+toward+ and
      # +level+, twelve bits of fraction), the least and most light a side gets (+darkest+ and
      # +brightest+), and the 15-bit colors of the light and of where it does not reach, each nil
      # where the game gave none.
      Light = Data.define(:toward, :level, :darkest, :brightest, :color, :everywhere) do
        # How lit a side looking +way+ (ShapeLight.direction) is as declared.
        def level_of_way(way)
          dot = way.zip(toward).sum { |part, to| part * to }
          (level + (dot >> 12)).clamp(*least_and_most)
        end

        def least_and_most = [darkest, brightest].minmax

        # The darkest step any side is darkened to.
        def darkest_step(steps) = ShapeLight.step(darkest, steps)

        # +face+ (15 bits) at +step+ of +steps+ under this light: the light there is part way from
        # +everywhere+ at the darkest step to +color+ at the last, and each of red, green and blue
        # is the face's times the light's, to the nearest. With neither color given, that is the
        # face's times +step+ over +steps+.
        def shade(face, step, steps)
          first = darkest_step(steps)
          span = steps - first
          whole = 31 * steps * span
          [0, 5, 10].sum do |at|
            most = (color ? (color >> at) & 31 : 31) * steps
            least = everywhere ? ((everywhere >> at) & 31) * steps : 31 * first
            light = (least * span) + ((most - least) * (step - first))
            (((((face >> at) & 31) * light) + (whole / 2)) / whole) << at
          end
        end

        # The light of a corner looking +way+, as a face of a shaded place holds it.
        def corner_light(way) = [level_of_way(way) << 4, Nodes::FillFace::LIGHTEST].min
      end

      # The light a game has: +from+ is the way to it ([right, up, ahead], any length, nil for
      # FROM), +color+ and +everywhere+ 15-bit colors or nil. With +shaded+, for a place a shading
      # lights, the two are grays that set how bright the brightest and the darkest side are.
      def light(from: nil, color: nil, everywhere: nil, shaded: false)
        least = (shaded && brightness(everywhere)) || DARKEST_SHARE
        most = (shaded && brightness(color)) || 1.0
        spread = (most - least) * (from ? GIVEN_GAIN : GAIN)
        way = from || FROM
        length = Math.sqrt(way.sum { |part| part * part })
        Light.new(toward: way.map { |part| (part / length * spread * FULL).round }.freeze,
                  level: ((least + spread) * FULL).round, darkest: (least * FULL).round, brightest: (most * FULL).round,
                  color: (color unless shaded), everywhere: (everywhere unless shaded))
      end

      # The light of a game that gives no `sunlight`.
      PLAIN_LIGHT = light

      # How bright the gray +color+ (15 bits) is, 0 to 1, or nil for no color.
      def brightness(color) = color && (color & 31) / 31.0

      # Is +color+ (15 bits) a gray, or no color?
      def gray?(color) = color.nil? || [color & 31, (color >> 5) & 31, (color >> 10) & 31].uniq.one?

      # The way to the light measured along a shape's right, up and ahead arrows, into the three
      # variables +into+. +arrows+ is each arrow's three variables, along x, y and z, with sixteen
      # bits of fraction. An arrow so long that the light along it leaves sixteen bits gives the
      # most they hold.
      def toward_statements(toward, arrows, into:)
        into.zip(arrows).map do |variable, arrow|
          parts = toward.zip(arrow).map { |part, name| Build.mul_fix(Build.int(part), Build.var_ref(name), 16) }
          Build.set(variable, Build.clamped(parts.reduce { |sum, part| Build.binop(:+, sum, part) }, *TOWARD_RANGE))
        end
      end

      # A shape in a place with no shading: the slot in list +slots+ of each of +sides+ ways,
      # from slot +first+ on, pointed at its color's picture at the light of that way. +table+
      # holds four numbers a way: the way, and where the pictures of its color start, less their
      # darkest step. +toward+ is the variables #toward_statements set, and +at+ and +index+
      # variables for the loop.
      def slot_statements(light:, level:, table:, slots:, sides:, first:, steps:, toward:, at:, index:)
        side = Build.var_ref(index)
        entry = Build.var_ref(at)
        slot = Build.binop(:+, side, first)
        lit = level_of(light, level, table, entry, toward)
        step = Build.shift_right(Build.binop(:+, Build.binop(:*, lit, steps), FULL / 2), 12)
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
      def point_statements(light:, ways:, count:, levels:, table:, lights:, added:, points:, toward:, at:, index:)
        number = Build.var_ref(index)
        entry = Build.var_ref(at)
        row = ->(part) { Build.table_get(table, Build.binop(:+, entry, part), in_range: true) }
        game = Build.list_get(added, row.call(1))
        lit = Build.list_get(levels, row.call(0))
        relit = Build.if_(Build.binop(:>=, row.call(0), 0),
                          Build.list_set(lights, number, Build.binop(:+, Build.binop(:-, lit, row.call(2)), game)))
        relit.else = Build.else_(Build.list_set(lights, number, game))
        level = level_of(light, Build.int(light.level), ways, entry, toward)
        corner = Build.clamped(Build.binop(:*, level, 16), 0, Nodes::FillFace::LIGHTEST)
        [Build.repeat(count, index, Build.set(at, Build.binop(:*, number, WAY_ROW)), Build.list_set(levels, number, corner)),
         Build.repeat(points, index, Build.set(at, Build.binop(:*, number, POINT_ROW)), relit)]
      end

      # The light of a side level with the way to it, and the least and most a side gets, as
      # #point_statements wrote them into +statements+: for a lowering that works those sums its
      # own way.
      def point_level_numbers(statements)
        level = statements.first.children.last.value.operand.lhs
        [level.operand.rhs.value, level.min.value, level.max.value]
      end

      SLOT_ROW = 4  # numbers a way in #slot_statements' table
      WAY_ROW = 3   # numbers a way in #point_statements' table of ways
      POINT_ROW = 3 # numbers a point in #point_statements' table of points

      # The level of a side looking the way that starts +entry+ along +table+
      # (Light#level_of_way, as statements, the way to the light in the variables +toward+, and
      # +level+ the light of a side level with it).
      def level_of(light, level, table, entry, toward)
        parts = toward.each_with_index.map do |name, axis|
          Build.binop(:*, Build.table_get(table, Build.binop(:+, entry, axis), in_range: true), Build.var_ref(name))
        end
        dot = parts.reduce { |sum, part| Build.binop(:+, sum, part) }
        Build.clamped(Build.binop(:+, Build.shift_right(dot, 12), level), *light.least_and_most)
      end
    end
  end
end
