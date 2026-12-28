# frozen_string_literal: true

require "test_helper"
require "pack_place_games"

# A face showing its picture once never shows the picture's first row or column past its far
# edge, on the cartridge's own picture in Beetle PSX. The chip rounds a picture's place to the
# nearest texel, so a corner naming the picture's size reaches it on the face's last pixels, and
# the texture window brings that round to the first one (psx-spx, "GPU Texture Window").
class TestPS1FarEdge < Minitest::Test
  PS1 = VBlank::IR::Backends::PS1

  FIRST_ROW = 0x03E0     # green
  FIRST_COLUMN = 0x001F  # red
  REST = 0x7C00          # blue

  # A square two wholes to each side, facing the viewer.
  SQUARE = Ractor.make_shareable([[-1.0, 1.0, 0.0], [1.0, 1.0, 0.0], [1.0, -1.0, 0.0], [-1.0, -1.0, 0.0]])

  # A floor under the viewer from four wholes ahead to two behind, so the near limit cuts it.
  # Its picture is turned half round: the first row is behind the viewer and the first column is
  # its right side, so the far edges are its far end and its left side.
  FLOOR = Ractor.make_shareable([[1.0, -1.0, -2.0], [-1.0, -1.0, -2.0], [-1.0, -1.0, 4.0], [1.0, -1.0, 4.0]])

  # A picture of +side+ by +side+ whose first row and first column are of colours of their own.
  def self.picture(side)
    Array.new(side * side) do |k|
      down, across = k.divmod(side)
      next FIRST_ROW if down.zero?

      across.zero? ? FIRST_COLUMN : REST
    end
  end

  # One face of +points+ showing a picture of +side+ laid +times+ each way, seen from +from+ with
  # the viewer turned +degrees+ to the left, drawn with +perspective+.
  def self.game(side:, from:, points: SQUARE, degrees: 0, perspective: :every_16_pixels, times: 1)
    across = side * times
    on_picture = [[0, 0], [across, 0], [across, across], [0, across]]
    pixels = picture(side)
    VBlank.game("FAR EDGE", consoles: %i[ps1]) do
      screen :bitmap, tear_free: true
      image :tile, width: side, height: side, data: pixels
      place :shape, points: points, faces: [{ points: [0, 1, 2, 3], picture: :tile, on_picture: on_picture }]
      eye = viewer :eye, at: from
      eye.turn :left, by: degrees * Math::PI / 180 unless degrees.zero?
      game_loop do
        clear_screen :black
        draw_place :shape, seen_by: eye, perspective: perspective
      end
    end
  end

  # The gallery's pictures, and FILLERS more that only faces behind the viewers show. Every one
  # has more colours than a table holds. The fillers are the taller, so they are placed first:
  # they fill a row of video memory and start the next, and the gallery's lie after them, away
  # from their page's corner across and down.
  GALLERY = 12
  GALLERY_SIDE = 32
  FILLERS = 11
  FILLER_SIDE = 64

  # A picture whose first row and first column are of colours of their own, and every other
  # texel a colour no other texel of any gallery picture has: a corner read one texel off, or
  # from the wrong place in video memory, shows.
  def self.marked(n)
    picture(GALLERY_SIDE).each_with_index.map do |colour, k|
      colour == REST ? 0x4000 + (n * GALLERY_SIDE * GALLERY_SIDE) + k : colour
    end
  end

  # +GALLERY+ squares, each showing a picture of its own once: nine stand in three rows of three,
  # and three lie under the near viewer as floor. From far off the faces are whole and on the
  # screen; from near they run off their window's edges, and the near limit cuts the floor.
  # +lit+ shades them; +slow+ puts the fillers so far behind that the place is too big for the
  # maths chip's loop, and the processor draws every face itself. +near+ is the far viewer's near
  # limit: put far out, it crosses the floor where the screen shows it, so that pieces crossing it
  # are seen.
  def self.gallery(perspective:, lit: false, slow: false, near: nil)
    far_near = { near: near }.compact
    points = []
    behind = slow ? -400.0 : -20.0
    faces = Array.new(GALLERY + FILLERS) do |n|
      row, column = n.divmod(3)
      left = -1.65 + (column * 1.1)
      corners = if n >= GALLERY
                  [[left, 1.0, behind], [left + 1.0, 1.0, behind], [left + 1.0, 0.0, behind], [left, 0.0, behind]]
                elsif row < 3
                  top = 1.6 - (row * 1.1)
                  [[left, top, 0.0], [left + 1.0, top, 0.0], [left + 1.0, top - 1.0, 0.0], [left, top - 1.0, 0.0]]
                else
                  [[left, -1.7, -0.2], [left + 1.0, -1.7, -0.2], [left + 1.0, -1.7, -6.0], [left, -1.7, -6.0]]
                end
      points.concat(corners)
      side = n < GALLERY ? GALLERY_SIDE : FILLER_SIDE
      face = { points: Array.new(4) { |k| (n * 4) + k }, picture: :"tile#{n}",
               on_picture: [[0, 0], [side, 0], [side, side], [0, side]] }
      lit ? face.merge(light: [0.9, 0.3, 0.6, 1.0]) : face
    end
    pictures = Array.new(GALLERY) { |n| [GALLERY_SIDE, marked(n)] } +
               Array.new(FILLERS) { |n| [FILLER_SIDE, Array.new(FILLER_SIDE**2) { |k| (k + (n * 2011)) & 0x7FFF }] }
    VBlank.game("GALLERY", consoles: %i[ps1]) do
      screen :bitmap, tear_free: true
      pictures.each_with_index { |(side, data), n| image :"tile#{n}", width: side, height: side, data: data }
      shading :fade, colors: [0x7FFF, 0x0000], levels: Array.new(8) { [1, 1] } if lit
      place :gallery, points: points, faces: faces, shading: (:fade if lit)
      far = viewer :far, at: [0.3, 0.0, -6.0]
      near = viewer :near, at: [0.2, -0.4, -1.3]
      near.turn :left, by: 0.3
      game_loop do
        clear_screen :black
        inside(0, 0, 160, 240) { draw_place :gallery, seen_by: far, perspective: perspective, **far_near }
        inside(160, 0, 160, 240) { draw_place :gallery, seen_by: near, perspective: perspective }
      end
    end
  end

  EVERY_WAY = Ractor.make_shareable([{ perspective: :every_16_pixels }, { perspective: :none },
                                     { perspective: :every_16_pixels, lit: true }, { perspective: :none, lit: true },
                                     { perspective: :every_16_pixels, near: 4.0 },
                                     { perspective: :every_16_pixels, near: 4.0, lit: true }])

  # The model reads each picture from its own corner and the cartridge from where it lies in
  # video memory, so one corner sent without that would show. The maths chip's loop sends a
  # whole face from records made by the build, cuts a near one into pieces itself, and hands a
  # piece that crosses the near limit to the processor.
  def test_the_loop_draws_pictures_anywhere_in_video_memory_as_the_rules_say
    program = self.class.gallery(perspective: :every_16_pixels).program(console: :ps1)

    assert_equal GALLERY + FILLERS, PS1::PlaceFaces.new(program).bordered_pictures.length
    EVERY_WAY.each { |way| PS1::CheckedRun.new.run(self.class.gallery(**way).program(console: :ps1), frames: 3) }
  end

  # The processor sends a face from its own corners, as four-cornered cells, or as a fan of a
  # piece's corners, each by a routine of its own.
  def test_the_processor_draws_pictures_anywhere_in_video_memory_as_the_rules_say
    EVERY_WAY.each do |way|
      program = self.class.gallery(**way, slow: true).program(console: :ps1)

      refute PS1::PlaceFaces.new(program).takes_any?, "the loop draws none of it"
      PS1::CheckedRun.new.run(program, frames: 3)
    end
  end

  # A picture of +across+ by +down+, every texel a colour of its own, +n+ setting it apart.
  def self.patterned(across, down, n)
    Array.new(across * down) { |k| 1 + (n * 1100) + (k % 1100) }
  end

  # Faces of pictures kept either way, each in a place of the screen of its own: :once and :most
  # are shown once, :twice repeated, :both once by one face and twice by the next, :page fills
  # a texture page across, :wide and :tall are longer than a border is kept for, :down is
  # repeated down alone, and :behind is laid from before its first column and row. A changes the
  # picture :door's first face shows from :changed, shown once, to :other, which its second
  # face repeats.
  def self.borders_game
    once = [[0, 0], [8, 0], [8, 8], [0, 8]]
    twice = [[0, 0], [16, 0], [16, 8], [0, 8]]
    faces = [[:once, once], [:twice, twice], [:both, once], [:both, twice],
             [:most, [[0, 0], [64, 0], [64, 64], [0, 64]]], [:page, [[0, 0], [256, 0], [256, 8], [0, 8]]],
             [:wide, [[0, 0], [128, 0], [128, 8], [0, 8]]], [:tall, [[0, 0], [8, 0], [8, 128], [0, 128]]],
             [:down, [[0, 0], [16, 0], [16, 32], [0, 32]]], [:behind, [[-16, 0], [0, 0], [0, 16], [-16, 16]]]]
    sizes = { once: [8, 8], twice: [8, 8], both: [8, 8], changed: [8, 8], other: [8, 8], most: [64, 64],
              page: [256, 8], wide: [128, 8], tall: [8, 128], down: [16, 16], behind: [16, 16] }
    pictures = sizes.each_with_index.map { |(name, (across, down)), n| [name, across, down, patterned(across, down, n)] }
    square = lambda do |n|
      row, column = n.divmod(4)
      left = -2.2 + (column * 1.1)
      top = 1.6 - (row * 1.1)
      [[left, top, 0.0], [left + 1.0, top, 0.0], [left + 1.0, top - 1.0, 0.0], [left, top - 1.0, 0.0]]
    end
    shown = faces.each_with_index.map do |(picture, on_picture), n|
      { points: Array.new(4) { |k| (n * 4) + k }, picture: picture, on_picture: on_picture }
    end
    shown_points = Array.new(faces.length) { |n| square.call(n) }.flatten(1)
    door_points = square.call(faces.length) + square.call(faces.length + 1)
    VBlank.game("BORDERS", consoles: %i[ps1]) do
      screen :bitmap, tear_free: true
      pictures.each { |name, across, down, data| image name, width: across, height: down, data: data }
      place :shape, points: shown_points, faces: shown
      place :door, points: door_points, pictures: %i[changed other],
                   faces: [{ points: [0, 1, 2, 3], picture: :changed, on_picture: once },
                           { points: [4, 5, 6, 7], picture: :other, on_picture: twice }]
      eye = viewer :eye, at: [0.0, 0.0, -4.0]
      game_loop do
        clear_screen :black
        change_picture :door, slot: :changed, to: :other if pressed(:a)
        draw_place :shape, seen_by: eye, perspective: :none
        draw_place :door, seen_by: eye, perspective: :none
      end
    end
  end

  # A picture keeps the texture window where a face repeats it, where the game changes a picture
  # a face of its place shows, and where it is longer than a border is kept for.
  def test_only_a_small_picture_shown_once_is_kept_with_a_border
    rules = PS1::PlaceFaces.new(self.class.borders_game.program(console: :ps1))

    assert_equal %i[most once], rules.bordered_pictures.to_a.sort
  end

  def test_pictures_kept_either_way_are_drawn_as_the_rules_say
    run = PS1::CheckedRun.new
    run.input_each_frame { |frame| frame == 2 ? [:a] : [] }
    run.run(self.class.borders_game.program(console: :ps1), frames: 5)
  end

  # A data pack's picture is kept like any other where the place's faces are written in Ruby.
  def test_a_data_packs_pictures_are_kept_with_a_border
    Dir.mktmpdir do |folder|
      program = self.class.pack_pictured_game(folder)

      assert_equal %i[moss rock], PS1::PlaceFaces.new(program).bordered_pictures.to_a.sort
      PS1::CheckedRun.new.run(program, frames: 3)
    end
  end

  def self.pack_pictured_game(folder)
    from = PackPlaceGames.original(folder)
    corners = [[0, 0], [8, 0], [8, 8], [0, 8]]
    builder = VBlank::Builder.new
    builder.instance_eval do
      pack = PackPlaceGames.room_pack(self, from)
      screen :bitmap, tear_free: true
      image :rock, width: 8, height: 8, colors: pack[:palette], places: pack[:walls].pixels(0, 64)
      image :moss, width: 8, height: 8, colors: pack[:palette], places: pack[:walls].pixels(64, 64)
      place :room, points: PackPlaceGames::POINTS.first(6), pictures: %i[rock moss],
                   faces: [{ points: [0, 1, 2, 3], picture: :rock, on_picture: corners },
                           { points: [3, 2, 5, 4], picture: :moss, on_picture: corners }]
      eye = viewer :eye, at: [0.0, 0.25, -0.5]
      game_loop do
        clear_screen :black
        draw_place :room, seen_by: eye, both_sides: true
      end
    end
    builder.finalize_program
    builder.program
  end

  # Pictures of 64 by 64 and more colours than a table holds: more than video memory holds with a
  # copied column and row each, and fewer than it holds without.
  CROWD = 70

  def self.crowded_game
    pictures = Array.new(CROWD) { |n| Array.new(64 * 64) { |k| (k + (n * 401)) & 0x7FFF } }
    corners = [[0, 0], [64, 0], [64, 64], [0, 64]]
    faces = Array.new(CROWD) do |n|
      { points: n.zero? ? [0, 1, 2, 3] : [4, 5, 6, 7], picture: :"tile#{n}", on_picture: corners }
    end
    behind = SQUARE.map { |x, y, _| [x, y, -20.0] }
    VBlank.game("CROWD", consoles: %i[ps1]) do
      screen :bitmap, tear_free: true
      pictures.each_with_index { |data, n| image :"tile#{n}", width: 64, height: 64, data: data }
      place :crowd, points: SQUARE + behind, faces: faces
      eye = viewer :eye, at: [0.0, 0.0, -4.0]
      game_loop do
        clear_screen :black
        draw_place :crowd, seen_by: eye
      end
    end
  end

  # The borders are dropped rather than the game refused.
  def test_a_game_whose_pictures_fit_only_without_borders_is_built_without_them
    program = self.class.crowded_game.program(console: :ps1)
    run = PS1::CheckedRun.new
    run.run(program, frames: 3)

    refute run.build(program).built.picture_borders
    assert_match(/no copy .* video memory/, logged { PS1.new.build(program) })

    kept = nil
    said = logged { kept = PS1.new.build(self.class.borders_game.program(console: :ps1)) }

    assert kept.built.picture_borders
    refute_match(/face pictures/, said)
  end

  # Sixty pictures, whose copies take several of the 2K blocks a program starts on, and a list of
  # +capacity+ numbers, which takes main memory and no time to build.
  def self.listed_game(capacity)
    pictures = Array.new(60) { |n| Array.new(64 * 64) { |k| 1 + ((k + n) % 200) } }
    corners = [[0, 0], [64, 0], [64, 64], [0, 64]]
    faces = Array.new(60) { |n| { points: [0, 1, 2, 3], picture: :"tile#{n}", on_picture: corners } }
    VBlank.game("LISTED", consoles: %i[ps1]) do
      screen :bitmap, tear_free: true
      pictures.each_with_index { |data, n| image :"tile#{n}", width: 64, height: 64, data: data }
      place :crowd, points: SQUARE, faces: faces
      filler = list :filler, capacity: capacity
      eye = viewer :eye, at: [0.0, 0.0, -4.0]
      game_loop do
        filler.push(1) if pressed(:a)
        clear_screen :black
        draw_place :crowd, seen_by: eye
      end
    end
  end

  # More numbers than fit beside the program, borders or not.
  TOO_MANY_NUMBERS = 450_000

  # The copies take main memory too, in the program. The list is sized from the refusal of one far
  # too long, to where the game fits only without them.
  def test_a_game_that_fits_main_memory_only_without_borders_is_built_without_them
    build = ->(capacity) { PS1.new.build(self.class.listed_game(capacity).program(console: :ps1)) }
    refusal = assert_raises(PS1::Linker::TooBig) { build.call(TOO_MANY_NUMBERS) }
    over = Integer(refusal.message[/(\d+) bytes too many/, 1])
    fits = TOO_MANY_NUMBERS - ((over + PS1::Memory::PROGRAM_BLOCK) / 4)

    built = nil
    said = logged { built = build.call(fits) }

    refute built.built.picture_borders
    assert_match(/no copy .* main memory/, said)
  end

  # What the build logs while the block runs.
  private def logged
    was = VBlank.logger
    VBlank.logger = VBlank::Logger.new(out = StringIO.new, level: :info)
    yield
    out.string
  ensure
    VBlank.logger = was
  end

  # Each painted pixel of +game+'s picture as [x, y, colour].
  private def painted(**settings)
    screen = PS1::HeadlessRun.new.run(self.class.game(**settings).program(console: :ps1), frames: 3).screen
    found = Array.new(240) { |y| Array.new(320) { |x| [x, y, screen.pixel(x, y).to_i] } }.flatten(1)
    found.reject { |_, _, colour| colour.zero? }
  end

  # The painted pixels of the first row's colour in the lower half of what +pixels+ cover, and of
  # the first column's in the right half.
  private def past_far_edges(pixels)
    xs = pixels.map(&:first)
    ys = pixels.map { |pixel| pixel[1] }
    low = pixels.count { |_, y, colour| colour == FIRST_ROW && y > (ys.min + ys.max) / 2 }
    right = pixels.count { |x, _, colour| colour == FIRST_COLUMN && x > (xs.min + xs.max) / 2 }
    { first_row: low, first_column: right }
  end

  NOTHING_PAST = { first_row: 0, first_column: 0 }.freeze

  # Square on and at a slant, near and far, straight and in perspective, small and large pictures.
  def test_a_face_shows_no_first_row_or_column_past_its_far_edge
    sides_and_views = [[8, 4.0, 0], [32, 4.0, 0], [32, 2.0, 0], [64, 1.2, 0], [32, 4.0, 25], [32, 1.6, 30], [8, 2.0, 40]]
    sides_and_views.product(%i[every_16_pixels none]).each do |(side, ahead, degrees), perspective|
      pixels = painted(side: side, from: [0.0, 0.0, -ahead], degrees: degrees, perspective: perspective)
      what = "#{side} square, #{ahead} ahead, turned #{degrees}, #{perspective}"

      assert_operator pixels.count { |_, _, colour| colour == REST }, :>, 100, "#{what}: the face shows"
      assert_equal NOTHING_PAST, past_far_edges(pixels), what
    end
  end

  # A floor the near limit cuts, its first row behind the viewer, so none of that colour shows,
  # and none of the first column's left of its middle.
  def test_a_cut_face_shows_no_first_row_or_column_past_its_far_edge
    %i[every_16_pixels none].each do |perspective|
      pixels = painted(side: 8, from: [0.0, 0.0, 0.0], points: FLOOR, perspective: perspective)
      xs = pixels.map(&:first)
      left = pixels.count { |x, _, colour| colour == FIRST_COLUMN && x < (xs.min + xs.max) / 2 }

      assert_operator pixels.count { |_, _, colour| colour == REST }, :>, 100, "#{perspective}: the floor shows"
      assert_equal 0, pixels.count { |_, _, colour| colour == FIRST_ROW }, perspective.to_s
      assert_equal 0, left, perspective.to_s
    end
  end

  # A picture laid twice across a face comes round in the middle of it, as it must.
  def test_a_picture_laid_twice_across_a_face_comes_round_in_the_middle
    pixels = painted(side: 32, from: [0.0, 0.0, -4.0], times: 2)
    ys = pixels.map { |pixel| pixel[1] }
    middle = (ys.min + ys.max) / 2

    assert(pixels.any? { |_, y, colour| colour == FIRST_ROW && (y - middle).abs <= 2 })
  end
end
