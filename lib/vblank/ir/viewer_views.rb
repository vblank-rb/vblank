# frozen_string_literal: true

module VBlank
  module IR
    # How a viewer is turned to look at a spot, circled round one and glided to another view, as
    # statements every target runs (see DSL::Viewer). Every number is a fraction with sixteen
    # bits, and an angle is in degrees.
    #
    # ### A view is two angles
    #
    # A view with a level horizon is its spot and two angles: the heading, which way round it
    # faces (0 is along z, a quarter turn right is along x), and the tilt, how far up it looks (-90
    # is straight down). The three arrows are made from the two angles with the table of sines
    # (#facing_statements). Looking at a spot is finding the two angles, with a table of
    # arctangents (Angles), so no square root is needed: how far away a spot is along
    # the flat is measured along the heading just found.
    #
    # ### Why nothing drifts
    #
    # Nothing here adds a small turn to the arrows again and again. Circling keeps its own angle,
    # distance and height and works the spot and the arrows out from them each time, and a glide
    # works them out from its two ends and how far along it is. So a viewer circling a spot that
    # stays put comes round to exactly where it was.
    #
    # Round a spot that moves, the distance out is read afresh each time. That reading must not be
    # short or long on average, or the viewer falls into the spot, or away from it, a hair at a
    # time. So a distance measured with a sine and cosine, or laid out with them, is stretched by
    # what that pair is short of length one (#stretch_statements). What is left is the last few
    # steps of the numbers themselves, which can round the same way time after time, so a reading
    # that close to the kept distance is the same distance (#same_distance?).
    class ViewerViews
      ONE = 1 << 16
      AXES = ViewerMotion::AXES
      WHOLE_TURN = ViewerMotion::WHOLE_TURN
      HALF_TURN = 180 << 16
      QUARTER_TURN = 90 << 16

      # Which way a circle goes round, by the direction the viewer goes.
      CIRCLE_SIGNS = { left: 1, right: -1 }.freeze

      # The arctangent table: the angle whose tangent is each sixty-fourth from 0 to 1, in degrees,
      # and one past the end for the step above the last.
      ARCTANGENT_STEPS = 64
      ARCTANGENTS = Ractor.make_shareable((0..ARCTANGENT_STEPS + 1).map do |k|
        (Math.atan(k.fdiv(ARCTANGENT_STEPS)) * 180 / Math::PI * ONE).round
      end)

      # A distance this short is no distance: a spot nearer than this along the flat is straight
      # above or below, and one nearer than this every way is the spot the viewer stands on. A
      # 256th of a whole.
      NO_DISTANCE = ONE / 256

      # Where the arrow ahead lies this flat along the floor or less, it is too near straight up
      # or down to tell the heading from, and the arrow to the right tells it.
      #
      # Two limits, because one cannot do both jobs. The right arrow gives the heading with the
      # roll added, so too wide a limit lets a roll turn the answer. Many small turns leave a viewer
      # tipped "straight down" a little past it, where the ahead arrow points back, so too narrow a
      # limit lets a slow pitch pass vertical and read the opposite way.
      #
      # This one is for look_at, orbit and glide_to, which turn the picture by the answer: a jump
      # of half a turn shows, so it is wide (about 4 degrees). It holds a quarter turn made in
      # steps of a tenth of a degree.
      NEAR_UPRIGHT = ONE / 16

      # The limit for a heading a game reads (DSL::Viewer#heading and #upright_facing), where a
      # roll must not turn the answer: about a degree. It holds a quarter turn made in steps of a
      # quarter of a degree.
      READING_NEAR_UPRIGHT = ONE / 64

      # A glide notices that the game moved the viewer when any of its numbers is further than
      # this from what the glide wrote there: about a thousandth of a whole.
      MOVED_SLACK = 64

      # A distance read this close to the one a circle keeps is the same distance: this many of a
      # number's last steps, and two more for every whole of the distance. It is the most the sums
      # that lay a distance out and read it back can be wrong by.
      READING_STEPS = 4

      # A viewer within this many degrees of the way a view faces already has that view: an eighth
      # of a degree, about the error of an angle read back from the arrows.
      SAME_FACING = ONE / 8

      # A heading a game reads is given to the nearest step of this many degrees, so that the
      # error of reading it back from the arrows does not show: a viewer turned to 90 reads 90,
      # and one turned all the way round reads 0, not a whisker under 360.
      HEADING_STEP = ONE / 8

      # Two ends of a glide this near to opposite each other round the spot count as opposite,
      # and the viewer goes round to its left.
      OPPOSITE = 179 << 16

      # The nine numbers of a viewer a glide watches for the game's own moves: its spot and the
      # arrows to the right and ahead. The other two arrows settle the up arrow.
      WATCHED = %i[x y z right_x right_y right_z ahead_x ahead_y ahead_z].freeze

      # The scratch parts every statement here may work in.
      SCRATCH = %i[heading tilt angle sin_h cos_h sin_t cos_t dx dy dz faced across stretch reach].freeze

      # What circling keeps between one time and the next.
      CIRCLE_STATE = [:circle_kept, :circle_stale, :circle_heading, :circle_across, :circle_up, :circle_by,
                      *%i[x y z].map { |axis| :"circle_last_#{axis}" },
                      *%i[x y z].map { |axis| :"circle_spot_#{axis}" }].freeze

      # What a glide keeps between one frame and the next.
      GLIDE_STATE = [:glide_running, :glide_frame, :glide_frames, :glide_length, :glide_asked_length, :glide_stale,
                     :glide_share,
                     :glide_heading, :glide_turn, :glide_across, :glide_across_by, :glide_up, :glide_up_by,
                     :glide_off_heading, :glide_off_tilt,
                     *%i[x y z].map { |axis| :"glide_to_#{axis}" },
                     *%i[x y z].map { |axis| :"glide_spot_#{axis}" },
                     *%i[x y z].map { |axis| :"glide_want_#{axis}" },
                     *WATCHED.map { |part| :"glide_last_#{part}" }].freeze

      # The spot a view is asked to look at, round or from: three parts every verb here sets.
      SPOT = %i[spot_x spot_y spot_z].freeze

      # +variable+ answers the variable of the viewer's part, as DSL::Viewer#variable does.
      # +sines+ is the table of sines, +angles+ the routine finding an angle (an Angles).
      def initialize(variable, sines:, angles:)
        @variable = variable
        @sines = sines
        @angles = angles
        @motion = ViewerMotion.new(variable)
      end

      # The arctangent routine and the variables it is handed its two distances in, shared by
      # every viewer of a game: the angle whose tangent is +up+ over +along+, in degrees from -180
      # to 180, left in +out+.
      #
      # The table holds the angles up to 45 degrees, where one distance is no more than the other.
      # The rest of the circle is that eighth mirrored: a quarter turn less it where +up+ is the
      # longer, a half turn less where +along+ points back, and the other way round where +up+
      # points down.
      Angles = Data.define(:routine, :table, :up, :along, :out, :ratio) do
        # [set the two distances, call, take the answer into +into+].
        def find(up_value, along_value, into)
          [Build.set(up, up_value), Build.set(along, along_value), Build.call(routine), Build.copy(into, out)]
        end

        def statements
          rise = Build.absolute(Build.var_ref(up))
          run = Build.absolute(Build.var_ref(along))
          shallow = Build.if_(Build.binop(:>=, run, rise), *eighth(rise, run))
          shallow.else = Build.else_(*eighth(run, rise), Build.set(out, Build.binop(:-, QUARTER_TURN, Build.var_ref(out))))
          [Build.set(out, 0),
           Build.if_(Build.binop(:!=, Build.binop(:|, rise, run), 0),
                     shallow,
                     Build.if_(Build.binop(:<, Build.var_ref(along), 0),
                               Build.set(out, Build.binop(:-, HALF_TURN, Build.var_ref(out)))),
                     Build.if_(Build.binop(:<, Build.var_ref(up), 0), Build.set(out, Build.neg(Build.var_ref(out)))))]
        end

        private

        # The angle for +short+ over +long+, from the table, stepped between two of its entries.
        def eighth(short, long)
          step = 16 - ARCTANGENT_STEPS.bit_length + 1
          place = Build.shift_right(Build.var_ref(ratio), step)
          here = Build.table_get(table, place)
          above = Build.table_get(table, Build.binop(:+, place, 1))
          part = Build.binop(:&, Build.var_ref(ratio), (1 << step) - 1)
          [Build.set(ratio, Build.div_fix(short, long, 16)),
           Build.set(out, Build.binop(:+, here, Build.shift_right(Build.binop(:*, Build.binop(:-, above, here), part), step)))]
        end
      end

      # The three arrows made from the heading and tilt parts.
      def facing_statements
        [*sine_and_cosine(var(:heading), :sin_h, :cos_h),
         *sine_and_cosine(var(:tilt), :sin_t, :cos_t),
         set(:right_x, var(:cos_h)), set(:right_y, 0), set(:right_z, Build.neg(var(:sin_h))),
         set(:up_x, Build.neg(times(var(:sin_h), var(:sin_t)))), set(:up_y, var(:cos_t)),
         set(:up_z, Build.neg(times(var(:cos_h), var(:sin_t)))),
         set(:ahead_x, times(var(:sin_h), var(:cos_t))), set(:ahead_y, var(:sin_t)),
         set(:ahead_z, times(var(:cos_h), var(:cos_t)))]
      end

      # The faced part set to the heading the viewer has now, from its arrows: from the ahead arrow
      # where it lies further than +near+ along the floor (NEAR_UPRIGHT, READING_NEAR_UPRIGHT).
      def heading_now_statements(near = NEAR_UPRIGHT)
        flat = %i[ahead_x ahead_z].map { |part| Build.binop(:>, Build.absolute(var(part)), near) }
        told = Build.if_(Build.binop(:or, *flat), *@angles.find(var(:ahead_x), var(:ahead_z), part(:faced)))
        told.else = Build.else_(*@angles.find(Build.neg(var(:right_z)), var(:right_x), part(:faced)))
        [told]
      end

      # The heading a game reads (DSL::Viewer#heading), left in the faced part: the way the arrows
      # face now, from 0 up to 360, to the nearest HEADING_STEP. +heading_now+ is the routine
      # holding #heading_now_statements.
      def heading_read_statements(heading_now)
        nearest = Build.binop(:&, Build.binop(:+, var(:faced), HEADING_STEP / 2), -HEADING_STEP)
        [Build.call(heading_now),
         set(:faced, nearest),
         Build.if_(Build.binop(:<, var(:faced), 0), set(:faced, Build.binop(:+, var(:faced), WHOLE_TURN)))]
      end

      # The sine and cosine of the way round the viewer faces, left in sin_h and cos_h, for
      # DSL::Viewer#upright_facing. A viewer that is upright and not rolled has them in its right
      # arrow already, which costs a test. Any other works its heading out: rolled, or turned
      # while tipped, its right arrow is not level, and tipped past straight up its right arrow
      # would turn a standing picture's back to it.
      def upright_statements(heading_now)
        level = Build.binop(:and, Build.binop(:==, var(:right_y), 0), Build.binop(:>, var(:up_y), 0))
        upright = Build.if_(level, set(:sin_h, Build.neg(var(:right_z))), set(:cos_h, var(:right_x)))
        upright.else = Build.else_(Build.call(heading_now), *sine_and_cosine(var(:faced), :sin_h, :cos_h))
        [upright]
      end

      # The viewer turned to the spot in the spot parts, level. On the spot itself nothing is
      # changed; straight above or below it, the viewer keeps the way round it faces.
      # +face+ is the routine holding #facing_statements and +heading_now+ the one holding
      # #heading_now_statements.
      def look_statements(face, heading_now)
        round = Build.if_(flat_distance?(:dx, :dz), *@angles.find(var(:dx), var(:dz), part(:heading)),
                          *sine_and_cosine(var(:heading), :sin_h, :cos_h),
                          set(:across, along_heading(:dx, :dz)))
        round.else = Build.else_(set(:heading, var(:faced)), set(:across, 0))
        anywhere = Build.binop(:or, flat_distance?(:dx, :dz), Build.binop(:>=, Build.absolute(var(:dy)), NO_DISTANCE))
        [*offsets_to_spot,
         Build.if_(anywhere,
                   Build.call(heading_now),
                   round,
                   *@angles.find(var(:dy), var(:across), part(:tilt)),
                   Build.call(face))]
      end

      # One step round the spot in the spot parts by the circle_by part (degrees, a positive
      # number goes to the viewer's left), and the viewer turned to look at it.
      #
      # The angle, the distance out and the height are kept from the last time, and taken afresh
      # from where the viewer is only where the viewer or the spot is not as that time left it.
      def circle_statements(face, heading_now)
        stale = part(:circle_stale)
        kept = [*AXES.map { |axis| [axis, :"circle_last_#{axis}"] },
                *AXES.map { |axis| [:"spot_#{axis}", :"circle_spot_#{axis}"] }]
        [Build.set(stale, Build.binop(:-, 1, var(:circle_kept))),
         *kept.map { |now, last| Build.if_(Build.binop(:!=, var(now), var(last)), Build.set(stale, 1)) },
         Build.if_(Build.binop(:!=, Build.var_ref(stale), 0),
                   *offsets_from_spot,
                   Build.call(heading_now),
                   *heading_and_distance_statements(:circle_heading, :across),
                   Build.if_(Build.binop(:or, Build.binop(:==, var(:circle_kept), 0), Build.binop(:==, same_distance?, 0)),
                             set(:circle_across, var(:across))),
                   set(:circle_up, var(:dy)),
                   set(:circle_kept, 1)),
         set(:circle_heading, Build.binop(:%, Build.binop(:+, var(:circle_heading), var(:circle_by)), WHOLE_TURN)),
         *stand_statements(var(:circle_heading), var(:circle_across), var(:circle_up), :spot),
         *kept.map { |now, last| Build.copy(part(last), part(now)) },
         set(:heading, var(:circle_heading)),
         *@angles.find(Build.neg(var(:circle_up)), var(:circle_across), part(:tilt)),
         Build.call(face)]
      end

      # A glide asked for: to stand at the glide_want parts and look at the spot parts, over
      # glide_length frames. Asked again for the same, while it runs or once it has arrived and the
      # viewer is where it left it, nothing changes; asked for anything else, another length too,
      # it starts from where the viewer is now. A viewer that has the view already is not glided.
      #
      # ### How the path is found
      #
      # Each end is a heading round the spot, a distance out from it along the flat and a height
      # above it, and the glide moves each from its start to its end, so the viewer goes round the
      # spot and never through it. The viewer faces the spot from wherever it has got to, plus what
      # is left of the difference between the way it faced at the start and that: all of it at the
      # first frame, none at the last, so the picture does not jump.
      def glide_statements(heading_now)
        stale = part(:glide_stale)
        wants = [*AXES.map { |axis| [:"glide_want_#{axis}", :"glide_to_#{axis}"] },
                 *AXES.map { |axis| [:"spot_#{axis}", :"glide_spot_#{axis}"] },
                 %i[glide_length glide_asked_length]]
        [set(:glide_stale, Build.binop(:==, var(:glide_frames), 0)),
         *moved_statements(stale),
         *wants.map { |now, kept| Build.if_(Build.binop(:!=, var(now), var(kept)), Build.set(stale, 1)) },
         Build.if_(Build.binop(:!=, Build.var_ref(stale), 0),
                   *wants.map { |now, kept| Build.copy(part(kept), part(now)) },
                   *glide_start_statements(heading_now),
                   set(:glide_frames, Build.clamped(var(:glide_length), 1, Int32::MAX)),
                   set(:glide_frame, 0),
                   set(:glide_running, 1),
                   Build.if_(view_already_had?, set(:glide_running, 0)),
                   *watched_statements)]
      end

      # One frame of a glide that is running. It eases away and in (smoothstep), and stops where
      # the game moved the viewer itself. +look+ is the routine holding #look_statements, which the
      # last frame turns the viewer with.
      def glide_step_statements(face, look)
        frame = var(:glide_frame)
        square = times(var(:glide_share), var(:glide_share))
        arrive = [*AXES.map { |axis| Build.copy(part(axis), part(:"glide_to_#{axis}")) },
                  *AXES.map { |axis| Build.copy(part(:"spot_#{axis}"), part(:"glide_spot_#{axis}")) },
                  Build.call(look),
                  set(:glide_running, 0)]
        on_the_way = [set(:glide_share, Build.div_fix(frame, var(:glide_frames), 16)),
                      set(:glide_share, times(square, Build.binop(:-, 3 * ONE, Build.binop(:*, var(:glide_share), 2)))),
                      *glide_place_statements(face)]
        move = Build.if_(Build.binop(:>=, frame, var(:glide_frames)), *arrive)
        move.else = Build.else_(*on_the_way)
        step = Build.if_(Build.binop(:!=, var(:glide_stale), 0), set(:glide_running, 0), set(:glide_frames, 0))
        step.else = Build.else_(Build.add(part(:glide_frame), 1), move, *watched_statements)
        [Build.if_(Build.binop(:==, var(:glide_running), 1),
                   set(:glide_stale, 0),
                   *moved_statements(part(:glide_stale)),
                   step)]
      end

      private

      # Is the distance just read, in the across part, as near the one the circle keeps as it can
      # be read (READING_STEPS)?
      def same_distance?
        apart = Build.absolute(Build.binop(:-, var(:across), var(:circle_across)))
        error = Build.binop(:+, Build.shift_right(var(:circle_across), 15), READING_STEPS)
        Build.binop(:<=, apart, error)
      end

      # Where the viewer stands and faces glide_share of the way along.
      def glide_place_statements(face)
        along = ->(from, by) { Build.binop(:+, var(from), times(var(:glide_share), var(by))) }
        left = Build.binop(:-, ONE, var(:glide_share))
        [set(:faced, along.call(:glide_heading, :glide_turn)),
         set(:across, along.call(:glide_across, :glide_across_by)),
         set(:dy, along.call(:glide_up, :glide_up_by)),
         *stand_statements(var(:faced), var(:across), var(:dy), :glide_spot),
         set(:heading, Build.binop(:+, var(:faced), times(var(:glide_off_heading), left))),
         *@angles.find(Build.neg(var(:dy)), var(:across), part(:tilt)),
         set(:tilt, Build.clamped(Build.binop(:+, var(:tilt), times(var(:glide_off_tilt), left)), -QUARTER_TURN, QUARTER_TURN)),
         Build.call(face)]
      end

      # Does the viewer stand where the glide would end, level, and face as it would there? Asked
      # once #glide_start_statements has worked out how far off the facing is.
      def view_already_had?
        near = ->(off, slack) { Build.binop(:<=, Build.absolute(off), slack) }
        [*AXES.map { |axis| near.call(Build.binop(:-, var(axis), var(:"glide_want_#{axis}")), MOVED_SLACK) },
         near.call(var(:right_y), MOVED_SLACK),
         near.call(var(:glide_off_heading), SAME_FACING),
         near.call(var(:glide_off_tilt), SAME_FACING)].reduce { |all, one| Build.binop(:and, all, one) }
      end

      # The two ends of a glide worked out: where the viewer is now against the spot, the way it
      # faces against looking at the spot from there, and where it is to go.
      def glide_start_statements(heading_now)
        [*offsets_from_spot,
         Build.call(heading_now),
         # The way it faces now: its heading, and its tilt along that heading.
         *sine_and_cosine(var(:faced), :sin_h, :cos_h),
         *@angles.find(var(:ahead_y), along_heading(:ahead_x, :ahead_z), part(:glide_off_tilt)),
         *heading_and_distance_statements(:glide_heading, :glide_across),
         set(:glide_up, var(:dy)),
         *@angles.find(Build.neg(var(:dy)), var(:glide_across), part(:tilt)),
         set(:glide_off_tilt, Build.binop(:-, var(:glide_off_tilt), var(:tilt))),
         set(:glide_off_heading, turn_between(var(:faced), var(:glide_heading))),
         *AXES.map { |axis| set(:"d#{axis}", Build.binop(:-, var(:"glide_want_#{axis}"), var(:"spot_#{axis}"))) },
         *heading_and_distance_statements(:glide_turn, :across),
         set(:glide_across_by, Build.binop(:-, var(:across), var(:glide_across))),
         set(:glide_up_by, Build.binop(:-, var(:dy), var(:glide_up))),
         set(:glide_turn, turn_between(var(:glide_turn), var(:glide_heading))),
         Build.if_(Build.binop(:<=, var(:glide_turn), -OPPOSITE),
                   set(:glide_turn, Build.binop(:+, var(:glide_turn), WHOLE_TURN)))]
      end

      # The turn from heading +from+ to heading +to+, the short way: -180 up to 180 degrees.
      def turn_between(to, from)
        Build.binop(:-, Build.binop(:%, Build.binop(:+, Build.binop(:-, to, from), HALF_TURN), WHOLE_TURN), HALF_TURN)
      end

      # For the offsets in dx, dy, dz (a place seen from the spot), +heading+ set to the heading a
      # viewer there looks at the spot with, and +across+ to how far out it is along the flat. A
      # viewer straight above or below keeps the heading it has (the faced part).
      def heading_and_distance_statements(heading, across)
        round = Build.if_(flat_distance?(:dx, :dz),
                          *@angles.find(Build.neg(var(:dx)), Build.neg(var(:dz)), part(heading)),
                          *sine_and_cosine(var(heading), :sin_h, :cos_h),
                          *stretch_statements,
                          set(across, stretched(Build.neg(along_heading(:dx, :dz)))))
        round.else = Build.else_(set(heading, var(:faced)), set(across, 0))
        [round]
      end

      # The viewer stood +across+ out from the spot along the flat, +up+ above it, where it looks
      # at the spot with +heading+. +spot+ is the parts the spot is in (:spot or :glide_spot).
      def stand_statements(heading, across, up, spot)
        [*sine_and_cosine(heading, :sin_h, :cos_h),
         *stretch_statements,
         set(:reach, stretched(across)),
         set(:x, Build.binop(:-, var(:"#{spot}_x"), times(var(:reach), var(:sin_h)))),
         set(:y, Build.binop(:+, var(:"#{spot}_y"), up)),
         set(:z, Build.binop(:-, var(:"#{spot}_z"), times(var(:reach), var(:cos_h))))]
      end

      # dx, dy, dz set to the way from the viewer to the spot.
      def offsets_to_spot = AXES.map { |axis| set(:"d#{axis}", Build.binop(:-, var(:"spot_#{axis}"), var(axis))) }

      # dx, dy, dz set to the way from the spot to the viewer.
      def offsets_from_spot = AXES.map { |axis| set(:"d#{axis}", Build.binop(:-, var(axis), var(:"spot_#{axis}"))) }

      # Is there any distance along the flat in the parts +across+ and +ahead+?
      def flat_distance?(across, ahead)
        Build.binop(:or, Build.binop(:>=, Build.absolute(var(across)), NO_DISTANCE),
                    Build.binop(:>=, Build.absolute(var(ahead)), NO_DISTANCE))
      end

      # How far the parts +x+ and +z+ reach along the heading whose sine and cosine are in the
      # sin_h and cos_h parts.
      def along_heading(x, z) = Build.binop(:+, times(var(x), var(:sin_h)), times(var(z), var(:cos_h)))

      # +stale+ set to 1 where the game moved or turned the viewer since a glide last wrote it.
      def moved_statements(stale)
        WATCHED.map do |watched|
          apart = Build.absolute(Build.binop(:-, var(watched), var(:"glide_last_#{watched}")))
          Build.if_(Build.binop(:>, apart, MOVED_SLACK), Build.set(stale, 1))
        end
      end

      def watched_statements = WATCHED.map { |watched| Build.copy(part(:"glide_last_#{watched}"), part(watched)) }

      # The sine and cosine of +degrees+ (a value, any angle) put in the parts +sine+ and
      # +cosine+, from the table of sines.
      def sine_and_cosine(degrees, sine, cosine)
        [set(:angle, Build.binop(:%, degrees, WHOLE_TURN)),
         set(sine, @motion.sine_from_table(@sines, 0)),
         set(cosine, @motion.sine_from_table(@sines, 90))]
      end

      def times(one, other) = Build.mul_fix(one, other, 16)

      # What the sine and cosine in the sin_h and cos_h parts want stretching by to have length
      # one together, put in the stretch part. Read between two entries of the table, the pair is a
      # little short of it. One step of the usual way to a square root's reciprocal is enough, so
      # near it starts: (3 - its length squared) / 2. The part holds twice that, so halving it
      # loses no bit. The pair itself is left as it is, since what it is short by is less than one
      # of a number's last steps: the distance is stretched instead (#stretched).
      def stretch_statements
        squared = Build.binop(:+, times(var(:sin_h), var(:sin_h)), times(var(:cos_h), var(:cos_h)))
        [set(:stretch, Build.binop(:-, 3 * ONE, squared))]
      end

      # The distance +value+ stretched by the stretch part.
      def stretched(value) = Build.mul_fix(value, var(:stretch), 17)

      def part(name) = @variable.call(name)

      def var(name) = Build.var_ref(part(name))

      def set(name, value) = Build.set(part(name), value)
    end
  end
end
