# frozen_string_literal: true

module VBlank
  module DSL
    # Places made of flat faces
    #
    # A place is a shape in space made of flat faces, drawn as a viewer sees it. `place` hands one
    # back, and `draw_place` draws it.
    #
    # ```ruby
    # place :cube do
    #   a = point -1.0, -1.0, 1.0
    #   # more points
    #   face a, b, c, d, picture: :crate, on_picture: [[0, 0], [64, 0], [64, 64], [0, 64]]
    # end
    # draw_place :cube, seen_by: eye
    # ```
    #
    # A place's block can also name a whole shape, `box`, `disc` or `ball`, which makes the points
    # and faces itself.
    #
    # ```ruby
    # place :piece do
    #   disc radius: 0.4, height: 0.16, color: :red
    # end
    # ```
    #
    # A place is points and faces. A point is a spot in space, three numbers: across (x, to the
    # right), up (y) and ahead (z). A face is a flat side joining three or four of the points in
    # order, with a picture on it or in one color (`color:`). A face's corners set where on its
    # picture each of its points falls (`on_picture:`, in the picture's own pixels, across then
    # down). The picture repeats past its edges like wallpaper, so a corner may fall at 200 on a
    # picture 64 pixels wide, or at -70.
    #
    # The block runs while the game is built, and the place's shape never changes as the game
    # runs. Which picture each face shows can change: each picture the place lists has a slot
    # named after it, and `change_picture` points a slot at another of the place's pictures. Every
    # face that starts with that picture then shows the other.
    class Place
      include FaceSeeThrough

      # The most a point's number can be either way, and the viewer's: half of what a fraction
      # holds, so a point is never further from the viewer than a fraction holds, along any
      # arrow (see IR::PlaceDrawing, "why nothing overflows").
      FURTHEST = IR::PlaceDrawing::FURTHEST # :nodoc:

      # The most a corner can fall past the picture's corner, in picture pixels, either way.
      FURTHEST_ON_PICTURE = 8_191 # :nodoc:

      # The keys a face takes when the place is declared from data (#declare_from_data), and the
      # ones it cannot do without.
      FACE_KEYS = %i[points picture on_picture light color transparency shows shows_behind].freeze # :nodoc:
      PICTURE_FACE_KEYS = %i[picture on_picture].freeze # :nodoc:

      # The middle of the place, where a shape goes if the game gives no at:.
      MIDDLE = [0, 0, 0].freeze # :nodoc:

      # What each of a point's numbers, and each of a corner's on its picture, is called in a refusal.
      POINT_AXES = %w[x y z].freeze # :nodoc:
      PICTURE_AXES = %w[across down].freeze # :nodoc:

      # How a refusal names a point or a face of the block form; a place from data names each by
      # its number in its list instead (#declare_from_data).
      POINT_LABEL = "a point" # :nodoc:
      FACE_LABEL = "a face" # :nodoc:

      # The most of a value's inspect a refusal shows.
      INSPECT_LENGTH = 60 # :nodoc:

      # A whole fraction of sixteen bits, to give a light already worked out as one.
      ONE_AS_FRACTION = (1 << Fraction::DEFAULT_BITS).to_f # :nodoc:

      # +name+ is the place's name, +images+ each declared picture's [width, height] by name,
      # +shaded+ whether a shading lights the place, +light_steps+ how many steps a shape's
      # color is darkened in where none does, and +shape_light+ the light on its shapes
      # (IR::ShapeLight::Light). The block gives the name of the picture of one pixel a face in one
      # color shows, for a color.
      def initialize(name, images, light_steps:, shape_light: IR::ShapeLight::PLAIN_LIGHT, shaded: false, &one_color_picture)
        @name = name
        @images = images
        @shaded = shaded
        @light_steps = light_steps
        @shape_light = shape_light
        @one_color_picture = one_color_picture
        @points = []
        @faces = []
        @listed_pictures = []
        @color_pictures = []
        @shape_faces = {}
        @point_label = POINT_LABEL
        @face_label = FACE_LABEL
      end

      # The place's name, as given to `place`.
      attr_reader :name

      # The light on the place's shapes.
      attr_reader :shape_light # :nodoc:

      # Each point, [x, y, z] as fractions with sixteen bits.
      attr_reader :points # :nodoc:

      # Each face, its picture's name and its corners, each [point, u, v, light] (each a fraction
      # with sixteen bits), four of them: a face of three gives its last corner twice.
      attr_reader :faces # :nodoc:

      # Every picture the game can name in this place, by number: the picture each of those slots
      # shows to start with.
      attr_reader :listed_pictures # :nodoc:

      # Every picture the place draws with, by slot: the ones the game can name, then the one-pixel
      # picture of each color a face has. A color's slot comes after them, so a face in one color
      # changes no picture's number.
      def drawn_pictures = @listed_pictures + @color_pictures # :nodoc:

      # The pictures of one pixel its faces in one color show.
      attr_reader :color_pictures # :nodoc:

      # How many slots its faces show pictures through.
      def slot_count = drawn_pictures.length # :nodoc:

      # A face the light of a shape is on: its color (nil for a face with a picture), the way the
      # light reads it looking, one for the whole face where nothing shades the place, and one for
      # each corner where a shading does (IR::ShapeLight), and the shares it is see-through by
      # (FaceSeeThrough), nil for a solid one.
      ShapeFace = Data.define(:color, :ways, :shares) # :nodoc:

      # Whether any face of the place is see-through.
      def see_through? = @see_through == true # :nodoc:

      # The faces the light of a shape is on, each a ShapeFace by the face's number.
      attr_reader :shape_faces # :nodoc:

      # The copy of the place that a turned, lit drawing draws (RelitPlace), or nil for a place
      # no light of a shape is on.
      def relit # :nodoc:
        return if from_pack? || @shape_faces.empty?

        RelitPlace.new(self, light_steps: @light_steps, &@one_color_picture)
      end

      # The name the game gave the place.
      def written_name = @name # :nodoc:

      # The slot from which every slot shows only pictures of one pixel, where the build knows
      # that (RelitPlace).
      def one_pixel_slots_from = nil # :nodoc:

      # The shading the place is lit by (`place :mine, shading: :fade`), or nil.
      attr_accessor :shading # :nodoc:

      # The light the game adds to each point as it runs, for a place lit by a shading.
      #
      # It is a List of fractions, one for each point by its number, all 0 at the start: a lamp
      # that flickers, a flash, a light the viewer carries. A corner's light is its face's
      # `light:` and its point's light here added together, held from 0 to 1. A place with no
      # shading has none.
      #
      # ```ruby
      # place :hall, shading: :lamplight do
      #   # points and faces
      # end
      # hall.point_lights[lamp] = flicker
      # ```
      attr_accessor :point_lights

      # Adds a spot to the place, and returns its number for `face` to name.
      #
      # ```ruby
      # a = point -1.0, -1.0, 1.0
      # ```
      #
      # * `x`, `y`, `z` - across, up and ahead: numbers from -8191 to 8191.
      def point(x, y, z)
        coordinates = [x, y, z].zip(POINT_AXES).map { |number, axis| point_number(number, axis) }
        @points << coordinates
        @points.length - 1
      end

      # Adds a flat side joining three or four points, in one color or with a picture on it, and
      # returns its number.
      #
      # The points go in order round the face. A face has `color:`, or `picture:` and
      # `on_picture:`. With a picture, each point's corner falls on it where `on_picture:` sets,
      # in the same order. A place drawn with a shading blends the corners' light across the face.
      #
      # ```ruby
      # face a, b, c, d, color: :red
      # face a, b, c, d, picture: :crate, on_picture: [[0, 0], [64, 0], [64, 64], [0, 64]]
      # face a, b, c, picture: 2, on_picture: [[0, 0], [32, 0], [0, 32]], light: [1.0, 0.5, 0.5]
      # ```
      #
      # * `points` - three or four point numbers, from #point.
      # * `color:` - the face's one color: a name, a hex string or a number `rgb` gives.
      # * `picture:` - a declared picture's name, or the number of one the place lists already (see
      #   #pictures), as a level file numbers its pictures. A name may be a String, as a file read
      #   with JSON gives one. Each side of the picture is 1, 2, 4, 8, 16, 32, 64, 128 or 256 pixels.
      # * `on_picture:` - one `[across, down]` for each point.
      # * `light:` - how lit each corner is, from 0 (dark) to 1 (as bright as the shading goes):
      #   one number for each point, or one for them all.
      # * `transparency:` - how much of what is behind shows through a face in one color, from 0
      #   (solid) to 100. See-through faces are on the PlayStation only so far.
      # * `shows:` and `shows_behind:` - in place of `transparency:`, how much of the face shows
      #   and how much of what is behind it, each from 0 to 100. Past 100 together, the mix is
      #   brighter than either.
      def face(*points, picture: nil, on_picture: nil, color: nil, light: 1.0, transparency: nil, shows: nil,
               shows_behind: nil)
        refuse_wrong_point_count!(points)
        points.each { |point| refuse_unknown_point!(point) }
        refuse_unfit_face_look!(picture, on_picture, color)
        shares = face_shares(transparency, shows, shows_behind)
        return add_color_face(points, color, light, shares: shares) unless color.nil?

        refuse_see_through_picture!(shares)

        picture = listed_picture_named(picture) if picture.is_a?(Integer)
        picture = picture.to_sym if picture.is_a?(String)
        refuse_unknown_picture!(picture)
        refuse_mismatched_corners!(points, on_picture)
        add_face(picture, points, on_picture, light).tap { list_picture(picture) }
      end

      # Adds a box: six flat sides, its middle at `at:`.
      #
      # ```ruby
      # box size: [8.0, 0.25, 8.0], at: [0.0, -0.125, 0.0], color: :white   # a board, its top at 0
      # box size: 1.0, picture: :crate                                      # a cube
      # ```
      #
      # A crate on a slab, with the viewer going round it:
      #
      # ```ruby picture=loop frames=240
      # VBlank.game "BOX", consoles: %i[gba ps1] do
      #   screen :bitmap, tear_free: true
      #   image :crate, "o" => rgb(13, 7, 3),
      #                 "+" => rgb(24, 16, 8) do
      #     <<~WOOD
      #       oooooooo
      #       o++++++o
      #       oooooooo
      #       o++++++o
      #       o++++++o
      #       oooooooo
      #       o++++++o
      #       oooooooo
      #     WOOD
      #   end
      #   place :yard do
      #     # a slab, its top at height 0
      #     box size: [2.4, 0.3, 2.4],
      #         at: [0.0, -0.15, 0.0],
      #         color: rgb(20, 22, 24)
      #     # a crate standing on it
      #     box size: 1.2, at: [0.0, 0.6, 0.0],
      #         picture: :crate
      #   end
      #   middle = [0.0, 0.2, 0.0]
      #   eye = viewer :eye, at: [2.0, 1.9, -2.0]
      #   eye.look_at middle
      #   once_a_frame do
      #     eye.orbit :left, around: middle, by: 1.5
      #   end
      #   game_loop do
      #     clear_screen rgb(3, 4, 7)
      #     draw_place :yard, seen_by: eye
      #   end
      # end
      # ```
      #
      # * `size:` - how far it is across, up and ahead, as `[across, up, ahead]`, or one number for
      #   a cube.
      # * `at:` - where the middle of the box is, `[x, y, z]`.
      # * `color:` - its one color, as #face takes it.
      # * `picture:` - in place of a color, a picture each side shows whole, stretched to the side.
      # * `lit:` - false to show every side in its color as given.
      # * `transparency:`, `shows:`, `shows_behind:` - make a box in one color see-through, as
      #   #face takes them. Its near sides and its far sides do not show through each other.
      #
      # A shape is lit from above, a little to the left and in front, so its top is its color as
      # given and its other sides are darker. In a place with a shading, that is the light of each
      # corner, as `face ..., light:` gives it, and the shading says what each color becomes. In a
      # place with none, each face's color is darkened when the place is made, and a picture is
      # shown as it is. The light stays where it is: a shape drawn turned (`draw_place ...,
      # facing:`) is lit by the way its sides face now.
      #
      # Returns the numbers of its faces, which `draw_place ..., faces:` takes to draw them alone.
      def box(size:, at: MIDDLE, color: nil, picture: nil, lit: true, transparency: nil, shows: nil, shows_behind: nil)
        sizes = size.is_a?(Numeric) ? [size] * 3 : size
        refuse_unfit_box_size!(size, sizes)
        refuse_unfit_shape_spot!("box", at)
        refuse_no_shape_look!("box", color, picture)
        refuse_two_shape_looks!("box", color, picture)
        refuse_unfit_shape_lit!("box", lit)
        add_shape("box", Shapes.box(sizes, at), color: color, picture: picture, lit: lit) do
          face_shares(transparency, shows, shows_behind)
        end
      end

      # Adds a disc: a flat round piece standing on its bottom, a pillar where it is tall.
      #
      # ```ruby
      # disc radius: 0.4, height: 0.16, color: :red
      # disc radius: 0.4, height: 0.3, picture: :crown, color: :red   # a king: the crown on top
      # ```
      #
      # A checkers piece hops to the next square and back, beside a king:
      #
      # ```ruby picture=loop frames=120
      # VBlank.game "KING", consoles: %i[gba ps1] do
      #   screen :bitmap, tear_free: true
      #   image :crown, "r" => :red,
      #                 "y" => :yellow do
      #     <<~CROWN
      #       rrrrrrrr
      #       rrrrrrrr
      #       ryryyryr
      #       ryyyyyyr
      #       ryyyyyyr
      #       ryyyyyyr
      #       rrrrrrrr
      #       rrrrrrrr
      #     CROWN
      #   end
      #   place :board do
      #     box size: [3.0, 0.2, 2.0],
      #         at: [0.0, -0.1, 0.0],
      #         color: rgb(25, 20, 13)
      #     # three dark squares on it
      #     3.times do |n|
      #       box size: [1.0, 0.02, 1.0],
      #           at: [n - 1.0, 0.0, n % 2 - 0.5],
      #           color: rgb(8, 5, 4)
      #     end
      #   end
      #   place :piece do
      #     disc radius: 0.4, height: 0.16,
      #          color: :red
      #   end
      #   place :king do
      #     # taller, with a crown on its top
      #     disc radius: 0.4, height: 0.32,
      #          picture: :crown, color: :red
      #   end
      #   eye = viewer :eye, at: [0.0, 2.2, -1.9]
      #   eye.look_at [0.0, 0.0, 0.0]
      #   frame = 0
      #   once_a_frame { frame = (frame + 1) % 120 }
      #   game_loop do
      #     # half a second to hop, half to rest
      #     hop = [frame % 60, 30].min / 30.0
      #     up = hop * (1 - hop) * 2
      #     hop = 1 - hop if frame >= 60
      #     clear_screen rgb(3, 4, 7)
      #     draw_place :board, seen_by: eye
      #     draw_place :piece, seen_by: eye,
      #                at: [hop - 1, up, hop - 0.5]
      #     draw_place :king, seen_by: eye,
      #                at: [1.0, 0.0, -0.5]
      #   end
      # end
      # ```
      #
      # * `radius:` - from its middle out to its edge.
      # * `height:` - how tall it is. 0 makes a flat round face, seen from above only.
      # * `at:` - where the middle of its bottom is, `[x, y, z]`, so a disc at height 0 stands on
      #   the ground.
      # * `sides:` - how many flat sides go round it, from 3 to 64.
      # * `color:` - its color, as #face takes it.
      # * `picture:` - a picture on its top and bottom, the whole of it over the circle's square,
      #   seen from above with ahead up. With `color:` too, the side is that color; without, the
      #   picture goes round the side as well.
      # * `lit:` - false to leave it unlit, as #box takes it.
      # * `transparency:`, `shows:`, `shows_behind:` - make a disc in one color see-through, as
      #   #face takes them.
      #
      # Returns the numbers of its faces.
      def disc(radius:, height:, at: MIDDLE, sides: Shapes::SIDES, color: nil, picture: nil, lit: true,
               transparency: nil, shows: nil, shows_behind: nil)
        refuse_unfit_shape_length!("disc", :radius, radius)
        refuse_unfit_disc_height!(height)
        refuse_unfit_shape_sides!("disc", sides)
        refuse_unfit_shape_spot!("disc", at)
        refuse_no_shape_look!("disc", color, picture)
        refuse_unfit_shape_lit!("disc", lit)
        add_shape("disc", Shapes.disc(radius, height, sides, at), color: color, picture: picture, lit: lit) do
          face_shares(transparency, shows, shows_behind)
        end
      end

      # Adds a ball, its middle at `at:`.
      #
      # ```ruby
      # ball radius: 0.5, color: :blue
      # ```
      #
      # A bouncing ball. The shading blends the light smoothly over it, so that it looks round:
      #
      # ```ruby picture=loop frames=60
      # VBlank.game "BALL", consoles: %i[gba ps1] do
      #   screen :bitmap, tear_free: true
      #   # 32 blues, from dark to light: at light
      #   # level n, the ball's color is blue n
      #   blues = Array.new(32) do |n|
      #     rgb(n / 3, n * 2 / 3, n)
      #   end
      #   shading :smooth, colors: blues,
      #           levels: Array.new(32) { |n|
      #             [n] * 32
      #           }
      #   place :ball, shading: :smooth do
      #     ball radius: 0.5, sides: 16,
      #          color: blues.last
      #   end
      #   place :floor do
      #     box size: [2.4, 0.2, 2.4],
      #         at: [0.0, -0.1, 0.0],
      #         color: rgb(25, 20, 13)
      #   end
      #   eye = viewer :eye, at: [0.0, 1.8, -2.4]
      #   eye.look_at [0.0, 0.6, 0.0]
      #   frame = 0
      #   once_a_frame { frame = (frame + 1) % 60 }
      #   game_loop do
      #     # up and down again in a second
      #     time = frame / 60.0
      #     height = time * (1 - time) * 4
      #     clear_screen rgb(3, 4, 7)
      #     draw_place :floor, seen_by: eye
      #     draw_place :ball, seen_by: eye,
      #                at: [0.0, height + 0.5, 0.0]
      #   end
      # end
      # ```
      #
      # * `radius:` - from its middle out to its surface.
      # * `at:` - where its middle is, `[x, y, z]`.
      # * `sides:` - how many flat sides go round it, from 3 to 64. It has half as many from its
      #   bottom to its top.
      # * `color:` - its color, as #face takes it.
      # * `lit:` - false to leave it unlit, as #box takes it.
      # * `transparency:`, `shows:`, `shows_behind:` - make it see-through, as #face takes them.
      #
      # Returns the numbers of its faces.
      def ball(radius:, at: MIDDLE, sides: Shapes::SIDES, color: nil, picture: nil, lit: true, transparency: nil,
               shows: nil, shows_behind: nil)
        refuse_unfit_shape_length!("ball", :radius, radius)
        refuse_unfit_shape_sides!("ball", sides)
        refuse_unfit_shape_spot!("ball", at)
        refuse_ball_picture!(picture)
        refuse_no_ball_color!(color)
        refuse_unfit_shape_lit!("ball", lit)
        add_shape("ball", Shapes.ball(radius, sides, at), color: color, picture: nil, lit: lit) do
          face_shares(transparency, shows, shows_behind)
        end
      end

      # A color from red, green and blue amounts from 0 to 31 each, as `rgb` makes one in the rest
      # of the game, for a face's `color:` written in the place's block.
      def rgb(r, g, b)
        Graphics::Color.rgb(*[r, g, b].map { |amount| DSL::Value.whole(amount) })
      end

      # The same from amounts from 0 to 255 each, as `rgb8` makes one.
      def rgb8(r, g, b)
        Graphics::Color.rgb8(*[r, g, b].map { |amount| DSL::Value.whole(amount) })
      end

      # Lists pictures the place can show that no face starts with.
      #
      # These are the frames a door slides through, or a wall's animation, for `change_picture`
      # to point a slot at as the game runs. Each is given a number after the pictures listed
      # before it, and has a slot of its own. A name may be a String, as a file read with JSON
      # gives one.
      #
      # ```ruby
      # place :hall do
      #   pictures :door_half, :door_open
      #   # points and faces
      # end
      # ```
      def pictures(*names)
        names.map { |picture| picture.is_a?(String) ? picture.to_sym : picture }.each do |picture|
          refuse_unknown_picture!(picture)
          list_picture(picture)
        end
      end

      # The number of a picture among the pictures the place lists, in the order it lists them.
      #
      # It is what `change_picture ..., to:` takes as a number the game works out, and a picture's
      # slot has the same number. A picture the place does not list is a friendly error.
      #
      # ```ruby
      # change_picture :hall, slot: :door0, to: frame + hall.picture_number(:door0)
      # ```
      def picture_number(picture)
        return picture if listed_number?(picture)

        refuse_place_without_named_pictures!
        if picture.is_a?(Integer)
          raise ArgumentError, "place :#{@name} has no picture #{picture}. It lists #{@listed_pictures.length} " \
                               "pictures, numbered from 0. To fix this, give a number from 0 to " \
                               "#{@listed_pictures.length - 1}, or a picture's name."
        end

        @listed_pictures.index(picture) or
          raise ArgumentError, "place :#{@name} does not list the picture #{picture.inspect}. To fix this, name it " \
                               "in a face, or with `pictures #{picture.inspect}` in the place."
      end

      # The number of slot +slot+ (the name of the picture it starts with, or its number). Raises a
      # friendly error for a slot the place does not have.
      def slot_number(slot) # :nodoc:
        return slot if listed_number?(slot)
        return @listed_pictures.index(slot) if @listed_pictures.include?(slot)

        refuse_place_without_named_pictures!
        raise ArgumentError, "place :#{@name} has no slot #{slot.inspect}. Each slot has the name of a picture that " \
                             "the place lists: #{@listed_pictures.map(&:inspect).join(', ')}. To fix this, give one " \
                             "of those names, or its number from 0 to #{@listed_pictures.length - 1}."
      end

      # The place from data, as a game reads a level from a file: +points+ is each point's [x, y, z],
      # and +faces+ each face as a Hash of what `face` takes, its points by their number in
      # +points+: { points: [0, 1, 2, 3], picture: :rock, on_picture: [...], light: 0.5 }. Each is
      # declared through #point and #face, so the place is the one those calls make, checked the
      # same way; a refusal names the point or face by its number in its list.
      #
      # While it runs, the label a refusal names the point or face by is that one's number in its
      # list ("face 12 (in faces:)") rather than the block form's "a face".
      def declare_from_data(points, faces) # :nodoc:
        refuse_non_array!("points", points, "each [x, y, z]")
        refuse_non_array!("faces", faces, "each a hash like { points: [0, 1, 2], picture: :wall, on_picture: [...] }")
        points.each_with_index do |spot, k|
          @point_label = "point #{k} (in points:)"
          refuse_unfit_spot!(spot)
          point(*spot)
        end
        faces.each_with_index do |shown, k|
          @face_label = "face #{k} (in faces:)"
          refuse_unfit_face_data!(shown)
          face(*shown[:points], **shown.except(:points))
        end
      ensure
        @point_label = POINT_LABEL
        @face_label = FACE_LABEL
      end

      # A place whose points and faces are in the data pack (Builder::PackPlaces): the build holds
      # none of them, only the most there can be, +most_points+ and +most_faces+, and the name of the
      # table whose one entry is how many faces are used (+faces_used_table+, nil for all of them).
      def declare_from_pack(most_points:, most_faces:, faces_used_table:) # :nodoc:
        @from_pack = true
        @most_points = most_points
        @most_faces = most_faces
        @faces_used_table = faces_used_table
      end

      # For a place from the pack, the table holding how many of its faces are used, or nil.
      attr_reader :faces_used_table # :nodoc:

      def from_pack? = @from_pack == true # :nodoc:

      # How many points and faces the place has: the most there can be for a place from the pack.
      def point_count = from_pack? ? @most_points : @points.length # :nodoc:
      def face_count = from_pack? ? @most_faces : @faces.length # :nodoc:

      # The points as a table holds them: three numbers a point.
      def points_table = @points.flatten # :nodoc:

      # The numbers of face +face+'s four points, a face of three points giving its third twice.
      def corner_numbers(face) = @faces[face].last.map(&:first) # :nodoc:

      # For each face, the face it takes its depth from when faces are drawn farthest first
      # (IR::PlaceRun): itself, or an earlier face it lies flat on, such as the eye on a robot's
      # head. A face lies on another where it faces the same way, its points are on the other's
      # plane or a little in front of it, and all of them fall inside the other.
      def depth_faces # :nodoc:
        planes = @faces.each_index.map { |face| face_plane(face) }
        below = FacesBelow.new(cell_size(planes))
        planes.each_with_index.each_with_object([]) do |(upper, face), bases|
          under = below.first(upper.low) { |other| lies_on?(upper, planes[other]) }
          bases << (under ? bases[under] : face)
          below.add(face, upper.low, upper.high)
        end
      end

      # The faces as a table holds them (see IR::PlaceDrawing::FACE_STRIDE).
      def faces_table # :nodoc:
        slots = drawn_pictures.each_with_index.to_h
        @faces.flat_map { |picture, corners| [slots.fetch(picture), *corners.flatten] }
      end

      private

      # How far a face lying on another may stand from its plane, in point numbers (16 bits of
      # fraction): in front of it, as a mark a little proud of a wall, and behind it, which is
      # only the rounding of points turned about.
      FLAT_IN_FRONT = 1 << 11
      FLAT_BEHIND = 1 << 6

      # A face's corners, its normal pointing out of its front, and the box round its corners.
      FacePlane = Data.define(:corners, :normal, :low, :high) # :nodoc:

      # The faces seen so far, found by where one lying on them can be: a face lies on another only
      # where its box is inside the other's, so each face is noted in the cells of a grid its box
      # covers, and a face is looked for under only among those noted where its own box starts.
      # Comparing each face with every earlier one costs the square of the faces.
      class FacesBelow # :nodoc:
        # A face covering more cells than this is compared with every face instead.
        MOST_CELLS = 64

        def initialize(cell)
          @cell = cell
          @cells = {}
          @wide = []
        end

        # Must be given faces by rising number, so that #first finds the earliest.
        def add(face, low, high)
          spans = low.zip(high).map { |from, to| ((from - FLAT_IN_FRONT) / @cell)..((to + FLAT_IN_FRONT) / @cell) }
          return @wide << face if spans.map(&:size).reduce(:*) > MOST_CELLS

          spans.first.to_a.product(spans[1].to_a, spans[2].to_a).each { |key| (@cells[key] ||= []) << face }
        end

        # The earliest face added that the block accepts, of those that can hold a box starting at
        # +low+, or nil.
        def first(low)
          near = @cells.fetch(low.map { |from| from / @cell }, []).find { |face| yield face }
          wide = @wide.take_while { |face| near.nil? || face < near }.find { |face| yield face }
          wide || near
        end
      end

      # The side of a cell of FacesBelow: the middle one of the faces' longest sides, so that a face
      # covers few cells and a cell holds few faces.
      def cell_size(planes)
        longest = planes.map { |plane| plane.low.zip(plane.high).map { |from, to| to - from }.max }.sort
        [longest[longest.length / 2].to_i, FLAT_IN_FRONT * 4].max
      end

      def face_plane(face)
        corners = corner_numbers(face).map { |number| @points[number] }
        sides = corners.zip(corners.rotate)
        # Newell's sum: the normal of a face of any number of corners, its first three in a line
        # or not.
        normal = Array.new(3) do |axis|
          after, last = (axis + 1) % 3, (axis + 2) % 3
          sides.sum { |one, two| (one[after] - two[after]) * (one[last] + two[last]) }
        end
        low, high = corners.transpose.map(&:minmax).transpose
        FacePlane.new(corners: corners, normal: normal, low: low, high: high)
      end

      # Whether the face of +upper+ lies flat on the face of +under+.
      def lies_on?(upper, under)
        return false unless boxes_touch?(upper, under) && dot(upper.normal, under.normal).positive?

        long = length(under.normal)
        first = under.corners.first
        upper.corners.all? do |point|
          height = dot(under.normal, subtract(point, first))
          height.between?(-FLAT_BEHIND * long, FLAT_IN_FRONT * long) && inside_face?(point, under, long)
        end
      end

      # Written out axis by axis: it is asked of every pair of faces.
      def boxes_touch?(upper, under)
        low, high = upper.low, upper.high
        floor, roof = under.low, under.high
        low[0] >= floor[0] - FLAT_IN_FRONT && high[0] <= roof[0] + FLAT_IN_FRONT &&
          low[1] >= floor[1] - FLAT_IN_FRONT && high[1] <= roof[1] + FLAT_IN_FRONT &&
          low[2] >= floor[2] - FLAT_IN_FRONT && high[2] <= roof[2] + FLAT_IN_FRONT
      end

      # Whether +point+, moved onto the plane of +face+, falls inside its edges or just past them.
      def inside_face?(point, face, long)
        face.corners.zip(face.corners.rotate).all? do |one, two|
          side = subtract(two, one)
          dot(cross(side, subtract(point, one)), face.normal) >= -FLAT_BEHIND * length(side) * long
        end
      end

      def dot(one, two) = (one[0] * two[0]) + (one[1] * two[1]) + (one[2] * two[2])
      def subtract(one, two) = [one[0] - two[0], one[1] - two[1], one[2] - two[2]]
      def length(vector) = Math.sqrt(dot(vector, vector))

      def cross(one, two)
        [(one[1] * two[2]) - (one[2] * two[1]), (one[2] * two[0]) - (one[0] * two[2]), (one[0] * two[1]) - (one[1] * two[0])]
      end

      # The points and faces of +shape+ (a Shapes::Shape), named +what+ in a refusal: its sides in
      # +color+, or showing +picture+, or the two where both are given, the picture on its caps.
      # With +lit+, the light is each corner's where a shading lights the place, and in each face's
      # color where none does. Returns the faces' numbers.
      # The block gives the shares the faces are see-through by, asked once a refusal names them.
      def add_shape(what, shape, color:, picture:, lit:)
        outer_labels = [@point_label, @face_label]
        @point_label = "a point of a #{what}"
        @face_label = "a face of a #{what}"
        shares = yield
        refuse_see_through_picture!(shares) if picture
        width, height = shape_picture_size(picture) if picture
        color = color_number(color) unless color.nil?
        numbers = shape.points.map { |spot| point(*spot) }
        shape.sides.map do |side|
          corners = side.corners.map { |k| numbers[k] }
          ways = lit && @shaded ? side.normals.map { |normal| IR::ShapeLight.direction(normal) } : nil
          light = ways ? ways.map { |way| @shape_light.corner_light(way) / ONE_AS_FRACTION } : 1.0
          ways += [ways.last] if ways && ways.length == 3
          if picture && (color.nil? || side.part == :cap)
            spots = side.spots.map { |across, down| [across * width, down * height] }
            number = face(*corners, picture: picture, on_picture: spots, light: light)
          else
            ways = [Shapes.side_direction(side.normals)] if lit && !@shaded
            shown = lit && !@shaded ? lit_color(color, ways.first) : color
            number = add_color_face(corners, shown, light, made_by_light: shown != color, shares: shares)
          end
          @shape_faces[number] = ShapeFace.new(color: (color unless @shaded), ways: ways, shares: shares) if ways
          number
        end
      ensure
        @point_label, @face_label = outer_labels
      end

      # +color+ as a flat side looking +way+ shows it with no shading.
      def lit_color(color, way)
        @shape_light.shade(color, IR::ShapeLight.step(@shape_light.level_of_way(way), @light_steps), @light_steps)
      end

      # The [width, height] of a shape's +picture+, named as a face names one.
      def shape_picture_size(picture)
        picture = listed_picture_named(picture) if picture.is_a?(Integer)
        picture = picture.to_sym if picture.is_a?(String)
        refuse_unknown_picture!(picture)
        @images.fetch(picture)
      end

      def refuse_unfit_box_size!(given, sizes)
        return if sizes.is_a?(Array) && sizes.length == 3 && sizes.all? { |each| positive_number?(each) }

        raise ArgumentError, "place :#{@name} has a box with size: #{shortened(given)}. size: is one number for a " \
                             "cube, or [across, up, ahead], each more than 0. To fix this, give a size like " \
                             "[2.0, 0.5, 2.0]."
      end

      def refuse_unfit_shape_length!(what, key, length)
        return if positive_number?(length)

        raise ArgumentError, "place :#{@name} has a #{what} with #{key}: #{shortened(length)}. #{key}: is a number " \
                             "more than 0. To fix this, give a number like 0.5."
      end

      def refuse_unfit_disc_height!(height)
        return if height.is_a?(Numeric) && height >= 0

        raise ArgumentError, "place :#{@name} has a disc with height: #{shortened(height)}. height: is a number, 0 " \
                             "or more. To fix this, give a number like 0.5, or 0 for a flat disc."
      end

      def refuse_unfit_shape_sides!(what, sides)
        return if sides.is_a?(Integer) && sides.between?(Shapes::FEWEST_SIDES, Shapes::MOST_SIDES)

        raise ArgumentError, "place :#{@name} has a #{what} with sides: #{shortened(sides)}. sides: is a whole " \
                             "number from #{Shapes::FEWEST_SIDES} to #{Shapes::MOST_SIDES}. To fix this, give a " \
                             "number like #{Shapes::SIDES}."
      end

      def refuse_unfit_shape_spot!(what, at)
        return if at.is_a?(Array) && at.length == 3 && at.all?(Numeric)

        raise ArgumentError, "place :#{@name} has a #{what} with at: #{shortened(at)}. at: is three numbers, x, y " \
                             "and z. To fix this, give at: [x, y, z]."
      end

      def refuse_no_shape_look!(what, color, picture)
        return unless color.nil? && picture.nil?

        raise ArgumentError, "place :#{@name} has a #{what} with no color: and no picture:. To fix this, give color: " \
                             "or picture:."
      end

      def refuse_two_shape_looks!(what, color, picture)
        return if color.nil? || picture.nil?

        raise ArgumentError, "place :#{@name} has a #{what} with color: and picture:. A #{what} has one color or a " \
                             "picture, not both. To fix this, remove color: or picture:."
      end

      def refuse_unfit_shape_lit!(what, lit)
        Condition.refuse_as_option!(what, :lit, lit)
        return if [true, false].include?(lit)

        raise ArgumentError, "place :#{@name} has a #{what} with lit: #{shortened(lit)}. lit: is true or false. To fix " \
                             "this, give lit: false, or remove lit:."
      end

      def refuse_ball_picture!(picture)
        return if picture.nil?

        raise ArgumentError, "place :#{@name} has a ball with picture:. A ball has one color. To fix this, give " \
                             "color:, and remove picture:."
      end

      def refuse_no_ball_color!(color)
        return unless color.nil?

        raise ArgumentError, "place :#{@name} has a ball with no color:. To fix this, give color:."
      end

      def positive_number?(number) = number.is_a?(Numeric) && number.positive?

      # The face of +points+ showing +picture+, its corners on it at +spots+; returns its number.
      def add_face(picture, points, spots, light)
        lights = corner_lights(points, light)
        corners = points.zip(spots, lights).map do |point, spot, lit|
          [point, *spot.zip(PICTURE_AXES).map { |number, axis| scale_corner_on_picture(number, axis) }, lit]
        end
        corners << corners.last if corners.length == 3
        @faces << [picture, corners]
        @faces.length - 1
      end

      # A face of +points+ in one +color+; returns its number. +made_by_light+ where the light of
      # a shape made the color, so that a refusal of it says so.
      def add_color_face(points, color, light, made_by_light: false, shares: nil)
        @see_through = true if shares
        picture = one_color_picture_of(color, made_by_light, shares: shares, written: true)
        add_face(picture, points, [[0, 0]] * points.length, light)
      end

      # The one-pixel picture of +color+, which the place draws with from now on.
      def one_color_picture_of(color, made_by_light, shares:, written: false)
        picture = @one_color_picture.call(color_number(color), made_by_light, shares, written: written)
        @color_pictures << picture unless @color_pictures.include?(picture)
        picture
      end

      # The 15-bit number of a face's +color+: a name, a hex string or a number.
      def color_number(color)
        refuse_color_worked_out!(color)
        color = color.to_sym if color.is_a?(String) && Graphics::Color::PRESETS.key?(color.to_sym)
        Graphics::Color.resolve(color)
      end

      def refuse_color_worked_out!(color)
        return unless color.is_a?(DSL::Value)

        raise ArgumentError, "place :#{@name} has #{@face_label} with a color that the game works out. A place is " \
                             "made when the game is built. To fix this, give color: a color name, a hex string or " \
                             "a number that rgb gives."
      end

      # A face has color:, or picture: with on_picture:.
      def refuse_unfit_face_look!(picture, on_picture, color)
        given = [("picture:" if picture), ("on_picture:" if on_picture)].compact
        if color.nil?
          return if picture

          raise ArgumentError, "place :#{@name} has #{@face_label} with no picture: and no color:. A face shows a " \
                               "picture or has one color. To fix this, give picture: and on_picture:, or color:."
        end
        return if given.empty?

        raise ArgumentError, "place :#{@name} has #{@face_label} with color: and #{given.join(' and ')}. A face has " \
                             "one color or a picture, not both. To fix this, remove color:, or remove " \
                             "#{given.join(' and ')}."
      end

      def list_picture(picture)
        @listed_pictures << picture unless @listed_pictures.include?(picture)
      end

      def listed_number?(number) = number.is_a?(Integer) && number.between?(0, @listed_pictures.length - 1)

      # A place whose faces are all in one color has no picture to name.
      def refuse_place_without_named_pictures!
        return unless @listed_pictures.empty?

        raise ArgumentError, "place :#{@name} has no slot and no picture to name. Its faces each have one color, " \
                             "and change_picture works on a picture. To fix this, give a face picture: and " \
                             "on_picture:, or list one with `pictures` in the place."
      end

      # The name of picture number +number+ among those the place lists, for a face that names its
      # picture by number. Raises a friendly error for a number the place does not list.
      def listed_picture_named(number)
        return @listed_pictures[number] if listed_number?(number)

        listed = case @listed_pictures.length
                 when 0 then "the place lists no pictures yet"
                 when 1 then "the place lists 1 picture, number 0"
                 else "the place lists #{@listed_pictures.length} pictures, numbered 0 to #{@listed_pictures.length - 1}"
                 end
        raise ArgumentError, "place :#{@name} has #{@face_label} with the picture #{number}, and #{listed}. A place " \
                             "lists the pictures in pictures:, then each picture that a face names first. To fix " \
                             "this, give a number that the place lists, or a picture's name."
      end

      # +text+'s inspect, cut to a length a message can hold.
      def shortened(text)
        shown = text.inspect
        shown.length > INSPECT_LENGTH ? "#{shown[0, INSPECT_LENGTH]}..." : shown
      end

      # +keys+ as a message lists them: "points:, picture:, on_picture:".
      def keys_listed(keys) = keys.map { |key| "#{key}:" }.join(", ")

      def refuse_non_array!(key, list, shape_of_each)
        return if list.is_a?(Array)

        raise ArgumentError, "place :#{@name} was given #{key}: #{shortened(list)}. #{key}: must be a list, " \
                             "#{shape_of_each}. To fix this, give #{key}: a list."
      end

      def refuse_unfit_spot!(spot)
        return if spot.is_a?(Array) && spot.length == 3

        raise ArgumentError, "place :#{@name} has #{@point_label} that is #{shortened(spot)}. A point is three " \
                             "numbers: x, y and z. To fix this, give [x, y, z]."
      end

      # A face from data is a Hash of the keys `face` takes, with symbols for keys, and its points a list.
      def refuse_unfit_face_data!(shown)
        refuse_face_not_hash!(shown)
        refuse_string_face_keys!(shown)
        refuse_unknown_face_key!(shown)
        refuse_missing_face_key!(shown)
        refuse_face_points_not_list!(shown)
      end

      def refuse_face_not_hash!(shown)
        return if shown.is_a?(Hash)

        raise ArgumentError, "place :#{@name} has #{@face_label} that is #{shortened(shown)}. A face is a hash with " \
                             "#{keys_listed(FACE_KEYS)}. To fix this, give a face like { points: [0, 1, 2, 3], " \
                             "picture: :wall, on_picture: [[0, 0], [64, 0], [64, 64], [0, 64]] }."
      end

      def refuse_string_face_keys!(shown)
        return unless shown.keys.any?(String)

        raise ArgumentError, "place :#{@name} has #{@face_label} whose keys are strings: " \
                             "#{shown.keys.map(&:inspect).join(', ')}. The keys of a face are symbols. To fix this, " \
                             "read the file with `JSON.parse(text, symbolize_names: true)`, or give symbols."
      end

      def refuse_unknown_face_key!(shown)
        unknown = shown.keys - FACE_KEYS
        return if unknown.empty?

        raise ArgumentError, "place :#{@name} has #{@face_label} with the key #{unknown.first.inspect}. A face takes " \
                             "#{keys_listed(FACE_KEYS)}. To fix this, remove that key."
      end

      def refuse_missing_face_key!(shown)
        missing = %i[points] - shown.keys
        missing += PICTURE_FACE_KEYS - shown.keys unless shown.key?(:color)
        return if missing.empty?

        raise ArgumentError, "place :#{@name} has #{@face_label} with no #{missing.first}:. A face needs points:, " \
                             "and #{keys_listed(PICTURE_FACE_KEYS)} or color:. To fix this, give it #{missing.first}:."
      end

      def refuse_face_points_not_list!(shown)
        return if shown[:points].is_a?(Array)

        raise ArgumentError, "place :#{@name} has #{@face_label} with points: #{shortened(shown[:points])}. In a " \
                             "face, points: is a list of point numbers. To fix this, give a list like [0, 1, 2]."
      end

      # Each corner's light as the faces table keeps it: sixteen bits of fraction, held just under
      # one (IR::Nodes::FillFace::LIGHTEST).
      def corner_lights(points, light)
        lights = light.is_a?(Array) ? light : [light] * points.length
        unless lights.length == points.length && lights.all? { |each| each.is_a?(Numeric) && each.between?(0, 1) }
          raise ArgumentError, "place :#{@name} has #{@face_label} with light: #{light.inspect}. light: is a number from 0 " \
                               "to 1, or one such number for each of the face's #{points.length} points. To fix " \
                               "this, give numbers like 1.0 or [1.0, 0.5, 0.5, 1.0]."
        end

        lights.map { |each| [Fraction.scale(each, Fraction::DEFAULT_BITS), IR::Nodes::FillFace::LIGHTEST].min }
      end

      def point_number(number, axis)
        unless number.is_a?(Numeric) && number.abs <= FURTHEST
          raise ArgumentError, "place :#{@name} has #{@point_label} whose #{axis} is #{number.inspect}. A point needs " \
                               "three numbers from -#{FURTHEST} to #{FURTHEST}. To fix this, give numbers in that range."
        end

        Fraction.scale(number, Fraction::DEFAULT_BITS)
      end

      def scale_corner_on_picture(number, axis)
        unless number.is_a?(Numeric) && number.abs <= FURTHEST_ON_PICTURE
          raise ArgumentError, "place :#{@name} has #{@face_label} with a corner #{number.inspect} pixels #{axis} its " \
                               "picture. A corner must fall from -#{FURTHEST_ON_PICTURE} to #{FURTHEST_ON_PICTURE} " \
                               "pixels. To fix this, give numbers in that range."
        end

        Fraction.scale(number, Fraction::DEFAULT_BITS)
      end

      def refuse_wrong_point_count!(points)
        return if [3, 4].include?(points.length)

        raise ArgumentError, "place :#{@name} has #{@face_label} with #{points.length} points. A face joins 3 or 4 points. " \
                             "To fix this, split the face into faces of 3 or 4 points."
      end

      def refuse_unknown_point!(point)
        return if point.is_a?(Integer) && point.between?(0, @points.length - 1)

        numbered = @points.empty? ? "It has no points yet" : "Its points are numbered 0 to #{@points.length - 1}"
        raise ArgumentError, "place :#{@name} has #{@face_label} with the point #{point.inspect}, and the place has no " \
                             "point #{point.inspect}. #{numbered}. To fix this, give the face the numbers of points " \
                             "that the place has."
      end

      def refuse_unknown_picture!(picture)
        size = @images[picture]
        unless size
          raise ArgumentError, "place :#{@name} has #{@face_label} with the picture #{picture.inspect}, and there is no such " \
                               "image. To fix this, declare it with `image :#{picture}, ...` before the place."
        end
        return if size.all? { |side| side.positive? && side <= 256 && (side & (side - 1)).zero? }

        raise ArgumentError, "place :#{@name} has #{@face_label} with the picture :#{picture}, which is #{size[0]} by " \
                             "#{size[1]} pixels. A picture on a face repeats past its edges, so each side must be " \
                             "1, 2, 4, 8, 16, 32, 64, 128 or 256 pixels. To fix this, make the picture one of those sizes."
      end

      def refuse_mismatched_corners!(points, on_picture)
        return if on_picture.is_a?(Array) && on_picture.length == points.length &&
                  on_picture.all? { |spot| spot.is_a?(Array) && spot.length == 2 }

        raise ArgumentError, "place :#{@name} has #{@face_label} of #{points.length} points, and its on_picture: does not " \
                             "give #{points.length} spots. To fix this, give one [across, down] for each point, " \
                             "in the same order."
      end
    end
  end
end
