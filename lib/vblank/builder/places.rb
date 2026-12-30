# frozen_string_literal: true

module VBlank
  class Builder
    # Places seen in 3D
    #
    # A place is a shape made of flat faces, such as a room, a mine or a crate. Declare it once
    # with `place`, name the spot it is seen from with `viewer`, and draw it as that spot sees it
    # with `draw_place`. The game does not draw anything face by face. `screen_spot` finds where
    # one point of a place lands on the screen, for a game made of rooms that looks through
    # doorways.
    #
    # ```ruby picture=still
    # VBlank.game "CRATE", consoles: %i[gba] do
    #   screen :bitmap, tear_free: true
    #   image(:boards, "#" => rgb(24, 12, 3),
    #                  "." => :orange) do
    #     edge = "########\n"
    #     edge + "#......#\n" * 6 + edge
    #   end
    #   # the picture's corners, clockwise
    #   whole = [[0, 0], [8, 0], [8, 8], [0, 8]]
    #   place :crate do
    #     a, b, c, d, e, f, g =
    #       [[-1, 1, -1], [1, 1, -1], [1, -1, -1],
    #        [-1, -1, -1], [-1, 1, 1], [1, 1, 1],
    #        [1, -1, 1]].map { |p| point(*p) }
    #     # the near side, the right, the top
    #     [[a, b, c, d], [b, f, g, c],
    #      [e, f, b, a]].each do |corners|
    #       face(*corners, picture: :boards,
    #                      on_picture: whole)
    #     end
    #   end
    #   # above and to the right, turned to look
    #   # down and left at the crate
    #   eye = viewer :eye, at: [2.0, 1.8, -3.0]
    #   eye.turn :left, by: 35
    #   eye.turn :down, by: 30
    #   game_loop do
    #     clear_screen rgb(3, 4, 7)
    #     draw_place :crate, seen_by: eye
    #   end
    # end
    # ```
    #
    # ```ruby
    # place :cube do
    #   a = point -1.0,  1.0, 1.0
    #   b = point  1.0,  1.0, 1.0
    #   c = point  1.0, -1.0, 1.0
    #   d = point -1.0, -1.0, 1.0
    #   face a, b, c, d, picture: :crate, on_picture: [[0, 0], [64, 0], [64, 64], [0, 64]]
    # end
    # eye = viewer :eye, at: [0.0, 0.0, -4.0]
    # game_loop { draw_place :cube, seen_by: eye }
    # ```
    #--
    # A concern of Builder, mixed in so these stay flat DSL verbs. The work of drawing is
    # statements every target runs (IR::PlaceDrawing), held in routines made once for each place
    # the game draws, the first time it draws it. Where one point lands (`screen_spot`) is one
    # more routine, made only for a game that asks.
    #++
    module Places
      # How near a point may be before a face is cut there, by default: a quarter of a whole.
      NEAR = 0.25  # :nodoc:

      # How wide an angle the view shows, in degrees across, by default.
      VIEW_ANGLE = 90  # :nodoc:

      # The settings `perspective:` takes. The default works the picture's place out exactly every
      # sixteen pixels across a row, or every eight where the face leans away steeply close by,
      # and steps straight between; :every_8_pixels works it out every eight, :every_pixel at each
      # pixel, and :none stretches the picture straight between a row's ends.
      PERSPECTIVES = IR::Nodes::FillFace::PERSPECTIVE_SPANS.keys.freeze  # :nodoc:
      PERSPECTIVE = IR::Nodes::FillFace::DEFAULT_PERSPECTIVE  # :nodoc:
      # What `perspective:` is where a line names none.
      PERSPECTIVE_NOT_GIVEN = Ractor.make_shareable(Object.new)  # :nodoc:

      # Declares a place made of flat faces, and returns it.
      #
      # The block declares its points and faces. Each face names its corner points, and either its
      # one color or the picture laid on it and where the corners are on that picture.
      #
      # ```ruby
      # place :cube do
      #   a = point -1.0,  1.0, 1.0
      #   b = point  1.0,  1.0, 1.0
      #   c = point  1.0, -1.0, 1.0
      #   d = point -1.0, -1.0, 1.0
      #   face a, b, c, d, picture: :crate, on_picture: [[0, 0], [64, 0], [64, 64], [0, 64]]
      # end
      # ```
      #
      # The block can also name whole shapes, `box`, `disc` and `ball` (Place#box, Place#disc,
      # Place#ball), which make their own points and faces and light them as they are made.
      #
      # ```ruby
      # place :piece do
      #   disc radius: 0.4, height: 0.16, color: :red
      # end
      # ```
      #
      # A place lit by a shading is drawn lit. Each face's corners give their light with
      # `face ..., light: [...]`, the place's point lights add to it as the game runs, and each
      # pixel is the colour the shading gives for the light it has reached.
      #
      # A place can also come from data, as a game reads a level from a file. Leave out the block,
      # and give `points`, each `[x, y, z]`, and `faces`, each a hash of what Place#face takes with
      # its points named by their number in `points`. A port reading a level from the player's copy
      # gives `points` and `faces` as slots of the data pack, and says how many faces are used with
      # `faces_used:`.
      #
      # ```ruby
      # place :mine, points: [[-1.0, 1.0, 2.0], ...], pictures: %i[rock moss],
      #              faces: [{ points: [0, 1, 2, 3], picture: 1, on_picture: [...], light: 0.5 }, ...]
      #
      # place :mine, points: pack[:points], faces: pack[:faces], faces_used: pack[:sizes].number(0),
      #              pictures: %i[rock moss]
      # ```
      #
      # * `name` - the place's name, as a symbol.
      # * `shading:` - the name of the shading the place is lit by, from `shading`.
      # * `points:` and `faces:` - the place from data.
      # * `pictures:` - pictures to list before any face names one, so that a face can name its
      #   picture by its number among them, as a level file numbers its pictures.
      # * `faces_used:` - for a place from the data pack, a number of the pack that says how many
      #   faces are used.
      #--
      # See DSL::Place and Builder::PackPlaces.
      #++
      def place(name, shading: nil, points: nil, faces: nil, pictures: [], faces_used: nil, &block)
        refuse_unfit_place_source!(name, block, points, faces)
        from_pack = pack_place_given?(points, faces, faces_used)
        refuse_unfit_name!("place", name)
        if (@places ||= {}).key?(name)
          raise ArgumentError, "There is already a place :#{name}. To fix this, give each place its own name."
        end
        refuse_unknown_shading!(name, shading)

        shape = DSL::Place.new(name, @images, shaded: !shading.nil?, light_steps: @console.light_steps,
                                              shape_light: shape_light(shaded: !shading.nil?)) do |color, made_by_light, shares, written: false|
          one_color_picture(color, made_by_light, shares, written: written)
        end
        shape.pictures(*pictures)
        if from_pack
          declare_place_from_pack(shape, points, faces, faces_used)
        else
          block ? shape.instance_exec(&block) : shape.declare_from_data(points, faces)
          refuse_empty_place!(shape)
          refuse_colored_sunlight!(shape) if shading
          declare_place_data(shape)
        end
        if shading
          shape.shading = shading
          shape.point_lights = list(IR::PlaceDrawing.name_of(name, :point_lights), capacity: shape.point_count,
                                                                                   full_of: 0.0)
        end
        @places[name] = shape
      end

      # Declares a shading, which says what each of the game's colours becomes at each level of
      # light.
      #
      # For each level, darkest first, `levels` has one number for each colour: the place in
      # `colors` of the colour it becomes at that level. A place lit by the shading draws each
      # pixel as the shading gives for the light the pixel has reached. A colour that is not in
      # `colors` stays as it is.
      #
      # ```ruby
      # shading :fade, colors: palette, levels: tables   # 32 levels, as a game's tables give them
      # place :mine, shading: :fade do ... end
      # ```
      #
      # A shading can come from the data pack, with `colors` as a slot of colours and `levels` as
      # a slot of bytes holding each level's places one after another, darkest first.
      #
      # ```ruby
      # shading :fade, colors: pack[:palette], levels: pack[:fades]
      # ```
      #
      # * `name` - the shading's name, as a symbol.
      # * `colors:` - the game's colours, as numbers `rgb` gives or as names.
      # * `levels:` - for each level, darkest first, a place in `colors` for each colour.
      #--
      # See Builder::PackPlaces.
      #++
      def shading(name, colors:, levels:)
        refuse_unfit_name!("shading", name)
        @shadings ||= {}
        raise ArgumentError, "There is already a shading :#{name}. To fix this, give each shading its own name." if @shadings.key?(name)
        return @shadings[name] = record(pack_shading(name, colors, levels)) if pack_shading_given?(name, colors, levels)

        values = colors.map { |color| Graphics::Color.resolve(color) }
        refuse_bad_levels!(name, values, levels)
        @shadings[name] = record(Build.shading(name, values, levels))
      end

      # Says where the light on a place's shapes comes from and what color it is.
      #
      # The shapes of a place (`box`, `disc` and `ball`) are lit by one light: a side that faces it
      # is bright and a side that faces away is dark. Without `sunlight` the light is white, from
      # above, a little to the near side and the left. Give the line once, before the first `place`.
      #
      # A white crate turning under a warm, low light, with blue where the light does not reach:
      #
      # ```ruby picture=loop frames=180
      # VBlank.game "SUN", consoles: %i[gba ps1] do
      #   screen :bitmap, tear_free: true
      #   sunlight from: [3, 1, -2],
      #            color: rgb(31, 26, 14),
      #            everywhere: rgb(6, 7, 18)
      #   place :crate do
      #     box size: 1.4, color: :white
      #   end
      #   eye = viewer :eye, at: [0.0, 1.6, -2.4]
      #   eye.look_at [0.0, 0.0, 0.0]
      #   spin = viewer :spin, at: [0.0, 0.0, 0.0]
      #   once_a_frame do
      #     spin.turn :left, by: 2
      #   end
      #   game_loop do
      #     clear_screen rgb(3, 4, 7)
      #     draw_place :crate, seen_by: eye,
      #                facing: spin.facing
      #   end
      # end
      # ```
      #
      # * `from:` - which way the light is from a shape, as three numbers: right, up and ahead. A
      #   negative ahead is the side you look from. Only the direction counts, so `[0, 2, 0]` and
      #   `[0, 1, 0]` are the same.
      # * `color:` - the color of a side that faces the light: white if you give none. The side
      #   shows the shape's color and the light's together, so a red box under a yellow light is
      #   red, and a white box is yellow.
      # * `everywhere:` - the color of a side that the light does not reach: a dark gray if you give
      #   none.
      #
      # In a place lit by a `shading`, the shading decides the colors, so `color:` and
      # `everywhere:` can only be grays there. They say how bright the brightest and the darkest
      # sides are.
      #--
      # See IR::ShapeLight.
      #++
      def sunlight(from: nil, color: nil, everywhere: nil)
        refuse_second_sunlight!
        refuse_late_sunlight!
        @sunlight = { from: (sunlight_way(from) unless from.nil?), color: sunlight_color(:color, color),
                      everywhere: sunlight_color(:everywhere, everywhere) }
      end

      # Makes far things fade into a color, the fog.
      #
      # A thing nearer to the viewer than `from:` shows its own color. A thing farther than `to:`
      # shows only the fog's color. Between the two, it fades into the fog, more the farther it
      # is. Give the line once, before the first `place`. To draw one thing with no fog, such as a
      # sun far away, give its `draw_place` line `fog: false`.
      #
      # Posts coming out of the fog as the viewer flies ahead:
      #
      # ```ruby picture=loop frames=120
      # VBlank.game "FOG", consoles: %i[gba] do
      #   screen :bitmap, tear_free: true
      #   fog from: 3.0, to: 14.0, color: :gray
      #   place :post do
      #     box size: [0.5, 2, 0.5], color: :orange
      #   end
      #   eye = viewer :eye, at: [0.0, 1.2, 0.0]
      #   flown = 0
      #   once_a_frame do
      #     eye.move :ahead, by: 0.125
      #     flown += 1
      #     # 24 steps go past one post, so
      #     # the viewer steps back one post
      #     if flown == 24
      #       eye.move :back, by: 3.0
      #       flown = 0
      #     end
      #   end
      #   game_loop do
      #     # the sky is the fog's color
      #     clear_screen :gray
      #     5.times do |post|
      #       ahead = 15.0 - post * 3.0
      #       draw_place :post, seen_by: eye,
      #                  at: [-1.5, 1.0, ahead]
      #       draw_place :post, seen_by: eye,
      #                  at: [1.5, 1.0, ahead]
      #     end
      #   end
      # end
      # ```
      #
      # * `from:` - the distance ahead of the viewer where fog starts, in the place's own units.
      # * `to:` - the distance where nothing shows but the fog. It is more than `from:`.
      # * `color:` - the color of the fog: black if you give none.
      #--
      # See IR::Fog for what is exact and what a console may round.
      #++
      def fog(from:, to:, color: :black)
        refuse_second_fog!
        refuse_late_fog!
        refuse_bad_fog_distances!(from, to)
        distances = [from, to].map { |distance| DSL::Fraction.scale(distance, DSL::Fraction::DEFAULT_BITS) }
        note_verb_written(:fog)
        @fog = Ractor.make_shareable([*distances, fog_color(color)])
      end

      # Declares the spot a place is seen from, and which way it faces, and returns it.
      #
      # ```ruby
      # eye = viewer :eye, at: [0.0, 0.0, -4.0]
      # ```
      #
      # Where a port's viewer starts is in the level it reads, so `at:` and `facing:` can each be
      # numbers of the data pack.
      #
      # ```ruby
      # eye = viewer :eye, at: pack[:start], facing: pack[:start_facing]
      # ```
      #
      # * `name` - the viewer's name, as a symbol.
      # * `at:` - where it stands, as `[x, y, z]`, or three numbers of the data pack.
      # * `facing:` - the viewer's three arrows, `right:`, `up:` and `ahead:`, each three numbers,
      #   or nine numbers of the data pack. Left out, it faces along the place's own arrows.
      #--
      # See DSL::Viewer and Builder::PackPlaces.
      #++
      def viewer(name, at:, facing: FACING_AS_DECLARED)
        refuse_unfit_name!("viewer", name)
        if (@viewers ||= {}).key?(name)
          raise ArgumentError, "There is already a viewer :#{name}. To fix this, give each viewer its own name."
        end

        seen = DSL::Viewer.new(self, name)
        from_pack = viewer_start_in_pack(name, at, facing)
        written = DSL::Viewer.starting_numbers(name, from_pack.at ? [0, 0, 0] : at, from_pack.facing ? FACING_AS_DECLARED : facing)
        written.zip(seen.variables).each { |number, variable| var(variable, number) }
        seen.scratch_variables.each { |variable| var(variable, 0) }
        emit_viewer_start_from_pack(seen, from_pack)
        add_viewer_to_part(seen)
        @viewers[name] = seen
      end

      # A routine a viewer's verb is made of, declared the first time one is needed. A hook for
      # DSL::Viewer, not a verb.
      def declare_viewer_routine(name, statements) = declare_place_routine(name, statements) # :nodoc:

      # A step of a viewer's taken once a frame from the first time it is asked for, such as a
      # glide's. A hook for DSL::Viewer, not a verb.
      def declare_viewer_frame_step(name, statements) # :nodoc:
        return if (@viewer_frame_steps ||= {}).key?(name)

        @viewer_frame_steps[name] = true
        once_a_frame(name) { statements.each { |statement| record_statement(statement) } }
      end

      # The way a viewer faces where the game gives none: along the place's own arrows.
      FACING_AS_DECLARED = Ractor.make_shareable({ right: [1, 0, 0], up: [0, 1, 0], ahead: [0, 0, 1] })  # :nodoc:

      # Draws a place as a viewer sees it, on the screen or inside the area that an `inside` holds
      # drawing to.
      #
      # A face is cut where it comes nearer than `near` wholes to the viewer. A face seen from
      # behind is not drawn unless `both_sides` is true.
      #
      # ```ruby
      # draw_place :cube, seen_by: eye
      # ```
      #
      # A game that knows what it can see draws only that. `faces:` is an Array of face numbers,
      # which Place#face gives back: one the game fills as it runs, or one it never changes, such
      # as the faces of one room. They are drawn in its order, a later face over an earlier one.
      # `window:` is the rectangle they are held to, four numbers the game works out: left, top,
      # right and bottom, with the right and bottom just past the last pixel drawn. A game made of
      # rooms finds the rooms seen through each doorway with `screen_spot`, and draws each with its
      # own faces and window, far rooms first.
      #
      # A shape drawn where the game puts it, such as a robot flying in a room, gives `at:` and
      # `facing:`. Each drawing stands it afresh, so one shape is drawn as many times a pass as the
      # game likes.
      #
      # A crate turning round. The light stays where it is, so each side brightens and darkens as
      # it comes round:
      #
      # ```ruby picture=loop frames=180
      # VBlank.game "TURN", consoles: %i[gba ps1] do
      #   screen :bitmap, tear_free: true
      #   place :crate do
      #     box size: 1.4, color: :orange
      #   end
      #   eye = viewer :eye, at: [0.0, 1.6, -2.4]
      #   eye.look_at [0.0, 0.0, 0.0]
      #   # a viewer of its own, only to hold which
      #   # way the crate faces
      #   spin = viewer :spin, at: [0.0, 0.0, 0.0]
      #   once_a_frame do
      #     spin.turn :left, by: 2
      #   end
      #   game_loop do
      #     clear_screen rgb(3, 4, 7)
      #     draw_place :crate, seen_by: eye,
      #                facing: spin.facing
      #   end
      # end
      # ```
      #
      # Shapes drawn at a spot or turned, one after another, are drawn farthest first, so a near
      # one covers a far one in whatever order the game draws them. A run of them ends at the next
      # line that paints anything else, and at the end of the pass, and each is drawn as it stood on
      # its own line. Shapes near enough to reach into each other are sorted face by face. A face
      # lying flat on an earlier face of its shape, such as an eye on a head, goes where that face
      # goes. A shape apart from every other, and a place drawn where it was declared, are drawn in
      # the order of their faces.
      #
      # A board of checkers, turning. The game draws the pieces row by row, and from every side the
      # near ones still cover the far ones:
      #
      # ```ruby picture=loop frames=180
      # VBlank.game "ROWS", consoles: %i[gba ps1] do
      #   screen :bitmap, tear_free: true
      #   place :board do
      #     box size: [6.4, 0.3, 6.4],
      #         at: [0.0, -0.15, 0.0],
      #         color: rgb(26, 21, 13)
      #     # the dark squares, flat on its top
      #     64.times do |square|
      #       across = square % 8
      #       ahead = square / 8
      #       next if (across + ahead).odd?
      #
      #       x = across * 0.8 - 3.2
      #       z = ahead * 0.8 - 3.2
      #       face point(x, 0.0, z + 0.8),
      #            point(x + 0.8, 0.0, z + 0.8),
      #            point(x + 0.8, 0.0, z),
      #            point(x, 0.0, z),
      #            color: rgb(9, 6, 5)
      #     end
      #   end
      #   place :red do
      #     disc radius: 0.32, height: 0.4,
      #          sides: 8, color: :red
      #   end
      #   place :white do
      #     disc radius: 0.32, height: 0.4,
      #          sides: 8, color: :white
      #   end
      #   eye = viewer :eye, at: [0.0, 1.8, -6.4]
      #   once_a_frame do
      #     eye.orbit :left, around: [0, -1.5, 0],
      #               by: 2
      #   end
      #   game_loop do
      #     clear_screen rgb(3, 4, 7)
      #     # no `at:`, so it is drawn where written
      #     draw_place :board, seen_by: eye
      #     12.times do |n|
      #       row = n / 4
      #       across = (n % 4) * 2 + row % 2
      #       x = across * 0.8 - 2.8
      #       z = row * 0.8 - 2.8
      #       draw_place :red, seen_by: eye,
      #                  at: [x, 0.0, z]
      #       draw_place :white, seen_by: eye,
      #                  at: [-x, 0.0, -z]
      #     end
      #   end
      # end
      # ```
      #
      # * `name` - the place's name.
      # * `seen_by:` - the viewer.
      # * `perspective:` - how a picture is laid across a face that leans away. The default works
      #   the picture's place out exactly every sixteen pixels across a row, or every eight where
      #   the face leans away steeply close by, and steps straight between. `:every_8_pixels` works
      #   it out every eight, `:every_pixel` at each pixel, and `:none` stretches the picture
      #   straight between a row's ends. Old games drew the near rooms of a place in perspective and
      #   the far ones with `:none`, with a `draw_place` for each. A place with no shading whose
      #   pictures are each one pixel, as faces in one color are, is drawn `:none` when no
      #   `perspective:` is given.
      # * `near:` - how near a point may be, in wholes. The default is a quarter of a whole.
      # * `view_angle:` - how wide the view is, in degrees across. The default is 90.
      # * `both_sides:` - `true` to draw a face seen from behind too.
      # * `faces:` - an Array of the face numbers to draw, in order. All of them when not given.
      # * `window:` - four numbers or values, the edges the faces are held to.
      # * `lit:` - `true` (the default) draws the place lit: by its shading where it has one, and a
      #   `box`, `disc` or `ball` turned with `facing:` by the way its sides face now. `false` draws
      #   a place with a shading with no light, and lets the light of a turned shape turn with it.
      #   Either costs less.
      # * `at:` - where the shape's own middle stands now, as `[x, y, z]`.
      # * `facing:` - which way the shape's own arrows point, as `viewer` takes them. `bot.facing`
      #   hands a viewer's over.
      # * `sorted:` - `false` to draw a shape given `at:` or `facing:` where the game writes it,
      #   not sorted with the shapes drawn before and after it. It also saves the sorting, where the
      #   game knows the order itself.
      def draw_place(name, seen_by:, perspective: PERSPECTIVE_NOT_GIVEN, near: NEAR, view_angle: VIEW_ANGLE, both_sides: false,
                     faces: nil, window: nil, lit: true, at: nil, facing: nil, sorted: nil, fog: true)
        DSL::Condition.refuse_as_option!(:draw_place, :both_sides, both_sides)
        DSL::Condition.refuse_as_option!(:draw_place, :lit, lit)
        DSL::Condition.refuse_as_option!(:draw_place, :sorted, sorted)
        DSL::Condition.refuse_as_option!(:draw_place, :fog, fog)
        refuse_unknown_fog_setting!(fog)
        shape = known_place(name, "draw_place")
        refuse_see_through_in_fog!(shape, fog)
        refuse_unknown_viewer!(name, seen_by)
        perspective = default_perspective(shape) if PERSPECTIVE_NOT_GIVEN.equal?(perspective)
        refuse_unknown_perspective!(perspective)
        faces = fixed_faces_list(faces) if fixed_face_numbers?(faces)
        refuse_bad_faces!(name, faces)
        window_nodes = window && window_edges(name, window)
        refuse_bad_near!(near)
        refuse_bad_view_angle!(view_angle)
        refuse_place_on_plain_screen!(name)
        stance = make_stance("draw_place", name, at, facing)
        refuse_pack_place_moved!("draw_place", shape) if stance
        refuse_bad_sorted!(name, sorted, stance)

        # A turned shape's light changes as it turns, so it is drawn from a copy of the place.
        relit = relit_shape(shape) if lit && stance&.turned?
        shape = relit || shape
        drawing = place_drawing(shape)
        place_draw_routines(drawing)
        view = place_view(DSL::Fraction.scale(near, DSL::Fraction::DEFAULT_BITS), view_angle, both_sides, perspective,
                          lit: lit && !shape.shading.nil?, fogged: (fog != false if @fog))
        drawn = faces ? drawing.listed_statements(faces.name) : [Build.call(drawing.routine)]
        drawn = [*place_clip(drawing, view, window_nodes), *[relit && light_call(relit)].compact, drawing.count_statement,
                 *drawn]
        drawn = place_in_view_test(drawing, shape, drawn) if stance
        line = record(Build.draw_place(shape.name, seen_by.name, *place_handover(drawing, seen_by, view, stance), *drawn,
                                       perspective: perspective, near: view.near, view_angle: view_angle,
                                       both_sides: both_sides == true, faces: faces&.name, window: window_nodes,
                                       **place_request(shape, view, stance)))
        note_sorted_line(line, PlaceRuns::SortedLine.new(shape: shape, drawing: drawing, view: view, viewer: seen_by)) if stance && sorted != false
        line
      end

      # Finds where a point of a place lands on the screen as a viewer sees it, worked out as the
      # game runs.
      #
      # It is worked out exactly as `draw_place` works out a face's corner, with the same `near`
      # and `view_angle`, and the same `inside` area. A game uses it to find the rectangle a doorway
      # covers, to draw the room beyond it held to that with `draw_place ..., window:`.
      #
      # ```ruby
      # corner = screen_spot :rooms, door_top_left, seen_by: eye
      # left = corner.x if corner.x < left
      # ```
      #
      # Each `screen_spot` line keeps its answers in variables of its own. A shape drawn where the
      # game puts it (`draw_place ..., at:, facing:`) is asked about with the same `at:` and
      # `facing:`.
      #
      # * `name` - the place's name.
      # * `point` - a point's number, which Place#point gave back.
      # * `seen_by:` - the viewer.
      # * `near:` and `view_angle:` - the same as for `draw_place`.
      # * `at:` and `facing:` - the same as for `draw_place`.
      #
      # Returns the spot, which answers ScreenSpot#x and ScreenSpot#y.
      def screen_spot(name, point, seen_by:, near: NEAR, view_angle: VIEW_ANGLE, at: nil, facing: nil)
        shape = known_place(name, "screen_spot")
        refuse_unknown_viewer!(name, seen_by)
        refuse_unknown_spot_point!(shape, point)
        refuse_bad_near!(near)
        refuse_bad_view_angle!(view_angle)
        stance = make_stance("screen_spot", name, at, facing)
        refuse_pack_place_moved!("screen_spot", shape) if stance

        drawing = place_drawing(shape)
        place_spot_routine(drawing)
        # A question shares its points with the drawings, so it is asked in no more perspective
        # than the place is drawn with.
        spot_perspective = default_perspective(shape) == :none ? :none : drawing.spot_perspective
        view = place_view(DSL::Fraction.scale(near, DSL::Fraction::DEFAULT_BITS), view_angle, false, spot_perspective,
                          fogged: (false if @fog))
        @screen_spots = (@screen_spots || 0) + 1
        answers = DSL::ScreenSpot::ANSWERS.to_h do |part|
          variable = IR::PlaceDrawing.name_of(name, :"spot#{@screen_spots}_#{part}")
          ensure_var(variable)
          [part, variable]
        end
        record(Build.set(drawing.spot_point_var, DSL::Value.node_for(point)))
        place_handover(drawing, seen_by, view, stance).each { |statement| record(statement) }
        record(Build.call(drawing.spot_routine))
        answers.each { |part, variable| record(Build.copy(variable, drawing.spot_answer_var(part))) }
        DSL::ScreenSpot.new(answers.transform_values { |variable| value_handle_for(variable) })
      end

      # Points a slot of a place at another picture from now on.
      #
      # Every face that starts with the slot's picture shows the new picture instead, from the
      # next drawing, until the slot is pointed again. A door slides through its frames, and a wall
      # of lava runs. A slot keeps how far along the place's pictures it is from its own, so
      # pointing it back is the same as never pointing it.
      #
      # ```ruby
      # place :hall do
      #   pictures :door0, :door1, :door2   # numbered in a row, the frames no face starts with among them
      #   face ..., picture: :door0, ...
      # end
      # change_picture :hall, slot: :door0, to: :door2                                # by name
      # change_picture :hall, slot: :door0, to: frame + hall.picture_number(:door0)   # worked out
      # ```
      #
      # * `name` - the place's name.
      # * `slot:` - the slot, named for the picture it starts with or by that picture's number.
      # * `to:` - a picture the place lists, by name or number, or a whole number the game works
      #   out: the number of one of the place's pictures. A worked-out number that is not one is
      #   passed over and the slot keeps what it shows.
      def change_picture(name, slot:, to:)
        shape = known_place(name, "change_picture")
        slot_number = shape.slot_number(slot)
        slots = IR::PlaceDrawing.name_of(name, :slots)
        to = DSL::Value.whole(to)
        if to.is_a?(DSL::Value)
          chosen = IR::PlaceDrawing.name_of(name, :chosen_picture)
          ensure_var(chosen)
          picture = Build.var_ref(chosen)
          listed = Build.binop(:and, Build.binop(:>=, picture, 0), Build.binop(:<, picture, shape.listed_pictures.length))
          record(Build.set(chosen, DSL::Value.node_for(to)))
          record(Build.if_(listed, Build.list_set(slots, slot_number, Build.binop(:-, picture, slot_number))))
        else
          record(Build.list_set(slots, slot_number, shape.picture_number(to) - slot_number))
        end
      end

      private

      def known_place(name, verb)
        (@places || {})[name] or
          raise ArgumentError, "#{verb} needs a place. There is no place :#{name}. To fix this, declare it " \
                               "with `place :#{name} do ... end` first."
      end

      def refuse_bad_faces!(name, faces)
        return if faces.nil? || (faces.is_a?(DSL::List) && faces.fraction_bits.nil?)

        raise ArgumentError, "draw_place :#{name} was given faces: #{faces.inspect}. faces: needs an Array of face " \
                             "numbers, one or more. To fix this, put the numbers that `face` gives in an Array, " \
                             "and give faces: that Array."
      end

      # Is +faces+ an Array of numbers that the game never changes? One it changes comes here as
      # a DSL::List.
      def fixed_face_numbers?(faces) = faces.instance_of?(Array) && !faces.empty? && faces.all?(Integer)

      # The list an Array of face numbers that never changes is drawn from, such as the faces of
      # one room: made before the game starts, one for each set of numbers. Its name starts with
      # an underscore, so no save record has to keep it.
      def fixed_faces_list(numbers)
        @fixed_faces_lists ||= {}
        @fixed_faces_lists[numbers] ||= begin
          name = Messages::MadeNames.make(:fixed_faces, number: @fixed_faces_lists.size)
          at_boot(Build.list_new(name, numbers.size))
          numbers.each { |number| at_boot(Build.list_push(name, Build.int(number))) }
          DSL::List.new(self, name)
        end
      end

      # The window's four edges as values, refused unless they are four whole numbers.
      def window_edges(name, window)
        unless window.is_a?(Array) && window.length == 4
          raise ArgumentError, "draw_place :#{name} was given window: #{window.inspect}. window: needs four numbers: " \
                               "left, top, right and bottom. To fix this, give `window: [left, top, right, bottom]`."
        end

        window.map do |edge|
          edge = DSL::Value.whole(edge)
          unless edge.is_a?(Integer) || edge.is_a?(DSL::Value)
            raise ArgumentError, "draw_place :#{name} was given a window edge #{edge.inspect}. Each edge of a window " \
                                 "is a whole number of pixels. To fix this, give a whole number, or a variable " \
                                 "that holds one."
          end

          DSL::Value.node_for(edge)
        end
      end

      def refuse_bad_sorted!(name, sorted, stance)
        unless [nil, true, false].include?(sorted)
          raise ArgumentError, "draw_place :#{name} was given sorted: #{sorted.inspect}. To fix this, give true or false."
        end
        return unless sorted == true && stance.nil?

        raise ArgumentError, "draw_place :#{name} was given sorted: true, but no at: or facing:. Only a shape drawn " \
                             "at a spot or turned is sorted with the others. To fix this, give at: [0, 0, 0] too."
      end

      def refuse_unknown_spot_point!(shape, point)
        return if point.is_a?(DSL::Value) && !point.fraction?
        return if point.is_a?(Integer) && point.between?(0, shape.point_count - 1)

        raise ArgumentError, "screen_spot :#{shape.name} was given the point #{point.inspect}. The place has no " \
                             "point #{point.inspect}. To fix this, give a number that `point` gave in this place."
      end

      # A place's and a viewer's own variables are named after it, then two underscores, so its
      # name cannot hold two underscores in a row or end in one (Messages::MadeNames::POOL_NAME).
      def refuse_unfit_name!(what, name)
        return if name.is_a?(Symbol) && Messages::MadeNames::POOL_NAME.match?(name.to_s)

        raise ArgumentError, "#{what} #{name.inspect} has a name that cannot be used. A #{what}'s name is a " \
                             "symbol with no two underscores in a row, and it does not end in an underscore. " \
                             "To fix this, give a name like :#{what == 'place' ? 'cave' : 'eye'}."
      end

      def refuse_empty_place!(shape)
        return unless shape.faces.empty?

        raise ArgumentError, "place :#{shape.name} has no faces. To fix this, add a face with `face`, or give " \
                             "faces: one face or more."
      end

      # A place is declared by a block or from points: and faces:, one way and not both.
      def refuse_unfit_place_source!(name, block, points, faces)
        data = !points.nil? || !faces.nil?
        if block && data
          raise ArgumentError, "place :#{name} was given both a block and data (points: or faces:). To fix this, " \
                               "declare the place one way: with a block, or with points: and faces:."
        end
        return if block || (!points.nil? && !faces.nil?)

        unless data
          raise ArgumentError, "place :#{name} needs a block that declares its points and faces, or points: and " \
                               "faces:. To fix this, give one of them."
        end
        given, missing = points.nil? ? %w[faces: points:] : %w[points: faces:]
        raise ArgumentError, "place :#{name} was given #{given} and no #{missing}. A place from data needs both " \
                             "points: and faces:. To fix this, give #{missing} too."
      end

      def refuse_unknown_viewer!(name, seen_by)
        return if seen_by.is_a?(DSL::Viewer)

        raise ArgumentError, "draw_place :#{name} needs seen_by: a viewer, and was given #{seen_by.inspect}. To " \
                             "fix this, make one with `eye = viewer :eye, at: [0.0, 0.0, -4.0]` and give seen_by: eye."
      end

      def refuse_unknown_shading!(name, shading)
        return if shading.nil? || (@shadings || {}).key?(shading)

        raise ArgumentError, "place :#{name} is lit by shading: #{shading.inspect}, and there is no such shading. To " \
                             "fix this, declare it with `shading :#{shading}, colors: [...], levels: [...]` first."
      end

      # The light on a place's shapes: the `sunlight` line's, or the one of a game with none. A
      # place a shading lights takes only how bright it is.
      def shape_light(shaded:) = IR::ShapeLight.light(**(@sunlight || {}), shaded: shaded)

      def refuse_second_sunlight!
        return unless @sunlight

        raise ArgumentError, "There is already a `sunlight`. A game has one light. To fix this, give `sunlight` one " \
                             "time, with all its settings."
      end

      def refuse_late_sunlight!
        first = (@places || {}).keys.first or return

        raise ArgumentError, "`sunlight` comes after place :#{first}. A place is lit when it is declared. To fix " \
                             "this, move the `sunlight` line before the first `place`."
      end

      def sunlight_way(from)
        if from.is_a?(Array) && from.any?(DSL::Value)
          raise ArgumentError, "sunlight from: has a number that the game works out. The light stays where it is put. " \
                               "To fix this, give numbers, as in `from: [3, 4, -2]`."
        end
        unless from.is_a?(Array) && from.length == 3 && from.all? { |part| part.is_a?(Numeric) && part.real? && part.to_f.finite? }
          raise ArgumentError, "sunlight from: #{from.inspect} must be three numbers: right, up and ahead. To fix " \
                               "this, write it as in `from: [3, 4, -2]`."
        end
        if from.all?(&:zero?)
          raise ArgumentError, "sunlight from: #{from.inspect} points nowhere. To fix this, give which way the light " \
                               "is: right, up and ahead, as in `from: [3, 4, -2]`."
        end
        from.map(&:to_f)
      end

      # The 15-bit number of the color given for +setting+ of `sunlight`, or nil for none.
      def sunlight_color(setting, color)
        return if color.nil?

        if color.is_a?(DSL::Value)
          raise ArgumentError, "sunlight #{setting}: has a color that the game works out. The light does not change " \
                               "as the game plays. To fix this, give a color name or a number that rgb gives."
        end
        color = color.to_sym if color.is_a?(String) && Graphics::Color::PRESETS.key?(color.to_sym)
        begin
          Graphics::Color.resolve(color)
        rescue ArgumentError
          raise ArgumentError, "sunlight #{setting}: #{color.inspect} is not a color. To fix this, give a color name " \
                               "such as :yellow, a hex string such as \"#FFCC88\" or a number that rgb gives."
        end
      end

      # A shading decides the colors of its place, so a light with a color of its own cannot reach
      # the shapes there.
      def refuse_colored_sunlight!(shape)
        return if shape.shape_faces.empty? || (@sunlight || {}).values_at(:color, :everywhere).all? { IR::ShapeLight.gray?(_1) }

        raise ArgumentError, "place :#{shape.name} has a shading, and `sunlight` has a color that is not a gray. A " \
                             "shading decides the colors of its place, so there the light can only be brighter or " \
                             "darker. To fix this, give `sunlight` a gray such as rgb(20, 20, 20), or give the " \
                             "shapes of this place `lit: false`."
      end

      # The most `to:` of a fog can be, in wholes: past the farthest a point can be from a viewer.
      FARTHEST_FOG = 16_000 # :nodoc:

      # The least distance between `from:` and `to:`, so that the fog has steps between them.
      LEAST_FOG_SPAN = 0.01 # :nodoc:

      def refuse_second_fog!
        return unless @fog

        raise ArgumentError, "There is already a `fog`. A game has one fog. To fix this, give `fog` one time, with " \
                             "all its settings."
      end

      def refuse_late_fog!
        first = (@places || {}).keys.first or return

        raise ArgumentError, "`fog` comes after place :#{first}. To fix this, move the `fog` line before the first " \
                             "`place`."
      end

      def refuse_bad_fog_distances!(from, to)
        { from: from, to: to }.each do |setting, distance|
          if distance.is_a?(DSL::Value)
            raise ArgumentError, "fog #{setting}: has a number that the game works out. The fog does not change as " \
                                 "the game plays. To fix this, give a number, as in `fog from: 6.0, to: 18.0`."
          end
          next if distance.is_a?(Numeric) && distance.real? && distance.to_f.finite? && distance.between?(0, FARTHEST_FOG)

          raise ArgumentError, "fog #{setting}: #{distance.inspect} must be a distance from 0 to #{FARTHEST_FOG}. To " \
                               "fix this, write it as in `fog from: 6.0, to: 18.0`."
        end
        return if to - from >= LEAST_FOG_SPAN

        raise ArgumentError, "fog to: #{to.inspect} is not farther than from: #{from.inspect}. Fog starts at `from:` " \
                             "and is full at `to:`. To fix this, give a `to:` farther than `from:`, as in " \
                             "`fog from: 6.0, to: 18.0`."
      end

      def fog_color(color)
        if color.is_a?(DSL::Value)
          raise ArgumentError, "fog color: has a color that the game works out. The fog does not change as the game " \
                               "plays. To fix this, give a color name or a number that rgb gives."
        end
        color = color.to_sym if color.is_a?(String) && Graphics::Color::PRESETS.key?(color.to_sym)
        begin
          Graphics::Color.resolve(color)
        rescue ArgumentError
          raise ArgumentError, "fog color: #{color.inspect} is not a color. To fix this, give a color name such as " \
                               ":gray, a hex string such as \"#8899AA\" or a number that rgb gives."
        end
      end

      def refuse_bad_levels!(name, colors, levels)
        fits = levels.is_a?(Array) && !levels.empty? &&
               levels.all? { |level| level.is_a?(Array) && level.length == colors.length && level.all? { |place| place.is_a?(Integer) && place.between?(0, colors.length - 1) } }
        return if fits

        raise ArgumentError, "shading :#{name} has levels: that do not fit its #{colors.length} colours. Each level is a " \
                             "list of #{colors.length} numbers, each the place of a colour in colors:. To fix this, give " \
                             "one or more such lists, darkest first."
      end

      # The `perspective:` of a drawing that names none. A place with no shading whose pictures are
      # each one pixel has nothing to bend, and is drawn straight: a face in perspective can leave
      # dots of the background along its edges on the PlayStation. A shading gives the corners
      # light, which does bend, so such a place keeps its perspective. A place from the data pack
      # is not asked.
      def default_perspective(shape)
        plain = !shape.from_pack? && shape.shading.nil? &&
                shape.drawn_pictures.all? { |picture| @images.fetch(picture) == [1, 1] }
        plain ? :none : PERSPECTIVE
      end

      def refuse_unknown_perspective!(perspective)
        return if PERSPECTIVES.include?(perspective)

        raise ArgumentError, "draw_place was given perspective: #{perspective.inspect}. The settings are " \
                             "#{PERSPECTIVES.map(&:inspect).join(', ')}. To fix this, use one of them."
      end

      def refuse_unknown_fog_setting!(fog)
        return if true.equal?(fog) || false.equal?(fog)

        raise ArgumentError, "draw_place was given fog: #{fog.inspect}. The settings are `fog: true` and " \
                             "`fog: false`. To fix this, use one of them."
      end

      def refuse_see_through_in_fog!(shape, fog)
        return unless fog != false && @fog && shape.see_through?

        raise ArgumentError, "place :#{shape.name} has a see-through face, and this line draws it into " \
                             "fog. This build does not fade a see-through face into fog yet. To fix this, " \
                             "give that `draw_place` line `fog: false`, or remove `transparency:`, " \
                             "`shows:` and `shows_behind:` from the face."
      end

      def refuse_bad_near!(near)
        return if near.is_a?(Numeric) && near.positive? && near <= 16

        raise ArgumentError, "draw_place was given near: #{near.inspect}. The near limit is a distance more than 0 " \
                             "and not more than 16. To fix this, give a number like 0.25."
      end

      def refuse_bad_view_angle!(degrees)
        return if degrees.is_a?(Integer) && degrees.between?(10, 170)

        raise ArgumentError, "draw_place was given view_angle: #{degrees.inspect}. The view angle is a whole " \
                             "number of degrees from 10 to 170. To fix this, give a number like 90."
      end

      def refuse_place_on_plain_screen!(name)
        return if @screen_mode == :bitmap && @tear_free

        raise ArgumentError, "draw_place :#{name} is on a screen that is not `screen :bitmap, tear_free: true`. A " \
                             "place is drawn over a whole frame. On a screen with one page the player sees each " \
                             "frame drawn. To fix this, write `screen :bitmap, tear_free: true` first."
      end

      # The picture of one pixel that a face in +color+ (15 bits) shows, made the first time a
      # face asks for the color, and shared by every face of that color in the game. Each build
      # that draws a place draws it as it draws any picture. A color the light of a shape made
      # has pictures named apart, for a refusal to say where it came from, and so does a color
      # that is see-through by +shares+ (IR::SeeThrough, nil for a solid one).
      # +written+ where a face of the game's asks for the picture, not a copy of a place turned as
      # it is drawn: a see-through one notes the line, which a console that cannot mix its amounts
      # names.
      def one_color_picture(color, made_by_light, shares, written: false)
        name = one_color_picture_name(color, made_by_light, shares)
        pin_declarations { declare_one_color_picture(name, color, shares) } unless @images.key?(name)
        note_see_through_line(name) if shares && written
        name
      end

      def note_see_through_line(name)
        picture = @see_through_pictures.fetch(name)
        picture.see_through_lines = picture.see_through_lines.to_a | [caller_source_location]
      end

      def one_color_picture_name(color, made_by_light, shares)
        return Messages::MadeNames.make(made_by_light ? :lit_shape_color : :color_face, color: color) unless shares

        kind = made_by_light ? :mixed_lit_shape_color : :mixed_color_face
        Messages::MadeNames.make(kind, color: color, near: shares.first, far: shares.last)
      end

      def declare_one_color_picture(name, color, shares)
        image(name, width: 1, height: 1, data: [color])
        return unless shares

        picture = @container_stack.last.children.reverse.find { |node| node.kind == :bitmap && node.name == name }
        picture.shares = shares
        (@see_through_pictures ||= {})[name] = picture
      end

      # The place's points and faces as tables, and the slots its faces show their pictures
      # through as a list. A slot holds how far along the place's pictures its picture is from
      # the slot's own, so a list full of nought shows each slot its own picture: that is what
      # the list is declared holding, wherever the place is declared and whatever puts the
      # game's state back as declared (`start_over`).
      def declare_place_data(shape)
        table(IR::PlaceDrawing.name_of(shape.name, :points), shape.points_table, width: :word, signed: true)
        table(IR::PlaceDrawing.name_of(shape.name, :faces), shape.faces_table, width: :word, signed: true)
        declare_place_lists(shape)
      end

      # The lists a place's drawing works in, wherever its points and faces come from.
      def declare_place_lists(shape)
        list(IR::PlaceDrawing.name_of(shape.name, :slots), capacity: shape.slot_count, full_of: 0)
        list(IR::PlaceDrawing.name_of(shape.name, :corners),
             capacity: IR::Nodes::FillFace::MOST_CORNERS * IR::Nodes::FillFace::CORNER_NUMBERS, full_of: 0)
        list(IR::PlaceDrawing.name_of(shape.name, :seen), capacity: shape.point_count * IR::PlaceDrawing::SEEN_STRIDE,
                                                          full_of: 0)
        list(IR::PlaceDrawing.name_of(shape.name, :codes), capacity: shape.point_count, full_of: 0)
      end

      # Takes the fog out of the faces of a place that every `draw_place` line draws with
      # `fog: false`, so that the screen keeps no shades of its colors. Its routines are made at
      # the first line, when the later ones are not known yet.
      def finalize_unfogged_places
        return unless @fog_drawings

        lines = @program.walk.select { |node| node.kind == :draw_place && node.fog }
        fogged = lines.to_set(&:place)
        routines = @fog_drawings.reject { |drawing| fogged.include?(drawing.place) }.to_set(&:face_routine)
        @program.walk.select { |node| node.kind == :func && routines.include?(node.name) }.each do |routine|
          routine.walk { |node| node.fog = nil if node.kind == :fill_face }
        end
      end

      # The drawing of +shape+, its variables declared the first time the game draws it or asks
      # where one of its points lands. With +keep+, the routine its faces are handed to instead of
      # being filled, and with +held+, the lists read in place of its slots and lights
      # (IR::PlaceDrawing).
      def place_drawing(shape, keep: nil, held: nil)
        drawing = IR::PlaceDrawing.new(shape.name, faces: shape.face_count, points: shape.point_count,
                                                   pictures: shape.drawn_pictures, shading: shape.shading,
                                                   point_lights: shape.point_lights&.name,
                                                   corners_in_a_loop: !@console.code_cache_bytes.nil?,
                                                   outcode_test: !@console.face_fill_skips_outside_window,
                                                   fill_by_row_middles: @console.face_fill_by_row_middles,
                                                   faces_used: shape.faces_used_table,
                                                   numbers_held: shape.from_pack?, keep: keep, held: held, fog: @fog)
        (@fog_drawings ||= []) << drawing if @fog
        @place_variables ||= {}
        @place_variables[shape.name] ||= drawing.variables.each { |variable| ensure_var(variable) }
        drawing
      end

      # The routines that draw the place, declared the first time the game draws it.
      def place_draw_routines(drawing)
        declare_place_routine(drawing.routine, drawing.statements)
        declare_place_routine(drawing.face_routine, drawing.face_statements)
        declare_place_routine(drawing.point_routine, drawing.point_statements)
        declare_place_routine(drawing.corner_routine, drawing.corner_statements)
        declare_place_routine(drawing.count_routine, drawing.drawing_count_statements)
      end

      # +drawn+, the statements drawing a shape at a spot, held behind the test of whether any of
      # the shape can show (IR::PlaceDrawing, a shape wholly out of view is passed over whole), whose
      # routine is declared the first time the game draws the shape at a spot.
      def place_in_view_test(drawing, shape, drawn)
        unless @place_routines&.key?(drawing.in_view_routine)
          drawing.in_view_variables.each { |variable| ensure_var(variable) }
          declare_place_routine(drawing.in_view_routine, drawing.in_view_statements(IR::PlaceDrawing::Reach.around(shape.points)))
        end
        [Build.call(drawing.in_view_routine), Build.if_(Build.var_ref(drawing.in_view_var), *drawn)]
      end

      # The routine that works out where one point lands, declared the first time a game asks, so
      # a game that never asks carries none of it, and a game that only asks carries nothing that
      # draws.
      # It turns its point as a drawing does, so it brings the point routine and the count with it.
      def place_spot_routine(drawing)
        declare_place_routine(drawing.spot_routine, drawing.spot_statements)
        declare_place_routine(drawing.point_routine, drawing.point_statements)
        declare_place_routine(drawing.count_routine, drawing.drawing_count_statements)
      end

      def declare_place_routine(name, statements)
        @place_routines ||= {}
        return if @place_routines.key?(name)

        @place_routines[name] = true
        declare_func(name) { statements.each { |statement| record(statement) } }
      end

      # The rectangle faces are held to: the view's own, or the game's window held inside it; and
      # the lines a face lying wholly past one of its edges is told by (IR::PlaceDrawing::OUTCODE_EDGES).
      def place_clip(drawing, view, window)
        view_edges = [view.left, view.top, view.right, view.bottom]
        held = IR::PlaceDrawing::CLIP_EDGES.each_with_index.to_h do |edge, k|
          if window
            low, high = k.even? ? [view.left, view.right] : [view.top, view.bottom]
            [edge, Build.clamped(window[k], low, high)]
          else
            [edge, Build.int(view_edges[k])]
          end
        end
        held.map { |edge, node| Build.set(drawing.clip_var(edge), node) } + drawing.outside_line_statements(held)
      end

      # The view the place is drawn into.
      def place_view(near, view_angle, both_sides, perspective = :none, lit: false, fogged: nil)
        IR::PlaceDrawing::View.over(*view_area, degrees: view_angle, near: near, both_sides: both_sides,
                                                perspective: perspective, lit: lit, fogged: fogged)
      end

      # The `inside` area drawing is held to, or the screen, as [left, top, width, height].
      def view_area = @inside_area || [0, 0, screen_width, screen_height]

      # What a drawing's statements are worked out from besides what the line itself gives
      # (IR::Nodes::DrawPlace): the area of the view, the place's pictures, shading and lights, and
      # where the shape stands. The stance's values are copies, as the statements hold the ones
      # given.
      def place_request(shape, view, stance)
        { area: view_area.dup, lit: view.lit == 1, fog: (@fog.dup if view.fogged == 1), at: stance&.spot&.map(&:copy),
          facing: stance&.arrows&.map { |arrow| arrow.map(&:copy) },
          pictures: shape.drawn_pictures, shading: shape.shading, point_lights: shape.point_lights&.name,
          faces_used: shape.faces_used_table, one_pixel_slots_from: shape.one_pixel_slots_from }
      end

      # What the routine is told before it draws: where the viewer is and which way it faces, and
      # the view. For a shape standing where the game puts it (+stance+, from #make_stance), the
      # viewer handed over is then moved into the shape's own arrows
      # (IR::PlaceDrawing#stance_handover_statements).
      #
      # The viewer and the view are handed over by a routine of the place's own for each viewer and view
      # the game draws or asks with, which writes only what differs from what the last handover left
      # (IR::PlaceDrawing, handed over unchanged): one call where each `draw_place` and `screen_spot` line
      # would otherwise copy every number of the viewer and the view.
      def place_handover(drawing, seen_by, view, stance = nil)
        if stance&.turned?
          declare_place_routine(drawing.stance_routine, drawing.stance_statements)
          stance.parts.each { |part, _| ensure_var(drawing.stance_var(part)) }
        end
        [Build.call(place_handover_routine(drawing, seen_by, view)), *(stance ? drawing.stance_handover_statements(stance) : [])]
      end

      # The routine handing +seen_by+ and +view+ over to +drawing+, declared the first time they are handed
      # over together. Each view the place is handed is numbered from 1, so the 0 its variable starts at
      # is none.
      def place_handover_routine(drawing, seen_by, view)
        @place_handovers ||= Hash.new { |all, place| all[place] = {} }
        @place_views ||= Hash.new { |all, place| all[place] = {} }
        routines = @place_handovers[drawing.routine]
        views = @place_views[drawing.routine]
        routines.fetch([seen_by.name, view]) do
          number = views[view] ||= views.length + 1
          name = drawing.handover_routine(routines.length + 1)
          declare_place_routine(name, drawing.viewer_handover_statements(seen_by.variables) +
                                      drawing.view_handover_statements(view, number))
          routines[[seen_by.name, view]] = name
        end
      end

      # The IR::PlaceDrawing::Stance +at+ and +facing+ give, each number a fraction node, or nil for
      # a shape drawn where it was declared. Refused in plain words unless +at+ is three numbers or
      # values within the place's reach and +facing+ three arrows of three, written ones square
      # and of length one.
      def make_stance(verb, name, at, facing)
        return nil if at.nil? && facing.nil?

        spot = at.nil? ? [0, 0, 0] : at
        refuse_bad_stance_spot!(verb, name, spot)
        refuse_bad_facing!(verb, name, facing) if facing
        fraction = ->(number) { DSL::Viewer.fraction_node(number, "#{verb} :#{name}") }
        arrows = facing&.values_at(*IR::PlaceDrawing::ARROWS)&.map { |arrow| arrow.map(&fraction) }
        IR::PlaceDrawing::Stance.new(spot: spot.map(&fraction), arrows: arrows)
      end

      # What an `at:` or a `facing:` was given, as a refusal quotes it: each number the game keeps
      # by its name, and nothing as Ruby inspects it, which for the library's own objects is pages
      # of their insides.
      def stance_words(given)
        case given
        when Hash then "{#{given.map { |key, held| "#{key}: #{stance_words(held)}" }.join(', ')}}"
        when Array then "[#{given.map { |held| stance_words(held) }.join(', ')}]"
        when Numeric, Symbol, String, nil, true, false then given.inspect
        when DSL::Value then Messages::PlainWords.short_words_for(given)
        when DSL::Viewer then "a viewer"
        else "something that is not a number"
        end
      end

      # A number or a value the game works out, as a stance takes.
      def stance_number?(number) = number.is_a?(Numeric) || number.is_a?(DSL::Value)

      def three_stance_numbers?(three) = three.is_a?(Array) && three.length == 3 && three.all? { |n| stance_number?(n) }

      def refuse_bad_stance_spot!(verb, name, spot)
        unless three_stance_numbers?(spot)
          raise ArgumentError, "#{verb} :#{name} was given at: #{stance_words(spot)}. at: needs three numbers: across, up " \
                               "and ahead. To fix this, give `at: [x, y, z]`, with numbers or values the game works out."
        end
        return if spot.all? { |n| n.is_a?(DSL::Value) || n.abs <= DSL::Place::FURTHEST }

        raise ArgumentError, "#{verb} :#{name} was given at: #{stance_words(spot)}. Each number of at: is from " \
                             "-#{DSL::Place::FURTHEST} to #{DSL::Place::FURTHEST}. To fix this, give numbers in that range."
      end

      def refuse_bad_facing!(verb, name, facing)
        arrows = facing.is_a?(Hash) && facing.keys.sort == IR::PlaceDrawing::ARROWS.sort &&
                 facing.values_at(*IR::PlaceDrawing::ARROWS)
        unfit = arrows && IR::PlaceDrawing::ARROWS.find { |arrow| !three_stance_numbers?(facing[arrow]) }
        if !arrows || unfit
          # One arrow of the three is quoted by itself: the others can be long, and say nothing.
          given = unfit ? "#{unfit}: #{stance_words(facing[unfit])} in its facing:" : "facing: #{stance_words(facing)}"
          raise ArgumentError, "#{verb} :#{name} was given #{given}. facing: needs three arrows: " \
                               "right:, up: and ahead:, each three numbers. To fix this, give arrows like " \
                               "`facing: { right: [1, 0, 0], up: [0, 1, 0], ahead: [0, 0, 1] }`, or `facing: bot.facing`."
        end
        # The arrows written as numbers are checked, whatever the others are.
        reason = DSL::Viewer.unfit_arrows_reason(arrows.select { |arrow| arrow.all?(Numeric) })
        return unless reason

        raise ArgumentError, "#{verb} :#{name} was given a facing: that cannot be: #{reason}. Each arrow has a " \
                             "length of one, and each is square to the other two. To fix this, give arrows like " \
                             "right: [1, 0, 0], up: [0, 1, 0], ahead: [0, 0, 1]."
      end
    end
  end
end
