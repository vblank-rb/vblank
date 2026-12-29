# frozen_string_literal: true

require "json"

# Small games of places made of flat faces, kept once for every console's test of what a place
# draws (test/console/gba/vblank/builder/test_places_on_the_advance.rb,
# test/console/ps1/vblank/builder/test_places_on_the_playstation.rb) and for the test of the
# Advance's cartridge (test/lowering/gba/vblank/builder/test_places_cartridge.rb). Where a comment
# says where something lands, it is on the Advance's screen, 240 by 160.
module PlaceGames
  # A picture of 8 by 8 pixels, every pixel its own colour: red counts across and green counts
  # down, so a pixel on the screen says which pixel of the picture landed there.
  TILE = (0...8).flat_map { |down| (0...8).map { |across| (across * 4) | ((down * 4) << 5) | (31 << 10) } }.freeze

  # The colour of the picture's pixel +across+, +down+.
  def self.tile(across, down) = TILE[(down * 8) + across]

  # Two faces of a wall that share an edge, one inside the box a face can be drawn across and one
  # reaching past it, the edge running off the bottom of the screen. Each face's corners are point
  # numbers [0, 1, 2, 3] and [1, 4, 5, 2].
  WALL = Ractor.make_shareable([
    [-3.0, 2.0, 2.0], [0.1, 2.0, 2.0], [-0.6, -3.19, 2.0],
    [-3.0, -2.5, 2.0], [6.45, 2.0, 2.0], [3.0, -2.5, 2.0]
  ])

  # A floor of two faces, the near side of one behind the viewer, so that one is cut at the near
  # limit and its neighbour is not. Its faces' points are numbered as WALL's.
  HALF_CUT_FLOOR = Ractor.make_shareable([
    [-8.0, -1.0, 6.0], [0.3, -1.0, 6.0], [-0.2, -1.0, 1.0],
    [-1.0, -1.0, -2.3], [2.0, -1.0, 6.0], [1.5, -1.0, 1.0]
  ])

  # The see-through colour of the games' pictures that have some, a magenta no other picture here
  # holds; and what those games clear the screen to, not black, since a number the screen keeps
  # free for see-through, written by mistake, would show black.
  SEE_THROUGH = 0x7C1F
  BEHIND_SEE_THROUGH = :white

  # +pixels+ with every one whose number in it +see_through+ picks made SEE_THROUGH, where
  # +see_through+ is given; as they are where it is nil.
  def self.with_see_through(pixels, see_through)
    return pixels unless see_through

    pixels.each_with_index.map { |color, at| see_through.call(at) ? SEE_THROUGH : color }
  end

  # A square face two wholes wide, two wholes in front of a viewer that faces straight ahead. The
  # view is 90 degrees across a screen 240 pixels wide, so a point one whole to the side at two
  # wholes ahead lands 60 pixels from the middle: the face covers x 60 to 179 and y 20 to 139.
  # +on_picture+ is where its corners fall on the picture, top left first, round to the right.
  # +x_scale+ makes the face wider.
  # +turned_round+ gives the corners the other way round, so the face is seen from behind.
  def self.square(on_picture: [[0, 0], [8, 0], [8, 8], [0, 8]], x_scale: 1.0, turned_round: false, both_sides: false)
    one_place(both_sides: both_sides) do
      corners = [point(-x_scale, 1.0, 2.0), point(x_scale, 1.0, 2.0), point(x_scale, -1.0, 2.0),
                 point(-x_scale, -1.0, 2.0)]
      corners = corners.reverse if turned_round
      face(*corners, picture: :tile, on_picture: turned_round ? on_picture.reverse : on_picture)
    end
  end

  # A floor one whole below the viewer, from a whole behind them to three ahead: the near limit
  # cuts it, and what is left runs from row 120 (three wholes ahead lands 40 rows below the
  # middle) down past the bottom of the screen.
  def self.floor
    one_place do
      face point(-1.0, -1.0, 3.0), point(1.0, -1.0, 3.0), point(1.0, -1.0, -1.0), point(-1.0, -1.0, -1.0),
           picture: :tile, on_picture: [[0, 0], [8, 0], [8, 32], [0, 32]]
    end
  end

  # A face as far behind a turned viewer as a place reaches: the viewer stands at one far corner
  # of the place facing out of it, and the face is near the other.
  def self.far_behind
    slant = Math.sqrt(0.5)
    one_place(both_sides: true,
              at: [-8191.0, 0.0, -8191.0],
              facing: { right: [-slant, 0, slant], up: [0, 1, 0], ahead: [-slant, 0, -slant] }) do
      face point(6293.0, 1000.0, 7707.0), point(7707.0, 1000.0, 6293.0), point(7707.0, -1000.0, 6293.0),
           point(6293.0, -1000.0, 7707.0), picture: :tile, on_picture: [[0, 0], [8, 0], [8, 8], [0, 8]]
    end
  end

  # The angles turning_square's viewer turns left by, one a turn, round and round: fractions of a
  # degree, below nought and past a whole turn, coming to nought in all.
  SPINS = Ractor.make_shareable([12.5, -372.5, 370.0, -10.0, -0.75, 0.75])

  # The same in whole degrees, past the most a fraction can hold, coming to nought in all. Each
  # list keeps the turn so far between a degree right and thirteen left, so the corner stays on
  # the screen.
  WHOLE_SPINS = Ractor.make_shareable([13, -40_333, 40_330, -10, -1, 1])

  # The angles turning_square turns by, whole or not.
  def self.spins(whole) = whole ? WHOLE_SPINS : SPINS

  # The square face, seen by a viewer that turns left by the next of SPINS (or of WHOLE_SPINS,
  # when +whole+) on every +passes+-th pass, the angle put in a variable the game reads from a
  # table as it runs. Each pass the square's top left corner is asked where it lands, the answer
  # kept in x0 and y0. The first turn swings the corner from the left quarter of the screen
  # towards its middle; after every sixth the viewer faces ahead again, and the corner is back at
  # x 60 and y 20. Without +draw+ the square is only asked about, never drawn, which every
  # console can do.
  def self.turning_square(passes: 1, draw: true, whole: false)
    turns = spins(whole)
    builder = VBlank::Builder.new
    builder.instance_eval do
      screen :bitmap, tear_free: true if draw
      image :tile, width: 8, height: 8, data: TILE
      # `var`: read back by name and never written, so a plain number would be dropped.
      var :width, screen_width
      var :height, screen_height
      corner = nil
      place :wall do
        corner = point(-1.0, 1.0, 2.0)
        face corner, point(1.0, 1.0, 2.0), point(1.0, -1.0, 2.0), point(-1.0, -1.0, 2.0),
             picture: :tile, on_picture: [[0, 0], [8, 0], [8, 8], [0, 8]]
      end
      spins = table :spins, turns, width: :word
      eye = viewer :eye, at: [0.0, 0.0, 0.0]
      frame = 0
      spin = whole ? 0 : 0.0
      x0 = -1
      y0 = -1
      game_loop do
        if (frame % passes) == 0
          spin = spins[(frame / passes) % turns.length]
          eye.turn :left, by: spin
        end
        if draw
          clear_screen :black
          draw_place :wall, seen_by: eye
        end
        spot = screen_spot(:wall, corner, seen_by: eye)
        x0 = spot.x
        y0 = spot.y
        frame += 1
      end
    end
    builder.finalize_program
    builder.program
  end

  # A square face seen by a viewer told where to look, +view+ being :look, :orbit or :glide: it
  # looks at a spot off the square's middle, circles the square's middle for 30 passes, or glides
  # round to one side of it. A glide steps once a frame, and a cartridge's pass can take more than
  # one, so what is drawn is a second viewer, `held`, put where the first stood 20 frames into the
  # glide: the same place on both, however long a pass took.
  def self.viewed_square(view)
    builder = VBlank::Builder.new
    builder.instance_eval do
      screen :bitmap, tear_free: true
      image :tile, width: 8, height: 8, data: TILE
      place :wall do
        face point(-1.0, 1.0, 0.0), point(1.0, 1.0, 0.0), point(1.0, -1.0, 0.0), point(-1.0, -1.0, 0.0),
             picture: :tile, on_picture: [[0, 0], [8, 0], [8, 8], [0, 8]]
      end
      eye = viewer :eye, at: [0.0, 1.0, -4.0]
      held = viewer :held, at: [0.0, 1.0, -4.0]
      passes = 0
      glided = 0
      once_a_frame do
        glided += 1 if view == :glide && eye.gliding?
        if glided == 21
          held.at(*eye.spot)
          held.face right: eye.right_arrow, up: eye.up_arrow, ahead: eye.ahead_arrow
        end
      end
      game_loop do
        case view
        when :look then eye.look_at [1.0, 0.5, 0.0]
        when :orbit then eye.orbit :left, around: [0.0, 0.0, 0.0], by: 1 if passes < 30
        when :glide
          eye.look_at [0.0, 0.0, 0.0] if passes == 0
          eye.glide_to [3.0, 2.0, -2.0], looking_at: [0.0, 0.0, 0.0], frames: 40 if passes == 0
        end
        clear_screen :black
        draw_place :wall, seen_by: view == :glide ? held : eye
        passes += 1
      end
    end
    builder.finalize_program
    builder.program
  end

  # A game of one place, declared by the block, drawn every pass by a viewer at +at+.
  def self.one_place(both_sides: false, at: [0.0, 0.0, 0.0], facing: { right: [1, 0, 0], up: [0, 1, 0], ahead: [0, 0, 1] },
                     &shape)
    builder = VBlank::Builder.new
    builder.instance_eval do
      screen :bitmap, tear_free: true
      image :tile, width: 8, height: 8, data: TILE
      place(:wall, &shape)
      eye = viewer :eye, at: at, facing: facing
      game_loop do
        clear_screen :black
        draw_place :wall, seen_by: eye, both_sides: both_sides
      end
    end
    builder.finalize_program
    builder.program
  end

  # A square face two wholes wide, its left side +ahead+ wholes in front of the viewer and its right
  # side a whole further, lit brighter on the left than the right by the shading. It is drawn every
  # pass inside the rectangle +inside+ ([x, y, width, height]) where one is given, with the whole
  # screen faded +faded+ percent toward black. Every other pixel of its picture is the shading's
  # white, which the light darkens; the rest are the tile's own colours, which no light changes.
  HALF_WHITE_TILE = Ractor.make_shareable(TILE.each_with_index.map { |color, at| at.even? ? 0x7FFF : color })

  def self.held_and_faded_square(inside: nil, faded: 0, ahead: 2.0)
    builder = VBlank::Builder.new
    builder.instance_eval do
      screen :bitmap, tear_free: true
      image :tile, width: 8, height: 8, data: HALF_WHITE_TILE
      shading :fade, colors: SHADES, levels: SHADE_LEVELS
      place :wall, shading: :fade do
        face point(-1.0, 1.0, ahead), point(1.0, 1.0, ahead + 1), point(1.0, -1.0, ahead + 1), point(-1.0, -1.0, ahead),
             picture: :tile, on_picture: [[0, 0], [8, 0], [8, 8], [0, 8]], light: [1.0, 0.25, 0.25, 1.0]
      end
      eye = viewer :eye, at: [0.0, 0.0, 0.0]
      fade :black, faded unless faded.zero?
      game_loop do
        clear_screen :black
        if inside
          inside(*inside) { draw_place :wall, seen_by: eye }
        else
          draw_place :wall, seen_by: eye
        end
      end
    end
    builder.finalize_program
    builder.program
  end

  # A face of five corners filled straight from a list, with what it shows changing every pass:
  # the edges nothing outside is drawn move, the picture it shows is the other of two, and it is
  # drawn without perspective, then in perspective every eight pixels, then every pixel. These
  # are the numbers a game works out as it runs, so a target that settled them while building
  # draws the wrong face on every pass but the first.
  #
  # The fill is written straight into the game (Builder#record), as a place's routine writes one:
  # no verb hands a game a fill of its own.
  #
  # +passes+ is how many passes each change lasts. A run checked against the interpreter on every
  # pass wants 1. The cartridge's picture is compared at a frame, and the cartridge reaches its
  # first pass a pass later than this small a program usually does, so it wants a change slow
  # enough that the frame compared is in the middle of one.
  #
  # +lit+ lights it from its corners (the last of each corner's numbers) by a small shading.
  def self.moving_five_corners(passes: 1, lit: false)
    numbers = [[100, 20, -3, -2, 1 << 26, 0], [140, 30, 12, -2, 1 << 24, 0x8000], [135, 70, 12, 9, 3 << 23, 0xFFFF],
               [95, 80, -3, 13, 1 << 25, 0x4000], [80, 50, -5, 5, 1 << 27, 0xC000]]
              .flat_map { |x, y, u, v, w, light| [x * 16, y * 16, u << 16, v << 16, w, light] }
    builder = VBlank::Builder.new
    builder.instance_eval do
      b = VBlank::IR::Build
      screen :bitmap, tear_free: true
      image :tile, width: 8, height: 8, data: TILE
      image(:stripes, "r" => :red, "w" => :white) { "rw\nrw\n" }
      # The stripes darken in the dimmer half of the light; the tile's colours are not the
      # shading's, so they stay as they are.
      shading :dim, colors: [rgb(31, 31, 31), rgb(31, 0, 0), rgb(16, 16, 16), rgb(16, 0, 0)],
                    levels: [[2, 3, 2, 3], [0, 1, 2, 3]]
      corners = list :corners, capacity: 48, full_of: 0
      numbers.each_with_index { |number, at| corners[at] = number }
      # `var`: the hand-made nodes below name it.
      frame = var :frame, 0
      # Hand-built IR is made here, where setup runs as Ruby, and the loop only records it: the
      # loop's own code is built from its tree, which cannot hold a call of the IR's constructors.
      at = b.binop(:/, b.var_ref(frame.name), passes)
      # Without perspective, then every eight pixels, then every pixel, by turns.
      turn = b.binop(:%, at, 3)
      perspective = b.binop(:+, b.binop(:*, b.binop(:==, turn, 1), 8), b.binop(:==, turn, 2))
      face_filled = b.fill_face(%i[tile stripes], b.binop(:%, at, 2), :corners, 5,
                                [b.binop(:+, 70, b.binop(:%, b.binop(:*, at, 7), 40)), b.binop(:%, b.binop(:*, at, 3), 40),
                                 b.binop(:-, 140, b.binop(:%, b.binop(:*, at, 11), 30)), 160],
                                perspective: perspective, shading: lit ? :dim : nil)
      game_loop do
        clear_screen :black
        record(face_filled)
        frame += 1
      end
    end
    builder.finalize_program
    builder.program
  end

  # A wall down the left of a viewer facing ahead, a whole to the left, from two wholes ahead to
  # ten, a picture red for its near half and blue for its far half laid along it. It lands from x
  # 60 (two ahead) to 108 (ten ahead), and the picture's halfway, six ahead, at x 100. Without
  # perspective the picture is stretched straight across, so its halfway lands halfway, at 84.
  # Drawn with +perspective+. +asked_first+ asks where its corners land first, with a near limit nearer
  # than the drawing's, and +drawn_straight_first+ draws it without perspective first, the same pass:
  # both turn its points before the drawing, which reads them. +console+ is the console it is built for
  # (none, the unbound program a test plays as each run's console). +see_through+ makes bars of four
  # picture pixels see-through, every other one, so the wall's far end crowds bars and gaps into
  # one pair.
  def self.wall_down_the_side(perspective, asked_first: false, drawn_straight_first: false, console: nil,
                              see_through: false)
    halves = (0...8).flat_map { (0...64).map { |across| across < 32 ? 0x001F : 0x7C00 } }
    halves = with_see_through(halves, see_through ? ->(at) { ((at % 64) / 4).odd? } : nil)
    builder = VBlank::Builder.new(options: VBlank::Cartridge::Options.new(console: console))
    builder.instance_eval do
      screen :bitmap, tear_free: true
      image :halves, width: 64, height: 8, data: halves, transparent: see_through ? SEE_THROUGH : nil
      place :side do
        face point(-1.0, 1.0, 2.0), point(-1.0, 1.0, 10.0), point(-1.0, -1.0, 10.0), point(-1.0, -1.0, 2.0),
             picture: :halves, on_picture: [[0, 0], [64, 0], [64, 8], [0, 8]]
      end
      eye = viewer :eye, at: [0.0, 0.0, 0.0]
      game_loop do
        clear_screen see_through ? BEHIND_SEE_THROUGH : :black
        4.times { |corner| screen_spot :side, corner, seen_by: eye, near: 0.01 } if asked_first
        draw_place :side, seen_by: eye, perspective: :none if drawn_straight_first
        draw_place :side, seen_by: eye, perspective: perspective
      end
    end
    builder.finalize_program
    builder.program
  end

  # A wall ahead filling most of the screen, two wholes ahead at its left and three at its right, so
  # it leans away gently, with a picture of stripes a picture pixel wide laid across it eight times
  # over, red and blue: where a stripe lands shows where the place on the picture was worked out to.
  # Drawn with +perspective+, or with each of a list of them in turn, one over the last.
  # +see_through+ makes three stripes of every eight see-through, side by side.
  def self.striped_wall(perspective, see_through: false)
    stripes = (0...8).flat_map { (0...64).map { |across| across.even? ? 0x001F : 0x7C00 } }
    stripes = with_see_through(stripes, see_through ? ->(at) { at % 8 < 3 } : nil)
    builder = VBlank::Builder.new
    builder.instance_eval do
      screen :bitmap, tear_free: true
      image :stripes, width: 64, height: 8, data: stripes, transparent: see_through ? SEE_THROUGH : nil
      place :wall do
        face point(-1.5, 1.0, 2.0), point(1.5, 1.0, 3.0), point(1.5, -1.0, 3.0), point(-1.5, -1.0, 2.0),
             picture: :stripes, on_picture: [[0, 0], [512, 0], [512, 8], [0, 8]]
      end
      eye = viewer :eye, at: [0.0, 0.0, 0.0]
      game_loop do
        clear_screen see_through ? BEHIND_SEE_THROUGH : :black
        Array(perspective).each { |each| draw_place :wall, seen_by: eye, perspective: each }
      end
    end
    builder.finalize_program
    builder.program
  end

  # The four colours of a small shading, and its four levels, darkest first: white goes black at
  # the darkest level, then dark gray, then gray, and is itself at the brightest.
  SHADES = Ractor.make_shareable([0x7FFF, 0x4210, 0x2108, 0x0000])
  SHADE_LEVELS = Ractor.make_shareable([[3, 3, 3, 3], [2, 2, 2, 3], [1, 1, 2, 3], [0, 1, 2, 3]])

  # The square face (x 60 to 179, y 20 to 139) all white, lit by the shading, its left corners'
  # light +left+ and its right corners' +right+, and +added+ added to every point's light as the
  # game runs (a lamp the game turns up). +see_through+ leaves every third pixel of the picture
  # out, and +far+ is how far ahead its right side is. A list of perspectives draws it with each in
  # turn, one over the last.
  def self.lit_square(left:, right:, added: 0.0, perspective: :none, see_through: false, far: 2.0)
    clear = see_through ? 0x001F : nil
    pixels = Array.new(64) { |at| see_through && (at % 3).zero? ? clear : 0x7FFF }
    builder = VBlank::Builder.new
    builder.instance_eval do
      screen :bitmap, tear_free: true
      image :white, width: 8, height: 8, data: pixels, transparent: clear
      shading :fade, colors: SHADES, levels: SHADE_LEVELS
      wall = place :wall, shading: :fade do
        face point(-1.0, 1.0, 2.0), point(1.0, 1.0, far), point(1.0, -1.0, far), point(-1.0, -1.0, 2.0),
             picture: :white, on_picture: [[0, 0], [8, 0], [8, 8], [0, 8]], light: [left, right, right, left]
      end
      eye = viewer :eye, at: [0.0, 0.0, 0.0]
      game_loop do
        4.times { |point| wall.point_lights[point] = added }
        clear_screen :black
        Array(perspective).each { |each| draw_place :wall, seen_by: eye, perspective: each }
      end
    end
    builder.finalize_program
    builder.program
  end

  # A shading whose first two colours are one white that darkens two ways: place 0 goes black at
  # the darker level, place 1 only gray. Places 2 and 3 are the gray and the black.
  TWIN_WHITES = Ractor.make_shareable([0x7FFF, 0x7FFF, 0x2108, 0x0000])
  TWIN_WHITE_LEVELS = Ractor.make_shareable([[3, 2, 2, 3], [0, 1, 2, 3]])

  # The square face (x 60 to 179, y 20 to 139), every corner's light +light+, its picture given as
  # numbers into the shading's colours: its left half place 0 and its right half place 1, both the
  # same white. So lit dark, the left half is black and the right half gray; lit bright, all white.
  # +screen_colors+ is the tear-free screen's own list of colours, where the game gives one.
  def self.twin_whites(light:, screen_colors: nil)
    builder = VBlank::Builder.new
    builder.instance_eval do
      screen_colors ? screen(:bitmap, tear_free: true, colors: screen_colors) : screen(:bitmap, tear_free: true)
      shading :fade, colors: TWIN_WHITES, levels: TWIN_WHITE_LEVELS
      image :halves, width: 8, height: 8, shading: :fade, places: Array.new(64) { |at| (at % 8) < 4 ? 0 : 1 }
      place :wall, shading: :fade do
        face point(-1.0, 1.0, 2.0), point(1.0, 1.0, 2.0), point(1.0, -1.0, 2.0), point(-1.0, -1.0, 2.0),
             picture: :halves, on_picture: [[0, 0], [8, 0], [8, 8], [0, 8]], light: light
      end
      eye = viewer :eye, at: [0.0, 0.0, 0.0]
      game_loop do
        clear_screen :black
        draw_place :wall, seen_by: eye, perspective: :none
      end
    end
    builder.finalize_program
    builder.program
  end

  # Two squares two wholes ahead, the big one (face 0, the tile) covering x 60 to 179 and y 20 to
  # 139 and the small one (face 1, stripes) in its middle, x 90 to 149 and y 50 to 109. The game
  # draws the face numbers in +order+, from a list it fills, so a later face is drawn over an
  # earlier one. +window+, if given, is the rectangle they are held to, worked out as the game
  # runs: the numbers are put in variables on every pass. With +fixed+, the game gives draw_place
  # +order+ itself, a plain Array it never changes, and makes no list.
  def self.listed_faces(order, window: nil, fixed: false)
    builder = VBlank::Builder.new
    builder.instance_eval do
      screen :bitmap, tear_free: true
      image :tile, width: 8, height: 8, data: TILE
      image(:stripes, "r" => :red, "w" => :white) { "rw\nrw\n" }
      place :pair do
        face point(-1.0, 1.0, 2.0), point(1.0, 1.0, 2.0), point(1.0, -1.0, 2.0), point(-1.0, -1.0, 2.0),
             picture: :tile, on_picture: [[0, 0], [8, 0], [8, 8], [0, 8]]
        face point(-0.5, 0.5, 2.0), point(0.5, 0.5, 2.0), point(0.5, -0.5, 2.0), point(-0.5, -0.5, 2.0),
             picture: :stripes, on_picture: [[0, 0], [2, 0], [2, 2], [0, 2]]
      end
      drawn = order
      unless fixed
        drawn = list :drawn, capacity: 4
        order.each { |number| drawn.push number }
      end
      left = 0
      top = 0
      right = 0
      bottom = 0
      eye = viewer :eye, at: [0.0, 0.0, 0.0]
      game_loop do
        clear_screen :black
        if window
          left = window[0]
          top = window[1]
          right = window[2]
          bottom = window[3]
          draw_place :pair, seen_by: eye, faces: drawn, window: [left, top, right, bottom]
        else
          draw_place :pair, seen_by: eye, faces: drawn
        end
      end
    end
    builder.finalize_program
    builder.program
  end

  # An Array of faces the game changes, put inside an Array (+kind+ :array) or a Hash (:hash).
  def self.wrapped_faces(kind)
    VBlank.game("PLACES", consoles: %i[gba ps1]) do
      screen :bitmap, tear_free: true
      image :tile, width: 8, height: 8, data: TILE
      place :pair do
        face point(-1.0, 1.0, 2.0), point(1.0, 1.0, 2.0), point(1.0, -1.0, 2.0), point(-1.0, -1.0, 2.0),
             picture: :tile, on_picture: [[0, 0], [8, 0], [8, 8], [0, 8]]
      end
      eye = viewer :eye, at: [0.0, 0.0, 0.0]
      seen = Array.new(capacity: 4)
      if kind == :hash
        game_loop do
          seen << 0 if seen.empty?
          draw_place :pair, seen_by: eye, faces: { a: seen }
        end
      else
        game_loop do
          seen << 0 if seen.empty?
          draw_place :pair, seen_by: eye, faces: [seen]
        end
      end
    end
  end

  # The same two faces drawn from a plain Array the game changes: emptied and filled with +order+ on
  # every pass. With +replaced+, the Array holds the first of +order+ and is given the last of it
  # only after the faces are drawn. With +changes+ false, the Array holds +order+ from the start and
  # nothing changes it.
  def self.changed_faces(order, replaced: false, changes: true)
    VBlank.game("PLACES", consoles: %i[gba ps1]) do
      screen :bitmap, tear_free: true
      image :tile, width: 8, height: 8, data: TILE
      image(:stripes, "r" => :red, "w" => :white) { "rw\nrw\n" }
      place :pair do
        face point(-1.0, 1.0, 2.0), point(1.0, 1.0, 2.0), point(1.0, -1.0, 2.0), point(-1.0, -1.0, 2.0),
             picture: :tile, on_picture: [[0, 0], [8, 0], [8, 8], [0, 8]]
        face point(-0.5, 0.5, 2.0), point(0.5, 0.5, 2.0), point(0.5, -0.5, 2.0), point(-0.5, -0.5, 2.0),
             picture: :stripes, on_picture: [[0, 0], [2, 0], [2, 2], [0, 2]]
      end
      eye = viewer :eye, at: [0.0, 0.0, 0.0]
      if !changes
        shown = order.dup
        game_loop do
          clear_screen :black
          draw_place :pair, seen_by: eye, faces: shown
        end
      elsif replaced
        first = [order.first]
        game_loop do
          clear_screen :black
          draw_place :pair, seen_by: eye, faces: first
          first[0] = order.last
        end
      else
        seen = Array.new(capacity: 4)
        game_loop do
          clear_screen :black
          seen.clear
          order.each { |number| seen << number }
          draw_place :pair, seen_by: eye, faces: seen
        end
      end
    end
  end

  # The square face drawn twice a pass, by a viewer that moves between: from the middle, held to the
  # left half of the screen, so it covers x 60 to 119 there; then from half a whole to the left, held
  # to the right half, where it lands 30 pixels further right and covers x 120 to 209. A drawing that
  # sees the place as the last one did reads the points that one turned (IR::PlaceDrawing::TURN_PARTS),
  # so one that turned none afresh after the viewer moved would draw the second where the first was,
  # up to x 179.
  def self.seen_from_two_spots
    builder = VBlank::Builder.new
    builder.instance_eval do
      screen :bitmap, tear_free: true
      image :tile, width: 8, height: 8, data: TILE
      place :wall do
        face point(-1.0, 1.0, 2.0), point(1.0, 1.0, 2.0), point(1.0, -1.0, 2.0), point(-1.0, -1.0, 2.0),
             picture: :tile, on_picture: [[0, 0], [8, 0], [8, 8], [0, 8]]
      end
      eye = viewer :eye, at: [0.0, 0.0, 0.0]
      game_loop do
        clear_screen :black
        eye.at 0.0, 0.0, 0.0
        draw_place :wall, seen_by: eye, window: [0, 0, 120, 160]
        eye.at(-0.5, 0.0, 0.0)
        draw_place :wall, seen_by: eye, window: [120, 0, 240, 160]
      end
    end
    builder.finalize_program
    builder.program
  end

  # How many passes face_through_windows holds each window for.
  WINDOW_PASSES = 3

  # The corners of the faces face_through_windows draws: the square face, two wholes ahead (x 60 to
  # 179 and y 20 to 139 seen straight on); and a wall down the left side from a whole behind the
  # viewer to six ahead, which the near limit cuts, so the corners it is drawn with are made by the
  # cut. Seen straight on, the wall reaches from past the screen's left edge to x 100.
  WINDOW_FACES = Ractor.make_shareable({
                                         square: [[-1.0, 1.0, 2.0], [1.0, 1.0, 2.0], [1.0, -1.0, 2.0], [-1.0, -1.0, 2.0]],
                                         side: [[-1.0, 1.0, -1.0], [-1.0, 1.0, 6.0], [-1.0, -1.0, 6.0], [-1.0, -1.0, -1.0]]
                                       })

  # The face named +shape+ in WINDOW_FACES, seen by a viewer turned left by +spin+ degrees and
  # standing +rise+ wholes up, so its corners land part way into a pixel. With +windows+ ([left,
  # top, right, bottom] each) it is drawn through each in turn, WINDOW_PASSES passes each, the window
  # read from a table as the game runs; without, on the whole screen. +see_through+ makes every third
  # pixel of the picture see-through, in rows that slant.
  def self.face_through_windows(shape, spin:, rise:, windows: nil, see_through: false)
    pixels = with_see_through(TILE, see_through ? ->(at) { (at + (at / 8)) % 3 == 0 } : nil)
    builder = VBlank::Builder.new
    builder.instance_eval do
      screen :bitmap, tear_free: true
      image :tile, width: 8, height: 8, data: pixels, transparent: see_through ? SEE_THROUGH : nil
      place :wall do
        face(*WINDOW_FACES.fetch(shape).map { |x, y, z| point(x, y, z) },
             picture: :tile, on_picture: [[0, 0], [8, 0], [8, 8], [0, 8]])
      end
      eye = viewer :eye, at: [0.0, rise, 0.0]
      eye.turn :left, by: spin
      if windows
        edges = (0...4).map { |k| table(:"window_edge#{k}", windows.map { |window| window[k] }, width: :word) }
        pass = 0
        game_loop do
          clear_screen see_through ? BEHIND_SEE_THROUGH : :black
          at = pass / WINDOW_PASSES
          draw_place :wall, seen_by: eye, window: edges.map { |edge| edge[at] }
          pass += 1
        end
      else
        game_loop do
          clear_screen see_through ? BEHIND_SEE_THROUGH : :black
          draw_place :wall, seen_by: eye
        end
      end
    end
    builder.finalize_program
    builder.program
  end

  # A floor close below the viewer, seen at a slant: its left half a face in one colour, red, its
  # right half a face showing the tile, and beyond them a wall in one colour, green. The viewer is
  # turned a little, so no side runs straight across. Where the middle of each face lands is asked
  # every pass and kept in x0 and y0 (the red half), x1 and y1 (the tile) and x2 and y2 (the wall).
  # With +data+ the place is declared from points: and faces:, its names as a JSON file gives them.
  def self.color_and_picture_floor(data: false)
    points = [[-1.2, -0.5, 2.4], [0.0, -0.5, 2.4], [1.2, -0.5, 2.4], [1.2, -0.5, 0.4], [0.0, -0.5, 0.4],
              [-1.2, -0.5, 0.4], [-1.2, 0.5, 2.4], [1.2, 0.5, 2.4], [-0.5, -0.5, 1.2], [0.5, -0.5, 1.2],
              [0.0, 0.0, 2.4]]
    red = [0, 1, 4, 5]
    tiled = [1, 2, 3, 4]
    wall = [6, 7, 2, 0]
    corners = [[0, 0], [8, 0], [8, 8], [0, 8]]
    builder = VBlank::Builder.new
    builder.instance_eval do
      screen :bitmap, tear_free: true
      image :tile, width: 8, height: 8, data: TILE
      if data
        place :room, points: points, faces: [{ points: red, color: "red" },
                                             { points: tiled, picture: "tile", on_picture: corners },
                                             { points: wall, color: :green }]
      else
        place :room do
          points.each { |spot| point(*spot) }
          face(*red, color: :red)
          face(*tiled, picture: :tile, on_picture: corners)
          face(*wall, color: rgb(0, 31, 0))
        end
      end
      eye = viewer :eye, at: [0.0, 0.0, 0.0]
      eye.turn :left, by: 8
      x0 = 0
      y0 = 0
      x1 = 0
      y1 = 0
      x2 = 0
      y2 = 0
      game_loop do
        clear_screen :black
        draw_place :room, seen_by: eye
        left = screen_spot(:room, 8, seen_by: eye)
        x0 = left.x
        y0 = left.y
        right = screen_spot(:room, 9, seen_by: eye)
        x1 = right.x
        y1 = right.y
        far = screen_spot(:room, 10, seen_by: eye)
        x2 = far.x
        y2 = far.y
      end
    end
    builder.finalize_program
    builder.program
  end

  # A wall of two squares two wholes ahead, the left one a face in one colour, red (x 0 to 119),
  # and the right one a door showing a picture (x 120 to 239), whose slot is pointed each pass at
  # door picture 0, green, door picture 1, blue, and at a number that is not one of the place's
  # pictures, which is passed over. `drawn` is the number of the pass last drawn.
  def self.color_beside_changing_door
    builder = VBlank::Builder.new
    builder.instance_eval do
      screen :bitmap, tear_free: true
      image :door0, width: 8, height: 8, data: Array.new(64, :green)
      image :door1, width: 8, height: 8, data: Array.new(64, :blue)
      hall = place :hall do
        face point(-2.0, 1.0, 2.0), point(0.0, 1.0, 2.0), point(0.0, -1.0, 2.0), point(-2.0, -1.0, 2.0), color: :red
        face point(0.0, 1.0, 2.0), point(2.0, 1.0, 2.0), point(2.0, -1.0, 2.0), point(0.0, -1.0, 2.0),
             picture: :door0, on_picture: [[0, 0], [8, 0], [8, 8], [0, 8]]
        pictures :door1
      end
      eye = viewer :eye, at: [0.0, 0.0, 0.0]
      passes = 0
      drawn = 0
      game_loop do
        clear_screen :black
        change_picture :hall, slot: :door0, to: (passes % 3) + hall.picture_number(:door0)
        draw_place :hall, seen_by: eye, perspective: :none
        drawn = passes
        passes += 1
      end
    end
    builder.finalize_program
    builder.program
  end

  # The colour of the door on pass +pass+ of color_beside_changing_door.
  def self.door_beside_color(pass) = [:green, :blue, :blue][pass % 3]

  # The square face (x 60 to 179, y 20 to 139) in one colour, white, lit by the shading at +light+.
  def self.lit_color_square(light:)
    builder = VBlank::Builder.new
    builder.instance_eval do
      screen :bitmap, tear_free: true
      shading :fade, colors: SHADES, levels: SHADE_LEVELS
      place :wall, shading: :fade do
        face point(-1.0, 1.0, 2.0), point(1.0, 1.0, 2.0), point(1.0, -1.0, 2.0), point(-1.0, -1.0, 2.0),
             color: :white, light: light
      end
      eye = viewer :eye, at: [0.0, 0.0, 0.0]
      game_loop do
        clear_screen :black
        draw_place :wall, seen_by: eye
      end
    end
    builder.finalize_program
    builder.program
  end

  # The tests of a face in one colour, kept once for each console's test of places.
  module OneColorFaceTests
    def test_a_face_in_one_colour_is_drawn_in_it_beside_a_face_showing_a_picture_close_and_at_a_slant
      [false, true].each do |data|
        played = game_player.run(PlaceGames.color_and_picture_floor(data: data), frames: 3)
        screen = played.screen
        how = data ? "from data" : "by calls"

        assert_block_of(shown(:red), screen, played[:x0], played[:y0], "the floor's left half, #{how}")
        assert_block_of(shown(:green), screen, played[:x2], played[:y2], "the far wall, #{how}")
        tiles = PlaceGames::TILE.map { |color| shown(color) }
        assert_includes tiles, screen.pixel(played[:x1], played[:y1]), "the floor's right half shows the tile, #{how}"
      end
    end

    def test_a_face_in_one_colour_keeps_it_while_the_door_beside_it_changes_pictures
      (2..8).each do |frames|
        played = game_player.run(PlaceGames.color_beside_changing_door, frames: frames)
        pass = played[:drawn]

        assert_equal shown(:red), played.screen.pixel(60, 80), "the face in one colour, pass #{pass}"
        assert_equal shown(PlaceGames.door_beside_color(pass)), played.screen.pixel(180, 80), "the door, pass #{pass}"
      end
    end

    def test_a_face_in_one_colour_is_lit_by_the_places_shading
      bright = game_player.run(PlaceGames.lit_color_square(light: 1.0), frames: 2).screen.pixel(119, 79)
      dim = game_player.run(PlaceGames.lit_color_square(light: 0.5), frames: 2).screen.pixel(119, 79)

      assert_equal shown(:white), bright
      assert_operator dim & 0x1F, :<, bright & 0x1F, "half light is darker"
      assert_operator dim & 0x1F, :>, 0, "and not black"
    end

    # The 5 by 5 pixels round +x+, +y+ are all +color+.
    private def assert_block_of(color, screen, x, y, what)
      block = (-2..2).flat_map { |down| (-2..2).map { |across| screen.pixel(x + across, y + down) } }
      assert_equal [color], block.uniq, "#{what}, round (#{x}, #{y})"
    end
  end

  # Spots that see the middle of the world at a slant, so that the edges faces share slant on the
  # screen too.
  SLANTED_EYES = Ractor.make_shareable([[2.0, 2.2, -3.4], [-2.5, 1.5, -3.0], [1.0, 3.5, -2.0], [3.0, 1.0, -2.0],
                                        [-1.5, 2.8, 3.0]])

  # A box or a disc in one colour, seen from +eye+.
  def self.plain_shape(shape, eye_at)
    builder = VBlank::Builder.new
    builder.instance_eval do
      screen :bitmap, tear_free: true
      place :thing do
        if shape == :box
          box size: [1.8, 1.4, 1.8], color: :green
        else
          disc radius: 1.2, height: 0.8, at: [0.0, -0.4, 0.0], color: :red
        end
      end
      eye = viewer :eye, at: eye_at
      eye.look_at 0.0, 0.0, 0.0
      game_loop do
        clear_screen :black
        draw_place :thing, seen_by: eye
      end
    end
    builder.finalize_program
    builder.program
  end

  # A floor that runs far ahead of the viewer, drawn with +perspective+, or with none given: its
  # left half shows the tile and its right half is one colour. With +changeable+, it is one face
  # showing a picture of one pixel, which the game points at the tile.
  def self.leaning_floor(perspective: nil, changeable: false)
    builder = VBlank::Builder.new
    builder.instance_eval do
      screen :bitmap, tear_free: true
      image :tile, width: 8, height: 8, data: PlaceGames::TILE
      image :dot, width: 1, height: 1, data: [:white]
      place :floor do
        if changeable
          pictures :tile
          face point(-1.5, -1.0, 8.0), point(1.5, -1.0, 8.0), point(1.5, -1.0, 1.6), point(-1.5, -1.0, 1.6),
               picture: :dot, on_picture: [[0, 0], [8, 0], [8, 8], [0, 8]]
        else
          face point(-1.5, -1.0, 8.0), point(0.0, -1.0, 8.0), point(0.0, -1.0, 1.6), point(-1.5, -1.0, 1.6),
               picture: :tile, on_picture: [[0, 0], [8, 0], [8, 8], [0, 8]]
          face point(0.0, -1.0, 8.0), point(1.5, -1.0, 8.0), point(1.5, -1.0, 1.6), point(0.0, -1.0, 1.6), color: :red
        end
      end
      eye = viewer :eye, at: [0.0, 0.0, 0.0]
      game_loop do
        clear_screen :black
        change_picture :floor, slot: :dot, to: :tile if changeable
        if perspective
          draw_place :floor, seen_by: eye, perspective: perspective
        else
          draw_place :floor, seen_by: eye
        end
      end
    end
    builder.finalize_program
    builder.program
  end

  # The tests of how `draw_place` lays pictures where the game names no `perspective:`: straight
  # for a place with no shading whose pictures are each one pixel, which has nothing to bend, and
  # in perspective for any other.
  module StraightDrawingTests
    BLACK = VBlank::Testing.shown(:black)

    def test_a_box_and_a_disc_in_one_colour_have_no_holes_inside_their_outline
      %i[box disc].each do |shape|
        PlaceGames::SLANTED_EYES.each do |eye|
          screen = game_player.run(PlaceGames.plain_shape(shape, eye), frames: 2).screen

          assert_equal 0, holes_in(screen), "#{shape} from #{eye}"
        end
      end
    end

    def test_a_place_with_a_picture_on_one_face_is_still_drawn_in_perspective
      assert_drawn_in_perspective(changeable: false)
    end

    def test_a_place_that_can_change_to_a_bigger_picture_is_still_drawn_in_perspective
      assert_drawn_in_perspective(changeable: true)
    end

    private def assert_drawn_in_perspective(changeable:)
      by_default, in_perspective, straight = [nil, :every_16_pixels, :none].map do |perspective|
        screen = game_player.run(PlaceGames.leaning_floor(perspective: perspective, changeable: changeable), frames: 2).screen
        (60...160).flat_map { |y| (0...240).map { |x| screen.pixel(x, y) } }
      end

      assert_equal in_perspective, by_default
      refute_equal straight, by_default
    end

    # The background pixels between the leftmost and the rightmost pixel of a shape in each row. A
    # box and a disc bulge nowhere inward, so any is a hole.
    private def holes_in(screen)
      drawn = 0
      holes = (20...140).sum do |y|
        row = (40...200).select { |x| screen.pixel(x, y) != BLACK }
        drawn += row.length
        row.empty? ? 0 : row.last - row.first + 1 - row.length
      end
      assert_operator drawn, :>, 500, "the shape is on the screen"
      holes
    end
  end

  # The tests that a face drawn through a window hugging it is the face drawn on the whole screen, cut
  # to the window, kept once for each console's test of places, which includes them.
  module WindowHuggingTests
    # The helpers below (WindowHugging) come with the tests.
    def self.included(test_class) = test_class.include(WindowHugging)

    # A face lying wholly outside its window is passed over before it is tested for which way it faces
    # or filled; one that reaches into the window by a pixel is not. So through a window that ends at
    # the face's last pixel, or a pixel past it, or begins there, the picture is the face drawn on the
    # whole screen, cut to the window, pixel for pixel.
    def test_a_window_hugging_a_face_shows_the_face_as_drawn_on_the_whole_screen
      refuse_unsupported_window_hugging!
      assert_windows_hugging_show_the_whole_screens_picture(:square)
    end

    # ...and the same for a face the near limit cuts, tested on the corners the cut made.
    def test_a_window_hugging_a_face_cut_at_the_near_limit_shows_the_face_as_drawn_on_the_whole_screen
      refuse_unsupported_window_hugging!
      assert_windows_hugging_show_the_whole_screens_picture(:side)
    end

    # Where a run cannot play these yet, a class including them says so here; by default every run can.
    private def refuse_unsupported_window_hugging! = nil
  end

  # What the window-hugging tests are made of: the windows hugging a face, and the comparison.
  module WindowHugging
    BLACK = VBlank::Testing.shown(:black)

    # The face named +shape+ in WINDOW_FACES, drawn on the whole screen and then through windows whose
    # edge is at its first or last pixel, or a pixel either side, on each side; through each window the
    # picture is the whole screen's, cut to it, pixel for pixel. The face's corners land part way into
    # a pixel, at a few turns and heights.
    private def assert_windows_hugging_show_the_whole_screens_picture(shape)
      [[0.3, 0.013], [2.6, -0.021], [-1.7, 0.047]].each do |spin, rise|
        whole = picture_of(game_player.run(PlaceGames.face_through_windows(shape, spin: spin, rise: rise), frames: 2).screen)
        windows = windows_hugging(whole)
        seen = {}
        player = game_player
        player.each_vblank { |frame| seen[frame] = picture_of(player.screen) }
        player.run(PlaceGames.face_through_windows(shape, spin: spin, rise: rise, windows: windows),
                   frames: windows.length * WINDOW_PASSES)

        windows.each_with_index do |window, k|
          frame = ((k + 1) * WINDOW_PASSES) - 1

          assert_equal cut_to(whole, window), seen.fetch(frame), "#{shape} turned #{spin}, #{rise} up, through #{window}"
        end
      end
    end

    # The windows hugging the face named +shape+ as the player draws it on the whole screen.
    private def windows_hugging_face(shape, spin:, rise:)
      windows_hugging(picture_of(game_player.run(PlaceGames.face_through_windows(shape, spin: spin, rise: rise), frames: 2).screen))
    end

    # Every pixel of the 240 by 160 the game is laid out for on +screen+, row by row.
    private def picture_of(screen) = (0...160).map { |y| (0...240).map { |x| screen.pixel(x, y) } }

    # +picture+ with every pixel outside +window+ black.
    private def cut_to(picture, window)
      left, top, right, bottom = window
      picture.each_with_index.map do |row, y|
        row.each_with_index.map { |color, x| x >= left && x < right && y >= top && y < bottom ? color : BLACK }
      end
    end

    # Windows whose edge is at the face's first or last pixel, or a pixel either side, on each side,
    # held to the screen; one that holds no pixel once held is left out.
    private def windows_hugging(picture)
      drawn = picture.each_with_index.flat_map { |row, y| row.each_index.filter_map { |x| [x, y] unless row[x] == BLACK } }
      left, right = drawn.map(&:first).minmax
      top, bottom = drawn.map(&:last).minmax
      windows = [-1, 0, 1].flat_map do |by|
        [[0, 0, left + by, 160], [right + 1 + by, 0, 240, 160], [0, 0, 240, top + by], [0, bottom + 1 + by, 240, 160]]
      end
      held = windows.map { |l, t, r, b| [l.clamp(0, 240), t.clamp(0, 160), r.clamp(0, 240), b.clamp(0, 160)] }
      held.uniq.reject { |l, t, r, b| l >= r || t >= b }
    end
  end

  # A face whose lowest corners land about half a pixel into row 119 of the PlayStation's screen:
  # a strip a whole wide, 55 wholes ahead of a viewer facing ahead, its lower edge a little over
  # eight sixteenths of a pixel above the middle row, 120. It is drawn through a window whose top
  # is row 119, so the only row of it inside the window is the one its lowest corners reach
  # halfway into. The game is the PlayStation's, since on the Advance no test passes over a face
  # outside its window (Console::Description#face_fill_skips_outside_window).
  def self.strip_reaching_into_window_row
    VBlank.game("STRIP", consoles: %i[ps1]) do
      screen :bitmap, tear_free: true
      image :tile, width: 8, height: 8, data: TILE
      place :wall do
        face point(-1.0, 1.0, 55.0), point(1.0, 1.0, 55.0), point(1.0, 0.18, 55.0), point(-1.0, 0.18, 55.0),
             picture: :tile, on_picture: [[0, 0], [8, 0], [8, 8], [0, 8]]
        # Far behind the viewer, so it draws nothing: it makes the place too big for the
        # PlayStation's maths chip, whose console then fills the strip by its statements.
        face point(-600.0, 1.0, -300.0), point(600.0, 1.0, -300.0), point(600.0, 0.25, -300.0),
             point(-600.0, 0.25, -300.0), picture: :tile, on_picture: [[0, 0], [8, 0], [8, 8], [0, 8]]
      end
      eye = viewer :eye, at: [0.0, 0.0, 0.0]
      game_loop do
        clear_screen :black
        draw_place :wall, seen_by: eye, window: [0, 119, 320, 240]
      end
    end.program
  end

  # The angles the second robot of moved_shapes turns left by, one a change, round and round: it
  # swings to 30 degrees left and back past nought to 30 right, with a fraction of a degree on the way.
  ROBOT_SPINS = Ractor.make_shareable([10.5, 19.5, -30.0, -30.0, 30.0])

  # One shape declared once, a square two wholes wide standing round its own middle, drawn twice
  # a pass at a position and facing the game works out (`draw_place ..., at:, facing:`), with the
  # viewer at the middle facing ahead. Five wholes ahead a whole is 24 pixels across.
  #
  # The first robot stands at x0 from -2 to -1.25 wholes, a quarter to the right every change: its
  # middle lands at x 72 to 90 and it is 48 pixels wide, facing as the place was declared. The
  # second stands 1.5 wholes right, its middle at x 156, turned about its own up arrow by the next
  # of ROBOT_SPINS every change: a robot held in a viewer of its own (`bot.turn`), its facing read
  # back with `bot.facing`. The gap between them, x 121 to 125, is never drawn.
  #
  # Each pass the top left corner of each robot is asked where it lands (`screen_spot` with the
  # same at: and facing:), kept in x0, y0 and x1, y1. +passes+ is how many passes each change
  # lasts. A drawing of the same shape that read the points the first one turned would draw the
  # second robot over the first.
  def self.moved_shapes(passes: 1)
    builder = VBlank::Builder.new
    builder.instance_eval do
      screen :bitmap, tear_free: true
      image :tile, width: 8, height: 8, data: TILE
      corner = nil
      place :robot do
        corner = point(-1.0, 1.0, 0.0)
        face corner, point(1.0, 1.0, 0.0), point(1.0, -1.0, 0.0), point(-1.0, -1.0, 0.0),
             picture: :tile, on_picture: [[0, 0], [8, 0], [8, 8], [0, 8]]
      end
      spins = table :robot_spins, ROBOT_SPINS, width: :word
      eye = viewer :eye, at: [0.0, 0.0, 0.0]
      bot = viewer :bot, at: [1.5, 0.0, 5.0]
      frame = 0
      across = -2.0
      spin = 0.0
      x0 = -1
      y0 = -1
      x1 = -1
      y1 = -1
      game_loop do
        if (frame % passes) == 0
          spin = spins[(frame / passes) % ROBOT_SPINS.length]
          bot.turn :left, by: spin
          across += 0.25
          across = -2.0 if across > -1.25
        end
        clear_screen :black
        stances = [{ at: [across, 0.0, 5.0] }, { at: bot.spot, facing: bot.facing }]
        stances.each { |stance| draw_place :robot, seen_by: eye, **stance }
        first = screen_spot(:robot, corner, seen_by: eye, **stances[0])
        x0 = first.x
        y0 = first.y
        second = screen_spot(:robot, corner, seen_by: eye, **stances[1])
        x1 = second.x
        y1 = second.y
        frame += 1
      end
    end
    builder.finalize_program
    builder.program
  end

  # +count+ places, each one square face showing the tile, laid out ten to a row ten wholes ahead,
  # drawn without perspective. Each place is its own drawing routine with its own words, so a game
  # of many places names many variables before the routine that fills a face.
  def self.many_places(count)
    builder = VBlank::Builder.new
    builder.instance_eval do
      screen :bitmap, tear_free: true
      image :tile, width: 8, height: 8, data: TILE
      count.times do |k|
        row, column = k.divmod(10)
        x = (2.0 * column) - 9.0
        y = 4.0 - (2.5 * row)
        place :"robot#{k}" do
          face point(x - 0.5, y + 0.5, 10.0), point(x + 0.5, y + 0.5, 10.0), point(x + 0.5, y - 0.5, 10.0),
               point(x - 0.5, y - 0.5, 10.0), picture: :tile, on_picture: [[0, 0], [8, 0], [8, 8], [0, 8]]
        end
      end
      eye = viewer :eye, at: [0.0, 0.0, 0.0]
      game_loop do
        clear_screen :black
        count.times { |k| draw_place :"robot#{k}", seen_by: eye, perspective: :none }
      end
    end
    builder.finalize_program
    builder.program
  end

  # The answer key for a moved shape: the same square drawn two ways, which must be the same picture.
  # The viewer looks along x (its right is -z), and the square stands at STANCE_SPOT turned a
  # quarter round so its right points up and its up points along z. With +moved+ the square is
  # declared round its own middle and drawn with at: and facing:; without, it is declared with its
  # points already where that puts them, worked out here, and drawn as a fixed place. Every arrow is
  # nought or one, so both ways work out the same numbers exactly, and a turn the wrong way round
  # draws a different picture. It is lit from its corners, through a window, in perspective.
  STANCE_SPOT = Ractor.make_shareable([4.0, 0.5, 0.25])
  STANCE_ARROWS = Ractor.make_shareable({ right: [0, 1, 0], up: [0, 0, 1], ahead: [1, 0, 0] })

  # Which of SHADES each quarter of the stance's picture is, top row first.
  QUARTER_SHADES = Ractor.make_shareable([[0, 1], [2, 0]])

  def self.stance_against_declared(moved:)
    corners = [[-1.0, 1.0, 0.0], [1.0, 1.0, 0.0], [1.0, -1.0, 0.0], [-1.0, -1.0, 0.0]]
    placed = corners.map do |local|
      STANCE_SPOT.each_index.map do |axis|
        STANCE_SPOT[axis] + STANCE_ARROWS.values.each_with_index.sum { |arrow, k| local[k] * arrow[axis] }
      end
    end
    builder = VBlank::Builder.new
    builder.instance_eval do
      screen :bitmap, tear_free: true
      # Three of the shading's colours in the picture's quarters, so a turn the wrong way round (a
      # mirror, or across the slant) shows in the picture as well as in where the corners land.
      quarters = (0...8).flat_map { |down| (0...8).map { |across| SHADES[QUARTER_SHADES[down / 4][across / 4]] } }
      image :quarters, width: 8, height: 8, data: quarters
      shading :fade, colors: SHADES, levels: SHADE_LEVELS
      place :robot, shading: :fade do
        points = (moved ? corners : placed).map { |x, y, z| point(x, y, z) }
        face(*points, picture: :quarters, on_picture: [[0, 0], [8, 0], [8, 8], [0, 8]], light: [0.2, 1.0, 0.6, 0.0])
      end
      eye = viewer :eye, at: [0.0, 0.0, 0.0], facing: { right: [0, 0, -1], up: [0, 1, 0], ahead: [1, 0, 0] }
      game_loop do
        clear_screen :black
        settings = { seen_by: eye, window: [30, 10, 200, 150], perspective: :every_pixel }
        settings = settings.merge(at: STANCE_SPOT, facing: STANCE_ARROWS) if moved
        draw_place :robot, **settings
      end
    end
    builder.finalize_program
    builder.program
  end

  # The answer key for a shape at the edge of the view. A shape drawn at a spot (`at:`) is first
  # tested as a ball round its points and passed over when wholly out of view; the test must never
  # pass over a shape that shows a pixel. So eight-sided shapes, a point SHAPE_REACH from the middle
  # along each arrow either way, stand at EDGE_SPOTS, each just inside, at or just past an edge of
  # the view, or at the near limit, by that reach: the nearest one comes to showing. Its points
  # touch the ball round them on every arrow, so the test has no room to spare there. With +moved+
  # one shape is declared round its own middle and drawn at each spot; without, each is a place of
  # its own declared where it stands, drawn as it was declared, which no test passes over. The
  # numbers are sums of fractions held exactly, so both ways turn every point to the same bits, and
  # the pictures must be the same. +sorted+ is what the moved shapes' lines ask of `sorted:`: false
  # draws their faces in the order the places declare them.
  SHAPE_REACH = 0.25
  EDGE_AHEAD = 3.0

  # A view 90 degrees across on the Advance's screen: at EDGE_AHEAD wholes ahead the screen's side
  # edges are EDGE_AHEAD wholes either side, and its top and bottom two thirds of that.
  def self.edge_spots
    across = EDGE_AHEAD
    up = EDGE_AHEAD * 160 / 240
    # Halves, quarters and so on, which a fraction holds exactly.
    nears = [1.0 / 128, 1.0 / 512, -1.0 / 512, -3.0 / 64]
    offsets = [-1.0 / 64, -1.0 / 256, 0.0, 1.0 / 256, 3.0 / 64]
    sides = offsets.flat_map do |offset|
      reach = SHAPE_REACH + offset
      [[across + reach, 0.5, EDGE_AHEAD], [-across - reach, -0.5, EDGE_AHEAD],
       [0.5, up + reach, EDGE_AHEAD], [-0.5, -up - reach, EDGE_AHEAD]]
    end
    sides + nears.map { |offset| [0.0, 0.0, VBlank::Builder::Places::NEAR - SHAPE_REACH + offset] }
  end
  EDGE_SPOTS = Ractor.make_shareable(edge_spots)

  # The points: right, left, up, down, ahead, behind; and the eight faces, one round each corner
  # of the space.
  EDGE_SHAPE_POINTS = Ractor.make_shareable([[SHAPE_REACH, 0.0, 0.0], [-SHAPE_REACH, 0.0, 0.0], [0.0, SHAPE_REACH, 0.0],
                                             [0.0, -SHAPE_REACH, 0.0], [0.0, 0.0, SHAPE_REACH], [0.0, 0.0, -SHAPE_REACH]])
  EDGE_SHAPE_FACES = Ractor.make_shareable([0, 1].product([2, 3], [4, 5]))

  def self.shapes_at_edges(moved:, sorted: true)
    builder = VBlank::Builder.new
    builder.instance_eval do
      screen :bitmap, tear_free: true
      image :tile, width: 8, height: 8, data: TILE
      shape = lambda do |name, middle|
        place name do
          points = EDGE_SHAPE_POINTS.map { |corner| point(*corner.zip(middle).map(&:sum)) }
          EDGE_SHAPE_FACES.each do |face_corners|
            face(*face_corners.map { |k| points[k] }, picture: :tile, on_picture: [[0, 0], [8, 0], [8, 8]])
          end
        end
      end
      if moved
        shape.call(:shape, [0.0, 0.0, 0.0])
      else
        EDGE_SPOTS.each_with_index { |spot, k| shape.call(:"shape#{k}", spot) }
      end
      eye = viewer :eye, at: [0.0, 0.0, 0.0]
      game_loop do
        clear_screen :black
        EDGE_SPOTS.each_with_index do |spot, k|
          next draw_place(:"shape#{k}", seen_by: eye, both_sides: true) unless moved

          draw_place(:shape, seen_by: eye, at: spot, both_sides: true, sorted: sorted)
        end
      end
    end
    builder.finalize_program
    builder.program
  end

  # The five points +spots+ ([x, y, z] each) of a place, each asked where it lands on the screen of
  # a viewer at the middle facing ahead, the answers kept in variables x0, y0 and behind0 to x4, y4
  # and behind4. A game cannot write to a variable it picks by number, so each is written out.
  def self.screen_spots(spots)
    raise ArgumentError, "screen_spots takes five points, and got #{spots.length}" unless spots.length == 5

    builder = VBlank::Builder.new
    builder.instance_eval do
      screen :bitmap, tear_free: true
      image :tile, width: 8, height: 8, data: TILE
      numbers = []
      place :marks do
        numbers.concat(spots.map { |x, y, z| point(x, y, z) })
        face point(-1.0, 1.0, 2.0), point(1.0, 1.0, 2.0), point(1.0, -1.0, 2.0),
             picture: :tile, on_picture: [[0, 0], [8, 0], [8, 8]]
      end
      eye = viewer :eye, at: [0.0, 0.0, 0.0]
      x0 = -1
      y0 = -1
      behind0 = -1
      x1 = -1
      y1 = -1
      behind1 = -1
      x2 = -1
      y2 = -1
      behind2 = -1
      x3 = -1
      y3 = -1
      behind3 = -1
      x4 = -1
      y4 = -1
      behind4 = -1
      game_loop do
        numbers.each_with_index do |number, k|
          spot = screen_spot(:marks, number, seen_by: eye)
          behind = 0
          behind = 1 if spot.behind?
          case k
          when 0 then x0, y0, behind0 = spot.x, spot.y, behind
          when 1 then x1, y1, behind1 = spot.x, spot.y, behind
          when 2 then x2, y2, behind2 = spot.x, spot.y, behind
          when 3 then x3, y3, behind3 = spot.x, spot.y, behind
          else x4, y4, behind4 = spot.x, spot.y, behind
          end
        end
      end
    end
    builder.finalize_program
    builder.program
  end

  # Two faces, a square and a triangle, side by side, each with a picture of its own.
  # +starting_over+ declares them in a part the game puts back as declared on every pass, so
  # what each face shows is what the place declared, however it got there.
  def self.two_faces(starting_over: false)
    builder = VBlank::Builder.new
    builder.instance_eval do
      screen :bitmap, tear_free: true
      part :play if starting_over
      image :tile, width: 8, height: 8, data: TILE
      image(:stripes, "r" => :red, "w" => :white) { "rw\nrw\n" }
      place :pair do
        a = point(-3.0, 1.0, 4.0)
        b = point(-1.0, 1.0, 4.0)
        c = point(-1.0, -1.0, 4.0)
        d = point(-3.0, -1.0, 4.0)
        e = point(1.0, 1.0, 4.0)
        f = point(3.0, -1.0, 4.0)
        g = point(1.0, -1.0, 4.0)
        face a, b, c, d, picture: :tile, on_picture: [[0, 0], [8, 0], [8, 8], [0, 8]]
        face e, f, g, picture: :stripes, on_picture: [[0, 0], [16, 16], [0, 16]]
      end
      eye = viewer :eye, at: [0.0, 0.0, 0.0]
      game_loop do
        clear_screen :black
        draw_place :pair, seen_by: eye, both_sides: false
        start_over :play if starting_over
      end
    end
    builder.finalize_program
    builder.program
  end

  # The three pictures a door goes through, a colour each, and the order the game shows them in: a
  # number not one of the place's pictures (-1) is passed over, so the door stays blue for it.
  DOOR_COLORS = Ractor.make_shareable(%i[red green blue])
  DOOR_STEPS = Ractor.make_shareable([0, 1, 2, -1])

  # A door on the left and a wall of the tile on the right. Every +passes+ passes the game points the
  # door's slot at the next picture of DOOR_STEPS (red, green, blue, then a number it passes over),
  # worked out as it runs; the wall's slot is never changed. The pass the door showed is kept in
  # `drawn`, so a test can say which colour the screen should show.
  # +named+ instead points the slot once, before the loop, at the picture named :door2 (blue).
  def self.changing_door(passes: 3, named: false)
    builder = VBlank::Builder.new
    builder.instance_eval do
      screen :bitmap, tear_free: true
      image :tile, width: 8, height: 8, data: TILE
      DOOR_COLORS.each_with_index do |color, k|
        image(:"door#{k}", "#" => color) { "##\n##\n" }
      end
      hall = place :hall do
        pictures :door0, :door1, :door2
        face point(-3.0, 1.0, 4.0), point(-1.0, 1.0, 4.0), point(-1.0, -1.0, 4.0), point(-3.0, -1.0, 4.0),
             picture: :door0, on_picture: [[0, 0], [2, 0], [2, 2], [0, 2]]
        face point(1.0, 1.0, 4.0), point(3.0, 1.0, 4.0), point(3.0, -1.0, 4.0), point(1.0, -1.0, 4.0),
             picture: :tile, on_picture: [[0, 0], [8, 0], [8, 8], [0, 8]]
      end
      steps = table :door_steps, DOOR_STEPS, width: :word
      eye = viewer :eye, at: [0.0, 0.0, 0.0]
      pass = 0
      drawn = -1
      change_picture :hall, slot: :door0, to: :door2 if named
      game_loop do
        unless named
          step = steps[(pass / passes) % DOOR_STEPS.length]
          change_picture :hall, slot: :door0, to: step + hall.picture_number(:door0)
        end
        clear_screen :black
        draw_place :hall, seen_by: eye
        drawn = pass
        pass += 1
      end
    end
    builder.finalize_program
    builder.program
  end

  # The points and faces of a small lit place, as a game reads them from a level file: a square of
  # the tile on the left, lit brighter on its right, a white triangle sharing its right edge, picture
  # 0 by number, and a white floor reaching behind the viewer, cut at the near limit.
  DATA_POINTS = Ractor.make_shareable([[-3.0, 1.0, 4.0], [-1.0, 1.0, 4.0], [-1.0, -1.0, 4.0], [-3.0, -1.0, 4.0],
                                       [2.0, -1.0, 4.0], [-2.0, -1.0, 1.0], [2.0, -1.0, -1.0], [-2.0, -1.0, -1.0]])
  DATA_FACES = Ractor.make_shareable(
    [{ points: [0, 1, 2, 3], picture: :tile, on_picture: [[0, 0], [8, 0], [8, 8], [0, 8]], light: [0.3, 1.0, 1.0, 0.3] },
     { points: [1, 4, 2], picture: 0, on_picture: [[0, 0], [8, 8], [0, 8]], light: 0.6 },
     { points: [5, 4, 6, 7], picture: :white, on_picture: [[0, 0], [8, 0], [8, 32], [0, 32]],
       light: [1.0, 0.5, 0.0, 0.2] }]
  )

  # The place of DATA_POINTS and DATA_FACES, declared by data (+data+) or by `point` and `face`
  # calls with the same numbers, lit and drawn in perspective: the same place, so the same picture.
  # The data comes as a level file gives it, read as JSON, so its pictures are named by strings.
  def self.declared_by_data(data:)
    builder = VBlank::Builder.new
    builder.instance_eval do
      screen :bitmap, tear_free: true
      image :tile, width: 8, height: 8, data: TILE
      image :white, width: 8, height: 8, data: Array.new(64, SHADES[0])
      shading :fade, colors: SHADES, levels: SHADE_LEVELS
      if data
        level = JSON.parse(JSON.generate({ points: DATA_POINTS, faces: DATA_FACES, pictures: %w[white] }),
                           symbolize_names: true)
        place :level, shading: :fade, **level
      else
        place :level, shading: :fade do
          pictures :white
          numbers = DATA_POINTS.map { |x, y, z| point(x, y, z) }
          DATA_FACES.each do |shown|
            face(*shown[:points].map { |k| numbers[k] }, picture: shown[:picture] == 0 ? :white : shown[:picture],
                                                          on_picture: shown[:on_picture], light: shown[:light])
          end
        end
      end
      eye = viewer :eye, at: [0.0, 0.0, 0.0]
      game_loop do
        clear_screen :black
        draw_place :level, seen_by: eye, perspective: :every_8_pixels
      end
    end
    builder.finalize_program
    builder.program
  end

  # A floor of about a thousand faces, as a level file gives a mine: BIG_FLOOR_SIDE points each way,
  # one whole apart, a whole below a viewer standing over its middle a quarter of the way in, so
  # about half its faces are behind the viewer or beside the view. Each face shows the tile.
  BIG_FLOOR_SIDE = 32
  BIG_FLOOR_FACES = (BIG_FLOOR_SIDE - 1) * (BIG_FLOOR_SIDE - 1)

  def self.big_floor_data
    side = BIG_FLOOR_SIDE
    points = (0...side).flat_map { |row| (0...side).map { |col| [col - (side / 2) + 0.5, -1.0, row - (side / 4) + 0.5] } }
    faces = (0...(side - 1)).flat_map do |row|
      (0...(side - 1)).map do |col|
        near = (row * side) + col
        far = near + side
        { points: [far, far + 1, near + 1, near], picture: :tile, on_picture: [[0, 0], [8, 0], [8, 8], [0, 8]] }
      end
    end
    { points: points, faces: faces }
  end

  # The floor drawn every pass in perspective +perspective+.
  def self.big_floor(perspective: :every_8_pixels)
    level = big_floor_data
    builder = VBlank::Builder.new
    builder.instance_eval do
      screen :bitmap, tear_free: true
      image :tile, width: 8, height: 8, data: TILE
      place :floor, **level
      eye = viewer :eye, at: [0.0, 0.0, 0.0]
      game_loop do
        clear_screen :black
        draw_place :floor, seen_by: eye, perspective: perspective
      end
    end
    builder.finalize_program
    builder.program
  end

  # Two discs under a shading with a picture on top, seen from above and in front, the game adding
  # light to one of their points. With +sorted+ each waits to be drawn farthest first and keeps a
  # copy of that light; without, each is drawn where the game writes it.
  def self.shaded_discs_given_light(sorted:)
    builder = VBlank::Builder.new
    builder.instance_eval do
      screen :bitmap, tear_free: true
      image :tile, width: 8, height: 8, data: PlaceGames::TILE
      shading :fade, colors: PlaceGames::SHADES, levels: PlaceGames::SHADE_LEVELS
      thing = place(:thing, shading: :fade) { disc radius: 1.0, height: 0.6, picture: :tile, color: :white }
      eye = viewer :eye, at: [0.0, 3.5, -3.5]
      eye.turn :down, by: 45
      game_loop do
        clear_screen :black
        thing.point_lights[0] = 0.5
        draw_place :thing, seen_by: eye, at: [-1.3, 0.0, 0.0], sorted: sorted
        draw_place :thing, seen_by: eye, at: [1.3, 0.0, 0.0], sorted: sorted
      end
    end
    builder.finalize_program
    builder.program
  end

  # The colour the door shows on pass +pass+ of changing_door(passes:): the step's own, or for a
  # step passed over, the last one shown before it.
  def self.door_color(pass, passes: 3)
    k = (pass / passes) % DOOR_STEPS.length
    k -= 1 while DOOR_STEPS[k].negative?
    DOOR_COLORS[DOOR_STEPS[k]]
  end
end
