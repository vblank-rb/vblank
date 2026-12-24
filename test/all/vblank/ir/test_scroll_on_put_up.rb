# frozen_string_literal: true

require "test_helper"
require "differential"

# What the games below hand from scene to scene: which scene is up, and the passes counted.
PutUpShared = Struct.new(:state, :tick)

# Where each game below leaves its room, comes back to it, and the eight colors its columns take.
module PutUpGames
  CONSOLES = %i[gba gbc snes genesis ps1 dos].freeze
  AWAY = 14
  BACK = 17
  COLORS = %i[red green blue yellow cyan magenta white orange].freeze

  # The color of column +col+ of a map: eight colors in turn, stepping one on after every eight, so
  # that no two places a view can be scrolled to in a map of this file look alike.
  def self.column_color(col) = COLORS[(col + (col / 8)) % COLORS.length]

  # A map +columns+ wide and 20 high, every column of tiles a color of its own.
  def self.map(columns) = Array.new(20) { Array.new(columns) { |col| COLORS.index(column_color(col)).to_s }.join }.freeze

  NARROW = map(32)
  WIDE = map(80) # wider than the grid a console keeps, so it comes into view a strip at a time

  # A map as big as the grid a console keeps, every row of tiles a color of its own, for a view
  # moved down.
  TALL = Array.new(32) { |row| COLORS.index(column_color(row)).to_s * 32 }.freeze

  # The tiles the maps are made of, declared on +game+.
  def self.declare_tiles(game)
    COLORS.each_with_index { |color, i| game.image(:"column_#{i}", "#" => color) { Array.new(8) { "#" * 8 }.join("\n") } }
    game.tiles :columns, COLORS.each_index.to_h { |i| [i.to_s, :"column_#{i}"] }
  end
end

# A scene class makes its background once, so it keeps the scroll it left with. Its view moves
# +step+ pixels a pass.
class PutUpRoom < VBlank::Scene
  def initialize(shared, map, step)
    @shared = shared
    @step = step
    @field = background :field, tiles: :columns, map: map
  end

  # The view put at +across+ pixels, asked for while another scene is up.
  def park(across) = @field.scroll_to(across, 0)

  def update
    @field.scroll_by @step, 0
    @shared.state = 1 if @shared.tick == PutUpGames::AWAY
  end
end

# The same room with its rows bent, every other one a pixel further along.
class PutUpBentRoom < VBlank::Scene
  def initialize(shared)
    @shared = shared
    @field = background :field, tiles: :columns, map: PutUpGames::NARROW
    @field.scroll_each_row { |row| row & 1 }
  end

  def update
    @field.scroll_by 3, 0
    @shared.state = 1 if @shared.tick == PutUpGames::AWAY
  end
end

# A scene with a status bar, which moves when the game asks.
class PutUpBarRoom < VBlank::Scene
  def initialize(shared)
    @shared = shared
    @bar = status_bar :score, tiles: :columns, map: ["6" * 32, "6" * 32], top: 120
  end

  def lift(row) = @bar.move_to(row)

  def update
    @shared.state = 1 if @shared.tick == PutUpGames::AWAY
  end
end

# A room its game moves from outside: it only says when to leave.
class PutUpStillRoom < VBlank::Scene
  def initialize(shared)
    @shared = shared
    @field = background :field, tiles: :columns, map: PutUpGames::NARROW
  end

  def move = @field.scroll_by(5, 0)

  def update
    @shared.state = 1 if @shared.tick == PutUpGames::AWAY
  end
end

# The same, its rows bent.
class PutUpStillBentRoom < VBlank::Scene
  def initialize(shared)
    @shared = shared
    @field = background :field, tiles: :columns, map: PutUpGames::NARROW
    @field.scroll_each_row { |row| row & 1 }
  end

  def move = @field.scroll_by(5, 0)

  def update
    @shared.state = 1 if @shared.tick == PutUpGames::AWAY
  end
end

# A room of its own flat background, drawn by the layer a bent room draws its on.
class PutUpFlatRoom < VBlank::Scene
  def initialize(shared)
    @shared = shared
    @floor = background :floor, tiles: :columns, map: PutUpGames::NARROW
  end

  def move = @floor.scroll_by(5, 0)

  def update = nil
end

# A room whose view is put +down+ pixels down its map on pass 3.
class PutUpTallRoom < VBlank::Scene
  def initialize(shared, down)
    @shared = shared
    @down = down
    @field = background :field, tiles: :columns, map: PutUpGames::TALL
  end

  def update
    @field.scroll_to 0, @down if @shared.tick == 3
    @shared.state = 1 if @shared.tick == PutUpGames::AWAY
  end
end

# The room of PutUpRoom, which waits a frame as it comes back, before its view moves.
class PutUpWaitingRoom < VBlank::Scene
  def initialize(shared, map)
    @shared = shared
    @field = background :field, tiles: :columns, map: map
  end

  def update
    wait_vblank if @shared.tick == PutUpGames::BACK + 1
    @field.scroll_by 3, 0
    @shared.state = 1 if @shared.tick == PutUpGames::AWAY
  end
end

# A scene with nothing of its own, which goes back to the room.
class PutUpBare < VBlank::Scene
  def initialize(shared) = @shared = shared

  def update
    @shared.state = 0 if @shared.tick == PutUpGames::BACK
  end
end

# The room of +map+ and +step+, away from pass AWAY and back on the pass after BACK. With +park+,
# the game puts the view there two passes before the room comes back.
def put_up_room_game(title, map, step, park: nil)
  VBlank.game title, consoles: PutUpGames::CONSOLES do
    screen :tiled
    PutUpGames.declare_tiles(self)
    shared = PutUpShared.new(0, 0)
    room = scene PutUpRoom, shared, map, step
    bare = scene PutUpBare, shared
    game_loop do
      shared.tick += 1
      room.park(park) if park && shared.tick == PutUpGames::BACK - 1
      if shared.state == 0
        room.update
      else
        bare.update
      end
    end
  end
end

def put_up_waiting_game(map = PutUpGames::NARROW)
  VBlank.game "PUTUPWAIT", consoles: PutUpGames::CONSOLES do
    screen :tiled
    PutUpGames.declare_tiles(self)
    shared = PutUpShared.new(0, 0)
    room = scene PutUpWaitingRoom, shared, map
    bare = scene PutUpBare, shared
    game_loop do
      shared.tick += 1
      if shared.state == 0
        room.update
      else
        bare.update
      end
    end
  end
end

def put_up_class_game = put_up_room_game("PUTUPCLASS", PutUpGames::NARROW, 3)
def put_up_wide_game = put_up_room_game("PUTUPWIDE", PutUpGames::WIDE, 13)
def put_up_parked_game = put_up_room_game("PUTUPPARK", PutUpGames::NARROW, 3, park: 100)

def put_up_bent_game
  VBlank.game "PUTUPBENT", consoles: PutUpGames::CONSOLES do
    screen :tiled
    PutUpGames.declare_tiles(self)
    shared = PutUpShared.new(0, 0)
    room = scene PutUpBentRoom, shared
    bare = scene PutUpBare, shared
    game_loop do
      shared.tick += 1
      if shared.state == 0
        room.update
      else
        bare.update
      end
    end
  end
end

# The same room written as a scene block, whose background line is in the scene's own routine.
def put_up_block_game
  VBlank.game "PUTUPBLOCK", consoles: PutUpGames::CONSOLES do
    screen :tiled
    PutUpGames.declare_tiles(self)
    state = 0
    tick = 0
    scene(:room) do
      field = background :field, tiles: :columns, map: PutUpGames::NARROW
      field.scroll_by 3, 0
      state = 1 if tick == PutUpGames::AWAY
    end
    scene(:bare) { state = 0 if tick == PutUpGames::BACK }
    game_loop do
      tick += 1
      call({ 0 => :room, 1 => :bare }, number: state)
    end
  end
end

# A background declared outside any scene, put up again as a screen of tiles takes back over from a
# painted one.
def put_up_painted_game
  VBlank.game "PUTUPPAINT", consoles: PutUpGames::CONSOLES do
    screen :tiled
    PutUpGames.declare_tiles(self)
    state = 0
    tick = 0
    field = background :field, tiles: :columns, map: PutUpGames::NARROW
    scene(:room) do
      screen :tiled
      field.scroll_by 3, 0
      state = 1 if tick == PutUpGames::AWAY
    end
    scene(:menu) do
      screen :bitmap
      state = 0 if tick == PutUpGames::BACK
    end
    game_loop do
      tick += 1
      call({ 0 => :room, 1 => :menu }, number: state)
    end
  end
end

# The loop moves the camera before the scene runs, and a sprite of no scene stands at 120 across
# the map.
def put_up_camera_game
  VBlank.game "PUTUPCAMERA", consoles: PutUpGames::CONSOLES do
    screen :tiled
    PutUpGames.declare_tiles(self)
    image(:marker, "#" => :gray) { Array.new(8) { "#" * 8 }.join("\n") }
    sprite :marker, at: [120, 72]
    shared = PutUpShared.new(0, 0)
    room = scene PutUpStillRoom, shared
    bare = scene PutUpBare, shared
    game_loop do
      shared.tick += 1
      camera shared.tick * 5, 0
      if shared.state == 0
        room.update
      else
        bare.update
      end
    end
  end
end

# The loop scrolls the room before the scene runs, on every pass, the one it comes back on too.
def put_up_loop_scroll_game(title, room_class)
  VBlank.game title, consoles: PutUpGames::CONSOLES do
    screen :tiled
    PutUpGames.declare_tiles(self)
    shared = PutUpShared.new(0, 0)
    room = scene room_class, shared
    bare = scene PutUpBare, shared
    game_loop do
      shared.tick += 1
      room.move
      if shared.state == 0
        room.update
      else
        bare.update
      end
    end
  end
end

def put_up_looped_game = put_up_loop_scroll_game("PUTUPLOOP", PutUpStillRoom)
def put_up_looped_bent_game = put_up_loop_scroll_game("PUTUPLOOPB", PutUpStillBentRoom)

# A bent room hands to a flat one, which the loop has been scrolling all along.
def put_up_bent_to_flat_game
  VBlank.game "PUTUPTOFLAT", consoles: PutUpGames::CONSOLES do
    screen :tiled
    PutUpGames.declare_tiles(self)
    shared = PutUpShared.new(0, 0)
    bent = scene PutUpStillBentRoom, shared
    flat = scene PutUpFlatRoom, shared
    game_loop do
      shared.tick += 1
      flat.move
      if shared.state == 0
        bent.update
      else
        flat.update
      end
    end
  end
end

def put_up_down_game(title, down)
  VBlank.game title, consoles: PutUpGames::CONSOLES do
    screen :tiled
    PutUpGames.declare_tiles(self)
    shared = PutUpShared.new(0, 0)
    room = scene PutUpTallRoom, shared, down
    bare = scene PutUpBare, shared
    game_loop do
      shared.tick += 1
      if shared.state == 0
        room.update
      else
        bare.update
      end
    end
  end
end

def put_up_moved_down_game = put_up_down_game("PUTUPDOWN", 40)
def put_up_wrapped_down_game = put_up_down_game("PUTUPROUND", 268)

# The game runs its scene three times a pass, from a counted loop. On pass AWAY the room scrolls
# and leaves, the bare scene hands straight back, and the room comes up again in the same pass.
def put_up_twice_game
  VBlank.game "PUTUPTWICE", consoles: PutUpGames::CONSOLES do
    screen :tiled
    PutUpGames.declare_tiles(self)
    state = 0
    tick = 0
    left = 0
    scene(:room) do
      field = background :field, tiles: :columns, map: PutUpGames::NARROW
      field.scroll_by 3, 0
      state = 1 if tick == PutUpGames::AWAY && left == 0
      left = 1 if state == 1
    end
    scene(:bare) { state = 0 }
    game_loop do
      tick += 1
      repeat(3) { call({ 0 => :room, 1 => :bare }, number: state) }
    end
  end
end

# The loop scrolls a background of no scene before the scene runs, and a painted screen takes over
# and hands back.
def put_up_looped_painted_game
  VBlank.game "PUTUPLOOPP", consoles: PutUpGames::CONSOLES do
    screen :tiled
    PutUpGames.declare_tiles(self)
    state = 0
    tick = 0
    field = background :field, tiles: :columns, map: PutUpGames::NARROW
    scene(:room) do
      screen :tiled
      state = 1 if tick == PutUpGames::AWAY
    end
    scene(:menu) do
      screen :bitmap
      state = 0 if tick == PutUpGames::BACK
    end
    game_loop do
      tick += 1
      field.scroll_by 5, 0
      call({ 0 => :room, 1 => :menu }, number: state)
    end
  end
end

# The loop moves the bar on the pass the room comes back on, before the scene runs.
def put_up_looped_bar_game
  VBlank.game "PUTUPLOOPR", consoles: PutUpGames::CONSOLES do
    screen :tiled
    PutUpGames.declare_tiles(self)
    shared = PutUpShared.new(0, 0)
    room = scene PutUpBarRoom, shared
    bare = scene PutUpBare, shared
    game_loop do
      shared.tick += 1
      room.lift(90) if shared.tick == 2
      room.lift(70) if shared.tick == PutUpGames::BACK + 1
      if shared.state == 0
        room.update
      else
        bare.update
      end
    end
  end
end

# The game moves the bar to row 90 as it starts and to row 70 while its scene is away.
def put_up_bar_game
  VBlank.game "PUTUPBAR", consoles: PutUpGames::CONSOLES do
    screen :tiled
    PutUpGames.declare_tiles(self)
    shared = PutUpShared.new(0, 0)
    room = scene PutUpBarRoom, shared
    bare = scene PutUpBare, shared
    game_loop do
      shared.tick += 1
      room.lift(90) if shared.tick == 2
      room.lift(70) if shared.tick == PutUpGames::BACK - 1
      if shared.state == 0
        room.update
      else
        bare.update
      end
    end
  end
end

# A bar whose line is one of the program's own, after a wait, which the game moves later.
def put_up_late_bar_game
  VBlank.game "PUTUPLATE", consoles: PutUpGames::CONSOLES do
    screen :tiled
    PutUpGames.declare_tiles(self)
    wait_vblank
    bar = status_bar :score, tiles: :columns, map: ["6" * 32, "6" * 32], top: 120
    tick = 0
    game_loop do
      tick += 1
      bar.move_to 90 if tick == 9
    end
  end
end

# The loop moves the camera by a routine picked by number before the scene runs.
def put_up_picked_camera_game
  VBlank.game "PUTUPPICK", consoles: PutUpGames::CONSOLES do
    screen :tiled
    PutUpGames.declare_tiles(self)
    state = 0
    tick = 0
    view = 0
    way = 0
    func(:slow) do
      view += 5
      camera view, 0
    end
    func(:fast) do
      view += 9
      camera view, 0
    end
    scene(:room) do
      background :field, tiles: :columns, map: PutUpGames::NARROW
      state = 1 if tick == PutUpGames::AWAY
    end
    scene(:bare) { state = 0 if tick == PutUpGames::BACK }
    game_loop do
      tick += 1
      way = 1 if tick == 6
      call %i[slow fast], number: way
      call({ 0 => :room, 1 => :bare }, number: state)
    end
  end
end

# Which screen is up is a name, and each is a routine of its own: the room's puts its background up.
def put_up_named_screen_game
  VBlank.game "PUTUPNAMED", consoles: PutUpGames::CONSOLES do
    screen :tiled
    PutUpGames.declare_tiles(self)
    mode = :title
    tick = 0
    view = 0
    func(:title) { mode = :walking if tick == 4 }
    func(:walking) do
      background :field, tiles: :columns, map: PutUpGames::NARROW
      mode = :title if tick == 9
    end
    game_loop do
      tick += 1
      view += 5
      camera view, 0
      mode = :walking if tick == 13
      call mode
    end
  end
end

# A plain call under a test, of a routine that puts the background up.
def put_up_tested_call_game
  VBlank.game "PUTUPTESTED", consoles: PutUpGames::CONSOLES do
    screen :tiled
    PutUpGames.declare_tiles(self)
    walking = 0
    tick = 0
    view = 0
    func(:walking) { background :field, tiles: :columns, map: PutUpGames::NARROW }
    game_loop do
      tick += 1
      view += 5
      camera view, 0
      walking = 1 if tick == 5
      walking = 0 if tick == 10
      walking = 1 if tick == 13
      call :walking if walking == 1
    end
  end
end

# A routine of the setting up moves the view and puts the background up, between two waits.
def put_up_between_setup_waits_game
  VBlank.game "PUTUPBETWEEN", consoles: PutUpGames::CONSOLES do
    screen :tiled
    PutUpGames.declare_tiles(self)
    func(:open) do
      camera 24, 0
      background :field, tiles: :columns, map: PutUpGames::NARROW
    end
    repeat(2) { wait_vblank }
    call :open
    repeat(3) { wait_vblank }
    game_loop {}
  end
end

# A routine of the setting up moves the view and then puts the room up, before anything has waited.
def put_up_opened_by_routine_game
  VBlank.game "PUTUPOPEN", consoles: PutUpGames::CONSOLES do
    screen :tiled
    PutUpGames.declare_tiles(self)
    func(:open) do
      camera 24, 0
      background :field, tiles: :columns, map: PutUpGames::NARROW
    end
    call :open
    game_loop {}
  end
end

# A game that halts after its setting up, the view moved ahead of the background's line: nothing
# writes the scroll after the line.
def put_up_halted_game
  VBlank.game "PUTUPHALT", consoles: PutUpGames::CONSOLES do
    screen :tiled
    PutUpGames.declare_tiles(self)
    camera 24, 0
    background :field, tiles: :columns, map: PutUpGames::NARROW
  end
end

# The same, moved by a routine picked by a number the build cannot know.
def put_up_halted_picked_game
  VBlank.game "PUTUPHALTPICK", consoles: PutUpGames::CONSOLES do
    screen :tiled
    PutUpGames.declare_tiles(self)
    func(:one) { camera 24, 0 }
    func(:other) { camera 24, 0 }
    call %i[one other], number: rand(0..1)
    background :field, tiles: :columns, map: PutUpGames::NARROW
  end
end

# A background that goes up shows from its first frame what it would show had it been up all
# along, whether a scene class, a scene block or no scene declares it, and so does a status bar at
# the row the game moved it to (IR::SceneHandover#writes_on_put_up).
#
# What the framework draws is a pass behind the game's numbers on the Advance and not behind at all
# on the Color (framework_drawing_lag), so the frame after pass `n` shows the scroll of pass
# `n - lag`. That one rule gives every frame below, the first one a room is back on too.
class TestScrollOnPutUp < Minitest::Test
  include Differential

  AWAY = PutUpGames::AWAY
  BACK = PutUpGames::BACK
  FIRST_BACK = BACK + 1

  # The scroll of a room that moves +step+ pixels on each pass it runs, after pass +pass+: it runs
  # up to pass AWAY, and again from the pass after BACK.
  private def scroll_after(pass, step)
    ran = pass <= AWAY ? pass : AWAY + [pass - BACK, 0].max
    ran * step
  end

  # The last frame before the room leaves, the frame it is back on, and the one after.
  private def frames_around_return = [AWAY, FIRST_BACK, FIRST_BACK + 1]

  private def program_of(game) = game.program(console: game_console, for_computer: computer_run?)

  # Where the view shows the map to be scrolled to, read off row +row+ of the picture, or nil where
  # the row is no place on the map at all.
  private def scroll_shown(screen, map, row: 0)
    width = described_game_console.screen_width
    seen = (0...width).map { |x| screen.pixel(x, row) }
    columns = map.first.length
    colors = Array.new(columns) { |col| shown(PutUpGames.column_color(col)) }
    (0...(columns * 8)).find do |across|
      (0...width).all? { |x| seen[x] == colors[((x + across) / 8) % columns] }
    end
  end

  # The scroll each of +frames+ shows, by frame.
  private def scrolls_shown(program, map, frames, row: 0)
    frames.to_h { |frame| [frame, scroll_shown(game_player.run(program, frames: frame).screen, map, row: row)] }
  end

  private def expected_scrolls(frames, step)
    frames.to_h { |frame| [frame, scroll_after(frame - framework_drawing_lag, step)] }
  end

  private def assert_moved_five_a_pass(game, frames)
    program = program_of(game)

    assert_equal frames.to_h { |frame| [frame, (5 * (frame - framework_drawing_lag)) % 256] },
                 scrolls_shown(program, PutUpGames::NARROW, frames)
    assert_backends_agree(program, frames: frames, name: "PUTUPMOVED")
  end

  private def assert_first_frames_scroll(game, scroll)
    program = program_of(game)

    assert_equal({ 1 => scroll, 2 => scroll }, scrolls_shown(program, PutUpGames::NARROW, [1, 2]))
    assert_backends_agree(program, frames: [1, 2], name: "PUTUPHALTED")
  end

  private def assert_room_keeps_its_scroll(game, map: PutUpGames::NARROW, step: 3, frames: frames_around_return)
    program = program_of(game)

    assert_equal expected_scrolls(frames, step), scrolls_shown(program, map, frames)
    assert_backends_agree(program, frames: frames, name: "PUTUP")
  end

  def test_a_scene_class_room_shows_the_scroll_it_left_with_from_the_first_frame_back
    assert_room_keeps_its_scroll(put_up_class_game)
  end

  def test_a_scene_block_room_shows_the_scroll_it_left_with_from_the_first_frame_back
    assert_room_keeps_its_scroll(put_up_block_game)
  end

  def test_a_room_never_scrolled_before_shows_what_it_holds_on_its_first_frame
    assert_room_keeps_its_scroll(put_up_class_game, frames: [1, 2])
  end

  def test_a_map_wider_than_the_console_keeps_shows_the_kept_place_from_the_first_frame_back
    assert_room_keeps_its_scroll(put_up_wide_game, map: PutUpGames::WIDE, step: 13)
  end

  def test_a_bent_room_shows_the_scroll_it_left_with_from_the_first_frame_back
    program = program_of(put_up_bent_game)
    frames = frames_around_return
    flat = expected_scrolls(frames, 3)

    assert_equal flat, scrolls_shown(program, PutUpGames::NARROW, frames)
    assert_equal flat.transform_values { |across| across + 1 }, scrolls_shown(program, PutUpGames::NARROW, frames, row: 1)
    assert_backends_agree(program, frames: frames, name: "PUTUPBENT")
  end

  # The game puts the view at 100 two passes before the room comes back, when no scroll of it is
  # being written to the display. The room then moves on 3 as it runs again.
  def test_a_scroll_set_while_the_scene_is_away_shows_on_the_first_frame_back
    program = program_of(put_up_parked_game)
    lag = framework_drawing_lag

    assert_equal({ FIRST_BACK => 103 - (3 * lag), FIRST_BACK + 1 => 106 - (3 * lag) },
                 scrolls_shown(program, PutUpGames::NARROW, [FIRST_BACK, FIRST_BACK + 1]))
    assert_backends_agree(program, frames: [FIRST_BACK, FIRST_BACK + 1], name: "PUTUPPARK")
  end

  # The room waits on the pass it comes back on, so the display draws a frame between the put-up
  # and the writes at the end of that pass: the put-up's own scroll is what that frame shows.
  def test_a_room_that_waits_a_frame_as_it_comes_back_shows_its_kept_scroll_on_that_frame
    program = program_of(put_up_waiting_game)
    frames = [FIRST_BACK, FIRST_BACK + 1, FIRST_BACK + 2]

    if framework_drawing_lag.zero?
      assert_equal({ FIRST_BACK => scroll_after(AWAY, 3) }, scrolls_shown(program, PutUpGames::NARROW, [FIRST_BACK]))
    end
    assert_backends_agree(program, frames: frames, name: "PUTUPWAIT")
  end

  # A map wider than the console's grid comes into view a strip at a time, so the room that waits
  # shows its first frame from the scroll written as the background goes up.
  def test_a_wide_room_that_waits_a_frame_as_it_comes_back_shows_its_kept_scroll_on_that_frame
    program = program_of(put_up_waiting_game(PutUpGames::WIDE))
    frames = [FIRST_BACK, FIRST_BACK + 1, FIRST_BACK + 2]

    assert_backends_agree(program, frames: frames, name: "PUTUPWAIT")
  end

  def test_a_background_put_up_again_after_a_painted_screen_shows_its_scroll_from_the_first_frame
    program = program_of(put_up_painted_game)
    frames = frames_around_return

    assert_equal expected_scrolls(frames, 3), scrolls_shown(program, PutUpGames::NARROW, frames)
    # Two kinds of screen do not line their frame counts up by themselves (Testing::Pictures).
    frames.each { |frame| assert_backends_agree(program, frames: frame, console_frames: frame + 1, name: "PUTUPPAINT") }
  end

  # What the loop has added by the frame shown, +step+ a pass from the first.
  private def looped_scrolls(frames, step) = frames.to_h { |frame| [frame, step * (frame - framework_drawing_lag)] }

  private def marker_column(screen)
    (0...described_game_console.screen_width).find { |x| screen.pixel(x, 72) == shown(:gray) }
  end

  def test_a_camera_the_loop_moves_shows_the_room_and_a_sprite_together_from_the_first_frame
    program = program_of(put_up_camera_game)
    frames = [1, FIRST_BACK, FIRST_BACK + 1]
    across = looped_scrolls(frames, 5)

    screens = frames.to_h { |frame| [frame, game_player.run(program, frames: frame).screen] }

    assert_equal across, screens.transform_values { |screen| scroll_shown(screen, PutUpGames::NARROW) }
    assert_equal across.transform_values { |x| 120 - x }, screens.transform_values { |screen| marker_column(screen) }
    assert_backends_agree(program, frames: frames, name: "PUTUPCAMERA")
  end

  def test_a_scroll_the_loop_makes_before_the_room_goes_up_shows_as_if_it_had_been_up_all_along
    program = program_of(put_up_looped_game)
    frames = [1, FIRST_BACK, FIRST_BACK + 1]

    assert_equal looped_scrolls(frames, 5), scrolls_shown(program, PutUpGames::NARROW, frames)
    assert_backends_agree(program, frames: frames, name: "PUTUPLOOP")
  end

  def test_a_bent_room_the_loop_scrolls_shows_as_if_it_had_been_up_all_along
    program = program_of(put_up_looped_bent_game)
    frames = [1, FIRST_BACK, FIRST_BACK + 1]
    flat = looped_scrolls(frames, 5)

    assert_equal flat, scrolls_shown(program, PutUpGames::NARROW, frames)
    assert_equal flat.transform_values { |across| across + 1 }, scrolls_shown(program, PutUpGames::NARROW, frames, row: 1)
    assert_backends_agree(program, frames: frames, name: "PUTUPLOOPB")
  end

  def test_a_flat_room_that_takes_over_from_a_bent_one_shows_as_if_it_had_been_up_all_along
    program = program_of(put_up_bent_to_flat_game)
    frames = [AWAY + 1, AWAY + 2]
    across = looped_scrolls(frames, 5)

    assert_equal across, scrolls_shown(program, PutUpGames::NARROW, frames)
    assert_equal across, scrolls_shown(program, PutUpGames::NARROW, frames, row: 1)
    assert_backends_agree(program, frames: frames, name: "PUTUPTOFLAT")
  end

  def test_a_background_of_no_scene_the_loop_scrolls_comes_back_from_a_painted_screen_as_if_up_all_along
    program = program_of(put_up_looped_painted_game)
    frames = [FIRST_BACK, FIRST_BACK + 1]

    assert_equal looped_scrolls(frames, 5), scrolls_shown(program, PutUpGames::NARROW, frames)
    frames.each { |frame| assert_backends_agree(program, frames: frame, console_frames: frame + 1, name: "PUTUPLOOPP") }
  end

  # Where the view shows a map of rows to be moved down to, read off the picture's left edge.
  private def down_shown(screen)
    height = described_game_console.screen_height
    seen = (0...height).map { |y| screen.pixel(0, y) }
    colors = Array.new(32) { |row| shown(PutUpGames.column_color(row)) }
    (0...256).find { |down| (0...height).all? { |y| seen[y] == colors[((y + down) / 8) % 32] } }
  end

  private def assert_room_keeps_its_place_down(game, down)
    program = program_of(game)
    frames = frames_around_return

    shown_down = frames.to_h { |frame| [frame, down_shown(game_player.run(program, frames: frame).screen)] }

    assert_equal frames.to_h { |frame| [frame, down] }, shown_down
    assert_backends_agree(program, frames: frames, name: "PUTUPDOWN")
  end

  def test_a_room_moved_down_comes_back_that_far_down
    assert_room_keeps_its_place_down(put_up_moved_down_game, 40)
  end

  def test_a_room_moved_down_past_the_grid_comes_back_come_round
    assert_room_keeps_its_place_down(put_up_wrapped_down_game, 268 - 256)
  end

  # Three runs of the room a pass, and on pass AWAY two, so what shows after pass +pass+ is:
  private def twice_scroll_after(pass) = pass < AWAY ? 9 * pass : (9 * pass) - 3

  def test_a_room_that_leaves_and_comes_back_within_one_pass_shows_as_if_up_all_along
    program = program_of(put_up_twice_game)
    frames = frames_around_return.first(2).unshift(AWAY - 1)
    expected = frames.to_h { |frame| [frame, twice_scroll_after(frame - framework_drawing_lag)] }

    assert_equal expected, scrolls_shown(program, PutUpGames::NARROW, frames)
    assert_backends_agree(program, frames: frames, name: "PUTUPTWICE")
  end

  # The screen row the status bar, which is white all over, starts at.
  private def bar_row(screen) = (0...described_game_console.screen_height).find { |y| screen.pixel(0, y) == shown(:white) }

  def test_a_camera_moved_by_a_routine_picked_by_number_shows_as_if_it_had_been_up_all_along
    program = program_of(put_up_picked_camera_game)
    frames = [1, FIRST_BACK, FIRST_BACK + 1]
    view = ->(pass) { pass <= 5 ? 5 * pass : 25 + (9 * (pass - 5)) }

    assert_equal frames.to_h { |frame| [frame, view.call(frame - framework_drawing_lag) % 256] },
                 scrolls_shown(program, PutUpGames::NARROW, frames)
    assert_backends_agree(program, frames: frames, name: "PUTUPPICK")
  end

  def test_a_room_a_named_routine_puts_up_shows_as_if_it_had_been_up_all_along
    assert_moved_five_a_pass(put_up_named_screen_game, [5, 6, 13, 14])
  end

  def test_a_room_a_tested_call_puts_up_shows_as_if_it_had_been_up_all_along
    assert_moved_five_a_pass(put_up_tested_call_game, [5, 6, 13, 14])
  end

  def test_a_room_put_up_between_two_waits_of_the_setting_up_shows_the_view_of_the_wait_before
    program = program_of(put_up_between_setup_waits_game)
    frames = [2, 3]
    moved_at = 1 + framework_drawing_lag

    assert_equal frames.to_h { |frame| [frame, frame > moved_at ? 24 : 0] },
                 scrolls_shown(program, PutUpGames::NARROW, frames)
    assert_backends_agree(program, frames: frames, name: "PUTUPBETWEEN")
  end

  def test_a_view_a_setting_up_routine_moves_before_it_puts_the_room_up_shows_from_the_first_frame
    assert_first_frames_scroll(put_up_opened_by_routine_game, 24)
  end

  def test_a_view_moved_before_the_backgrounds_line_shows_in_a_game_that_halts
    assert_first_frames_scroll(put_up_halted_game, 24)
  end

  def test_a_view_a_picked_routine_moves_before_the_backgrounds_line_shows_in_a_game_that_halts
    assert_first_frames_scroll(put_up_halted_picked_game, 24)
  end

  def test_a_bar_a_scene_brings_back_shows_at_the_row_the_game_moved_it_to
    program = program_of(put_up_bar_game)
    frames = frames_around_return

    rows = frames.to_h { |frame| [frame, bar_row(game_player.run(program, frames: frame).screen)] }

    assert_equal({ AWAY => 90, FIRST_BACK => 70, FIRST_BACK + 1 => 70 }, rows)
    assert_backends_agree(program, frames: frames, name: "PUTUPBAR")
  end

  def test_a_bar_the_loop_moves_on_the_pass_its_room_comes_back_shows_as_if_up_all_along
    program = program_of(put_up_looped_bar_game)
    frames = [FIRST_BACK, FIRST_BACK + 1]

    rows = frames.to_h { |frame| [frame, bar_row(game_player.run(program, frames: frame).screen)] }

    assert_equal({ FIRST_BACK => framework_drawing_lag == 1 ? 90 : 70, FIRST_BACK + 1 => 70 }, rows)
    assert_backends_agree(program, frames: frames, name: "PUTUPLOOPR")
  end

  # Its line comes after a wait, where the row kept for it is the foot of the screen until the line
  # runs: the bar must go up at the row the line gives it, and not there.
  def test_a_bar_the_game_moves_goes_up_at_the_row_its_line_gives_it
    program = program_of(put_up_late_bar_game)

    rows = [2, 3].map { |frame| bar_row(game_player.run(program, frames: frame).screen) }

    assert_equal [120, 120], rows
    assert_backends_agree(program, frames: [2, 3], name: "PUTUPLATE")
  end
end
