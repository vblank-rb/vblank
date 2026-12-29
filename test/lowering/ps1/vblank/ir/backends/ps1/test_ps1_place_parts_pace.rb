# frozen_string_literal: true

require "test_helper"
require "stringio"
require "place_games"
require "lowering/ps1/vblank/ir/backends/ps1/test_ps1_place_floor_pace"
require "lowering/ps1/vblank/ir/backends/ps1/test_ps1_shape_ring_pace"
require "lowering/ps1/vblank/ir/backends/ps1/test_ps1_many_rooms_pace"

# Where the PlayStation's time goes as it draws a place, part by part, measured in Beetle PSX: the
# processor's cycles at each address of the program (the emulator's count), gathered by the routine
# the address is in, and set against the faces filled, which the interpreter counts over the same
# passes. The parts of a drawing are:
#
# - +turning+: the point routine, which turns a corner's point to the viewer and puts it on the screen.
# - +dividing+: rt_div_fix, which putting a point on the screen calls, and cutting a face at the near
#   limit.
# - +choosing+: the place's other routines, which go through the faces, read their corners, pass over
#   the ones that draw nothing and cut at the near limit.
# - +filling+: the runtime's face routines, which clip to the screen, cut into squares in perspective
#   and send to the graphics chip, and the list of drawing commands sent to the chip, their waits on
#   the chip included. So is all of a near face in perspective cut into pieces
#   (PS1::Runtime::PlacePieces).
#
# `screen_spot` draws nothing and is counted apart, and so is the game's own code.
module PS1PlaceParts
  DRAWING = %i[turning dividing choosing filling].freeze
  PARTS = [*DRAWING, :spot, :game, :waiting, :other].freeze

  # +cycles+ a pass by part, +faces+ filled a pass and +frames+ a pass takes.
  Measured = Data.define(:cycles, :faces, :frames) do
    def drawing = cycles.values_at(*DRAWING).sum
    def per_face(part) = cycles.fetch(part) / faces

    # How many faces the processor's time in one frame draws.
    def faces_in_frame = VBlank::Console::PLAYSTATION.cycles_a_frame * faces / drawing

    # What a game's drawings cost, where +other+ is the same game drawing nothing: the difference
    # between the two. The statements a drawing writes where the game draws (a list of faces gone
    # through, a window set) are in the game's own routine, so they are counted as choosing here.
    def without(other)
      added = cycles.to_h { |part, spent| [part, spent - other.cycles.fetch(part)] }
      added[:choosing] += added.fetch(:game)
      added[:game] = 0.0
      with(cycles: added)
    end
  end

  # A face filler that counts the faces the interpreter hands it and paints nothing.
  class FaceCounter
    attr_reader :faces

    def initialize = @faces = 0
    def fill_face(*, **) = @faces += 1
  end

  # The passes run before any is measured.
  SETTLE = 4

  module_function

  def measure(game, passes:, settings: {})
    rom = game.build_rom(console: :ps1, settings: settings, out: StringIO.new, err: StringIO.new, profile: false)
    spent, frames = processor_time(rom, passes)
    cycles = PARTS.to_h { |part| [part, 0.0] }
    labels = rom.built.code.map { |label, address| [address, label] }.sort
    spent.each { |address, time| cycles[part_of(label_before(labels, address))] += time.fdiv(passes) }
    Measured.new(cycles: cycles, faces: faces_filled(game, passes, settings), frames: frames.fdiv(passes))
  end

  # The emulator's count at each address over +passes+ passes of +rom+, and the frames they took.
  def processor_time(rom, passes)
    VBlank::Diagnostics::Emulator.load_ps1!
    counted = rom.built.waits_counted_at
    VBlank::Diagnostics::Emulator.with_cartridge(rom, file_name: VBlank::Diagnostics::PS1Profiler::FILE_NAME) do |core|
      core.run_frame while core.ram_read32(counted) <= SETTLE
      first = core.ram_read32(counted)
      core.take_processor_time # the first ask starts the count
      spent = Hash.new(0)
      frames = 0
      while core.ram_read32(counted) < first + passes
        core.run_frame
        frames += 1
        core.take_processor_time.each { |address, time| spent[address] += time }
      end
      [spent, frames]
    end
  end

  def faces_filled(game, passes, settings)
    counter = FaceCounter.new
    program = game.program(console: :ps1, settings: settings)
    VBlank::IR::Backends::Reference.new.fill_faces_with(counter).run(program, frames: passes)
    counter.faces.fdiv(passes)
  end

  def label_before(labels, address)
    at = (labels.bsearch_index { |start, _| start > address } || labels.length) - 1
    at.negative? ? "" : labels[at].last
  end

  # The part the code after +label+ belongs to. A label inside a routine of the game's is the
  # routine's own with a place in it after.
  def part_of(label)
    routine = label.sub(/\.\w+#\d+\z/, "")
    return routine_part(routine.delete_prefix("routine ")) if routine.start_with?("routine ")

    case routine
    when /\Art_(place_)?pieces/ then :filling
    # The maths chip's loop (PS1::Runtime::PlaceLoop): its setting of the chip and turning of the
    # points; the faces gone through, the usual one sent to the drawing list as it goes; and a
    # face cut at the near limit.
    when /\Art_place_(draw|edge|turn($|_(?!d)))/ then :turning
    when /\Art_place_(cut|area|position|landing)/ then :dividing
    when /\Art_place_/ then :choosing
    when /\Art_div_fix/ then :dividing
    when /\Art_(face|fill_face|gp0)/, /\Art_draw_list_/ then :filling
    when /\Art_(sleep|stopped)/ then :waiting
    when "main", /\Art_list/ then :game
    else :other
    end
  end

  def routine_part(name)
    kind, parts = VBlank::Messages::MadeNames.read(name)
    return :game unless kind == :place_part

    { "point_turning" => :turning, "spot" => :spot }.fetch(parts[:part], :choosing)
  end
end

# What each part of drawing a place costs on the PlayStation, for a floor of 961 faces, a ring of
# eight balls of 60 faces and a corridor of rooms, straight and in perspective. The floor is seen
# both standing still and moving. TestPS1PlaceFloorPace, the floor test that was there before this
# one, keeps its viewer still, and a viewer that has not moved has none of its points turned again:
# its figures hold no turning, so they are not what turning costs. Only the moving floor shows that.
class TestPS1PlacePartsPace < Minitest::Test
  # The floor of TestPS1PlaceFloorPace seen by a viewer that steps left and right, turning back
  # every 30 passes. A viewer that has not moved since the pass before has none of its points turned
  # again, and no game holds its viewer still.
  def self.moving_floor(perspective)
    level = PlaceGames.big_floor_data
    VBlank.game("FLOOR PARTS", consoles: %i[ps1]) do
      screen :bitmap, tear_free: true
      image :tile, width: 8, height: 8, data: PlaceGames::TILE
      place :floor, **level
      eye = viewer :eye, at: [0.0, 0.0, 0.0]
      step = 0.01
      game_loop do
        eye.move :left, by: step
        every(30) { step = step * -1 }
        clear_screen :black
        draw_place :floor, seen_by: eye, perspective: perspective
      end
    end
  end

  MOVING = %i[none every_8_pixels].to_h { |perspective| [perspective, moving_floor(perspective)] }

  # The moving floor, its faces' picture changed to the other and back every eight passes.
  def self.changing_floor
    level = PlaceGames.big_floor_data
    VBlank.game("CHANGING FLOOR", consoles: %i[ps1]) do
      screen :bitmap, tear_free: true
      image :tile, width: 8, height: 8, data: PlaceGames::TILE
      image :other, width: 8, height: 8, data: PlaceGames::TILE.reverse
      place :floor, pictures: %i[tile other], **level
      eye = viewer :eye, at: [0.0, 0.0, 0.0]
      step = 0.01
      shown = 0
      game_loop do
        eye.move :left, by: step
        every(30) { step = step * -1 }
        every(8) do
          shown = 1 - shown
          change_picture :floor, slot: :tile, to: shown
        end
        clear_screen :black
        draw_place :floor, seen_by: eye, perspective: :none
      end
    end
  end

  # A face whose picture the game changes goes the faster way where every picture of the place is
  # one size: its record is written again only as the picture changes.
  def test_a_floor_whose_pictures_change_costs_about_what_the_floor_does
    measured = PS1PlaceParts.measure(self.class.changing_floor, passes: 48)
    each = measured.drawing / measured.faces

    assert_operator each, :<=, 650, "#{each.round} cycles for each face filled"
  end

  # The most cycles each part may cost, for each face filled: what was measured when this was
  # written, with about a tenth to spare, which is more than a build laying its code out differently
  # in the processor's cache moves it.
  #
  # The rooms' turning, dividing and screen_spot are held together, as points: the drawn game's own
  # sum, not what it adds to the game that only walks. Both games turn every corner for
  # screen_spot, so their difference would hide a dearer point routine, and it moves more than a
  # tenth with where each build's code falls in the cache.
  #
  # The ring is drawn as written here (`sorted: false`), so its budgets hold the drawing loop alone.
  # Sorted, the code that orders the balls runs between one ball's faces and the next's, and pushes
  # the turning routines out of the processor's instruction cache, so each ball fetches them again:
  # that ring has a turning budget of its own.
  #
  # ### A floor in perspective
  #
  # Its filling is dearer than cells made it, and its whole drawing a face too (MOST_FLOOR_DRAWING),
  # for one reason. A face with no light is one piece only from the depth no edge of it is cut from
  # (PS1::NearPieces.uncut_depth). Past the depth at which the cells sent it whole, the pieces rule
  # still cuts some faces' edges in two, and a face beside one shares that edge: sent whole, it
  # would leave a gap along it. Those faces, and the ones between the two depths, now go through
  # the pieces' routines.
  MOST = {
    still_floor_straight: { turning: 3, dividing: 55, choosing: 270, filling: 110 },
    still_floor_in_perspective: { turning: 3, dividing: 140, choosing: 420, filling: 1230 },
    floor_straight: { turning: 80, dividing: 60, choosing: 280, filling: 120 },
    floor_in_perspective: { turning: 80, dividing: 165, choosing: 445, filling: 1160 },
    ring_straight: { turning: 90, dividing: 5, choosing: 365, filling: 155 },
    ring_in_perspective: { turning: 85, dividing: 5, choosing: 405, filling: 145 },
    ring_sorted_in_perspective: { turning: 97, dividing: 5, choosing: 405, filling: 145 },
    rooms_straight: { points: 2250, choosing: 900, filling: 1650 },
    rooms_in_perspective: { points: 2350, choosing: 1400, filling: 7580 }
  }.freeze

  # The rooms' whole drawing a face, walked game taken off: the maths chip's loop moved work from
  # part to part, so the parts alone do not say that a room got cheaper.
  MOST_ROOMS_DRAWING = { rooms_straight: 2800, rooms_in_perspective: 9500 }.freeze

  # A floor's whole drawing a face in perspective, which is what a game feels: work moves from one
  # part to another as routines are named.
  MOST_FLOOR_DRAWING = { still_floor_in_perspective: 1550, floor_in_perspective: 1550 }.freeze

  # Twenty faces of the floor's thousand points, named by a list, in front of a viewer that walks.
  def self.short_list_game
    level = PlaceGames.big_floor_data
    VBlank.game("SHORT LIST", consoles: %i[ps1]) do
      screen :bitmap, tear_free: true
      image :tile, width: 8, height: 8, data: PlaceGames::TILE
      place :floor, **level
      shown = list :shown, capacity: 32
      20.times { |k| shown.push((k * 3) + 480) }
      eye = viewer :eye, at: [0.0, 0.0, 0.0]
      game_loop do
        eye.move :ahead, by: 0.01
        clear_screen :black
        draw_place :floor, seen_by: eye, faces: shown, perspective: :none
      end
    end
  end

  SHORT_LIST = short_list_game

  # A list that names few of a large place's points turns those its faces meet and no others.
  def test_a_short_list_of_a_large_place_turns_only_its_faces_points
    measured = PS1PlaceParts.measure(SHORT_LIST, passes: 24)

    assert_operator measured.cycles.fetch(:turning), :<=, 8000
  end

  def test_floor_seen_standing_still_straight
    assert_within_budget(:still_floor_straight, PS1PlaceParts.measure(TestPS1PlaceFloorPace::GAMES.fetch(:none), passes: 8))
  end

  def test_floor_seen_standing_still_in_perspective
    assert_floor_within_budget(:still_floor_in_perspective,
                               PS1PlaceParts.measure(TestPS1PlaceFloorPace::GAMES.fetch(:every_8_pixels), passes: 8))
  end

  def test_floor_drawn_straight
    assert_within_budget(:floor_straight, PS1PlaceParts.measure(MOVING.fetch(:none), passes: 60))
  end

  # The maths chip's face loop (PS1::Runtime::PlaceLoop) turns, chooses and sends a face for a
  # fraction of what the processor's own routines took to turn and fill one.
  def test_a_moving_floor_drawn_straight_costs_no_more_than_a_thousand_cycles_a_face
    measured = PS1PlaceParts.measure(MOVING.fetch(:none), passes: 60)

    assert_operator measured.drawing / measured.faces, :<=, 1000
  end

  # The faces far enough to be one piece go the loop's fast way, as a straight floor's do; the
  # nearer ones are cut into pieces, and are what most of this is.
  def test_floor_drawn_in_perspective
    assert_floor_within_budget(:floor_in_perspective,
                               PS1PlaceParts.measure(MOVING.fetch(:every_8_pixels), passes: 60))
  end

  def test_ring_of_shapes_drawn_straight = assert_within_budget(:ring_straight, ring(:none))
  def test_ring_of_shapes_drawn_in_perspective = assert_within_budget(:ring_in_perspective, ring(:every_16_pixels))

  def test_ring_of_sorted_shapes_drawn_in_perspective
    assert_within_budget(:ring_sorted_in_perspective, ring(:every_16_pixels, sorted: true))
  end
  def test_corridor_of_rooms_drawn_straight = assert_rooms_within_budget(:rooms_straight, :none)

  def test_corridor_of_rooms_drawn_in_perspective
    assert_rooms_within_budget(:rooms_in_perspective, :every_8_pixels)
  end

  private def assert_floor_within_budget(scene, measured)
    assert_within_budget(scene, measured)
    each = measured.drawing / measured.faces

    assert_operator each, :<=, MOST_FLOOR_DRAWING.fetch(scene), "#{scene}: #{each.round} cycles for each face filled"
  end

  private def assert_rooms_within_budget(scene, near_perspective)
    measured = rooms(near_perspective)

    assert_within_budget(scene, measured)
    assert_operator measured.drawing / measured.faces, :<=, MOST_ROOMS_DRAWING.fetch(scene)
  end

  private def ring(perspective, sorted: false)
    settings = { spots: :ahead, perspective: perspective, sorted: sorted }
    PS1PlaceParts.measure(TestPS1ShapeRingPace::RING, passes: 24, settings: settings)
  end

  # The corridor's drawings, over a full sway of its viewer: the game drawing its rooms, less the
  # game that walks them and draws none, and the drawn game's own point work (MOST).
  private def rooms(near_perspective)
    drawn = PS1PlaceParts.measure(TestPS1ManyRoomsPace::CORRIDOR, passes: 48, settings: { near_perspective: near_perspective })
    walked = PS1PlaceParts.measure(TestPS1ManyRoomsPace::CORRIDOR, passes: 48, settings: { draws: false })
    added = drawn.without(walked)
    added.with(cycles: added.cycles.merge(points: drawn.cycles.values_at(:turning, :dividing, :spot).sum))
  end

  private def assert_within_budget(scene, measured)
    MOST.fetch(scene).each do |part, most|
      assert_operator measured.per_face(part), :<=, most,
                      "#{scene}: #{part} cost #{measured.per_face(part).round} cycles for each face filled"
    end
    other = measured.cycles.fetch(:other)

    assert_operator other, :<, measured.drawing / 20, "#{scene}: #{other.round} cycles a pass fell in no part"
  end
end
