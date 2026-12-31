# frozen_string_literal: true

require "test_helper"
require "many_tiles"

# A game whose sprites' poses are more than video memory holds at once keeps room in it for the one
# pose each shows, and copies a new pose there in the blank. A blank holds only so many poses: a
# sprite whose pose does not fit shows the one it has until the next blank. Every run here holds the
# cartridge to the interpreter on every pass, the waiting sprites' old poses named by the cartridge.
class TestPoseRoomsOnTheSuperNintendo < Minitest::Test
  CheckedRun = VBlank::IR::Backends::SNES::CheckedRun
  Disagreement = VBlank::IR::Backends::RunComparison::Disagreement

  SIDE = 4 # tiles along each side of a 32x32 picture
  COLORS = %i[red green blue yellow magenta cyan white orange].freeze

  # The pictures +name+_0 and on, +count+ of them, 32x32 in +color+, each of sixteen tiles that no
  # other picture numbered from another +first+ has. +list+ is the list of colours they are drawn
  # from, for a sprite that draws with another.
  def self.declare_poses(builder, name, first:, count:, color:, list: nil)
    Array.new(count) do |pose|
      tiles = first + (pose * SIDE * SIDE)
      art = (0...(SIDE * 8)).map do |y|
        (0...(SIDE * 8)).map { |x| ManyTiles.drawn?(tiles + ((y / 8) * SIDE) + (x / 8), x % 8, y % 8) ? "#" : "." }.join
      end.join("\n")
      pose_name = :"#{name}_#{pose}"
      builder.image(pose_name, "#" => color, "." => :black, **{ colors: list }.compact) { art }
      pose_name
    end
  end

  private def snes_game(&body)
    builder = Builder.new(options: VBlank::Cartridge::Options.new(console: :snes))
    builder.instance_eval(&body)
    builder.finalize_program
    builder.program
  end

  # +count+ sprites in two rows, each with +poses+ pictures of its own, all changing on every pass.
  # With +scrolling+ a map bigger than the console holds moves under them on every pass.
  private def walkers(count, poses:, scrolling: false)
    test = self.class
    snes_game do
      screen :tiled
      field = nil
      if scrolling
        image(:dot_a, "#" => :white, "." => :black) { (["#......."] * 8).join("\n") }
        image(:dot_b, "#" => :white, "." => :black) { ([".#......"] * 8).join("\n") }
        tiles :dots, "a" => :dot_a, "b" => :dot_b
        rows = Array.new(100) { |row| (0...200).map { |column| ((row * 7) + (column * 3)) % 5 < 2 ? "a" : "b" }.join }
        field = background :field, tiles: :dots, map: rows
      end
      count.times do |walker|
        frames = test.declare_poses(self, :"walker_#{walker}", first: 1 + (walker * poses * 16), count: poses, color: COLORS[walker])
        sprite :"walker_#{walker}", at: [8 + ((walker % 4) * 56), 40 + ((walker / 4) * 48)], frames: frames, rate: 1
      end
      tick = 0
      game_loop do
        tick += 1
        field.scroll_to(tick * 3, tick * 2) if scrolling
      end
    end
  end

  def test_every_sprite_changing_pose_on_one_frame_shows_its_pose_whole_and_in_place
    run = CheckedRun.new
    run.run(walkers(4, poses: 12), frames: 27)

    assert_empty run.waits_noted
  end

  # Six poses of 512 bytes are more than one blank has room for.
  def test_more_poses_than_a_blank_holds_wait_their_turn
    run = CheckedRun.new
    run.run(walkers(8, poses: 12), frames: 40)

    refute_empty run.waits_noted
  end

  # A check told of no wait, so an old pose on the screen is a difference like any other.
  class ToldNoWaits < CheckedRun
    private def pose_waits = super(@places.pose_rooms, {})
  end

  # A check that lets no sprite wait at all.
  class NoWaitAllowed < CheckedRun
    private def pose_waits = super(@places.pose_rooms.with(wait_bound: 0))
  end

  # A check told that each waiting sprite was shown with its pose mirrored.
  class ToldOfAFlip < CheckedRun
    private def pose_waits
      rooms = @places.pose_rooms
      names = @built_for.walk.select { |node| node.kind == :object }.to_h { |node| [node.name, node.poses] }
      flipped = rooms.pictures.transform_values do |picture, recolor|
        poses = names.values.find { |of_one| of_one.include?(picture) }
        [poses[(poses.index(picture) + (poses.length / 2)) % poses.length], recolor]
      end
      super(rooms.with(pictures: flipped))
    end
  end

  def test_an_old_pose_the_cartridge_notes_no_wait_for_fails
    error = assert_raises(Disagreement) { ToldNoWaits.new.run(walkers(8, poses: 12), frames: 12) }

    assert_match(/sprite|picture/, error.message)
  end

  def test_a_wait_longer_than_its_bound_fails
    error = assert_raises(Disagreement) { NoWaitAllowed.new.run(walkers(8, poses: 12), frames: 12) }

    assert_match(/where a wait can last 0/, error.message)
  end

  def test_a_waiting_sprite_shown_with_another_pose_fails
    error = assert_raises(Disagreement) { ToldOfAFlip.new.run(walkers(8, poses: 12), frames: 12) }

    assert_match(/picture differs.*showing :walker_\d_\d+, Reference/, error.message)
  end

  # A cartridge wrong in the nearest way: it takes no blank to have room for a pose, so every pose
  # that changes after the first waits, though the blank has room for all of them.
  class CartridgeWithNoBlankTime < CheckedRun
    def build(program)
      super.tap do |rom|
        takes = [0xA9, VBlank::IR::Backends::SNES::Runtime::PoseRooms::BLANK_POSE_BYTES].pack("Cv") # LDA #
        at = rom.buffer.index(takes)
        raise "the load is not there once" unless at && !rom.buffer.index(takes, at + 1)

        rom.buffer[at, takes.bytesize] = [0xA9, 0].pack("Cv")
      end
    end
  end

  def test_a_wait_where_every_pose_fits_one_blank_fails
    error = assert_raises(Disagreement) { CartridgeWithNoBlankTime.new.run(walkers(2, poses: 20), frames: 12) }

    assert_match(/where a wait can last 0/, error.message)
  end

  # A checked run that keeps the frame the console had counted as each pass ended.
  class FramesCounted < CheckedRun
    # The passes that took more than one frame.
    def late_passes = @counted.each_cons(2).filter_map { |(_, before), (pass, after)| pass if after - before > 1 }

    private def record_moment(frame, *rest)
      (@counted ||= []) << [frame, word(runtime_place(VBlank::IR::Backends::SNES::Runtime::Frame::FRAMES))] if frame.is_a?(Integer)
      super
    end
  end

  # The strips a big map brings in go in the same blank as the poses.
  def test_a_scrolling_big_map_makes_poses_wait_and_no_pass_late
    run = FramesCounted.new
    run.run(walkers(8, poses: 12, scrolling: true), frames: 45)

    refute_empty run.waits_noted
    # Pass 2 fills the rooms for the first time, more poses than one blank carries.
    assert_equal [2], run.late_passes
  end

  # Eight walkers, a sprite hidden and then shown with another picture, and two guards of an Array
  # of Structs whose places are used again after a pass with nothing in them.
  private def shown_again_game
    test = self.class
    snes_game do
      screen :tiled
      8.times do |walker|
        frames = test.declare_poses(self, :"walker_#{walker}", first: 1 + (walker * 192), count: 12, color: COLORS[walker])
        sprite :"walker_#{walker}", at: [8 + ((walker % 4) * 56), 20 + ((walker / 4) * 40)], frames: frames, rate: 1
      end
      looks = test.declare_poses(self, :look, first: 1601, count: 14, color: :orange)
      faces = looks.each_index.map { |way| :"w#{way}" }
      others = test.declare_poses(self, :other, first: 1825, count: 14, color: :white)
      guest = sprite :guest, at: [180, 120], facing: faces.zip(looks).to_h
      guards = pool :guard, x: 0, y: 0, way: 0, life: 0, capacity: 2, facing: faces.zip(others).to_h
      tick = 0
      game_loop do
        tick += 1
        if tick % 10 == 5
          guest.hide
        elsif tick % 10 == 8
          guest.face faces, showing: (tick / 10) % 14
          guest.show
        end
        guards.spawn x: 8 + ((tick % 4) * 56), y: 160, way: tick % 14, life: 3 if tick % 5 == 0
        guards.each do |guard|
          guard.face faces, showing: guard.way
          guard.life -= 1
          guard.remove if guard.life <= 0
        end
      end
    end
  end

  def test_a_sprite_shown_again_never_shows_the_pose_it_had_before
    run = CheckedRun.new
    run.run(shown_again_game, frames: 60)

    refute_empty run.waits_noted
    assert_equal 10, run.built_rooms.sprites.length # seven walkers, the guest and both guards
  end

  # The check itself: a sprite not drawn on the drawing before has no pose to be kept to.
  def test_a_check_refuses_an_old_pose_on_a_sprite_that_was_hidden
    rooms = VBlank::IR::Backends::SNES::Lowering::PoseRooms::Rooms.new(sprites: %i[ship], pictures: { 4 => [:a, -1] }, wait_bound: 1)
    waits = VBlank::IR::Backends::SNES::PoseWaits.new(rooms: rooms, waits: { 3 => { ship: 4 } })
    waits.pose_shown(:ship, drawing: 1, picture: :a, recolor: -1)
    waits.pose_shown(:ship, drawing: 3, picture: :b, recolor: -1)

    assert_match(/no drawing before it had shown it/, waits.difference)
  end

  SCENE_LENGTH = 12

  # Two scenes. The first has ten walkers, more than one blank can fill as it takes over: two share
  # their pictures, each drawn with its own list of colours, two face the other way every other
  # pass, one is hidden for a while, and eight cells of a map change on every pass. The game goes
  # to the second scene and back.
  private def busy_game
    test = self.class
    length = SCENE_LENGTH
    snes_game do
      screen :tiled
      colors :one, %i[transparent red black]
      colors :two, %i[transparent green blue]
      shared = test.declare_poses(self, :shared, first: 1, count: 8, color: :red, list: :one)
      sides = test.declare_poses(self, :side, first: 201, count: 8, color: :green)
      lone = test.declare_poses(self, :lone, first: 401, count: 8, color: :cyan)
      hider = test.declare_poses(self, :hider, first: 601, count: 8, color: :white)
      other = test.declare_poses(self, :other, first: 801, count: 8, color: :orange)
      more = Array.new(4) { |one| test.declare_poses(self, :"more_#{one}", first: 1001 + (one * 200), count: 8, color: :magenta) }
      image :dot_a, "#" => :white, "." => :black do (["#......."] * 8).join("\n") end
      image :dot_b, "#" => :white, "." => :black do ([".#......"] * 8).join("\n") end
      tiles :dots, "a" => :dot_a, "b" => :dot_b
      song :tune do
        tempo 150
        voice(:lead) { note :C4, :eighth }
      end
      state = 0
      tick = 0
      scene(:one) do
        field = background :field, tiles: :dots, map: Array.new(32) { "a" * 32 }
        first = sprite :first, at: [8, 40], frames: shared, rate: 1
        second = sprite :second, at: [64, 40], frames: shared, rate: 1
        left = sprite :left, at: [120, 40], facing: { right: sides, left: mirror(sides) }, rate: 1
        right = sprite :right, at: [176, 40], facing: { right: sides, left: mirror(sides) }, rate: 1
        sprite :lone, at: [8, 100], frames: lone, rate: 1
        gone = sprite :gone, at: [64, 100], frames: hider, rate: 2
        more.each_with_index { |frames, one| sprite :"more_#{one}", at: [120 + ((one % 2) * 56), 100 + ((one / 2) * 48)], frames: frames, rate: 1 }
        second.draw_with :two
        flip = tick % 4
        left.face :left if flip < 2
        left.face :right if flip >= 2
        right.face :left if flip >= 2
        right.face :right if flip < 2
        gone.hide if tick == 4
        gone.show if tick == 7
        first.x += 1
        8.times { |n| field.set_tile((tick + n) & 31, 20, flip < 2 ? "a" : "b") }
      end
      scene(:two) do
        sprite :away, at: [100, 60], frames: other, rate: 1
      end
      game_loop do
        play_song :tune if tick == 1
        tick += 1
        state = 1 if tick == length
        state = 0 if tick == length + 6
        call({ 0 => :one, 1 => :two }, number: :state)
      end
    end
  end

  def test_scenes_hidden_sprites_flips_color_lists_and_map_cells_draw_as_the_interpreter_does
    run = CheckedRun.new
    run.run(busy_game, frames: SCENE_LENGTH * 3)

    refute_empty run.waits_noted
    assert_operator run.built_rooms.sprites.length, :>=, 5
  end

  # The guards of an Array of Structs keep a room each, the pictures they face more than memory
  # holds beside the still ones.
  def test_the_sprites_of_an_array_of_structs_keep_a_room_each
    test = self.class
    program = snes_game do
      screen :tiled
      frames = test.declare_poses(self, :guard, first: 1, count: 24, color: :red)
      still = test.declare_poses(self, :still, first: 601, count: 10, color: :green)
      still.each_with_index { |picture, at| sprite picture, at: [(at % 5) * 40, 120 + ((at / 5) * 36)] }
      guards = pool :guard, x: 0, y: 0, way: 0, capacity: 4, facing: frames.each_with_index.to_h { |name, way| [:"w#{way}", name] }
      4.times { |n| guards.spawn x: 8 + (n * 56), y: 40, way: n * 3 }
      game_loop do
        guards.each do |guard|
          guard.way = (guard.way + 1) % 24
          guard.face frames.each_index.map { |way| :"w#{way}" }, showing: guard.way
        end
      end
    end
    run = CheckedRun.new
    run.run(program, frames: 30)

    assert_equal 4, run.built_rooms.sprites.length
  end

  def test_a_pose_too_big_for_one_blank_is_refused
    program = snes_game do
      screen :tiled
      sprites = Array.new(2) do |one|
        Array.new(2) do |pose|
          name = :"big_#{one}_#{pose}"
          pieces = Array.new(144) do |at|
            number = 1 + (((one * 2) + pose) * 144) + at
            [(at % 12) * 8, (at / 12) * 8, Array.new(64) { |pixel| 1 + ((number >> (pixel % 11)) & 1) }]
          end
          image(name, colors: %i[transparent red blue], pieces: pieces)
          name
        end
      end
      sprites.each_with_index { |frames, one| sprite :"big_#{one}", at: [one * 100, 20], frames: frames, rate: 2 }
      game_loop {}
    end
    error = assert_raises(VBlank::BuildError) { VBlank::IR::Backends::SNES.new.build(program) }

    assert_match(/A pose of :big_0 is too big to copy in one blank/, error.message)
  end

  # Still pictures cannot take turns in a room.
  def test_still_pictures_past_what_memory_holds_are_refused_as_before
    test = self.class
    program = snes_game do
      screen :tiled
      pictures = test.declare_poses(self, :still, first: 1, count: 40, color: :red)
      pictures.each_with_index { |picture, at| sprite picture, at: [(at % 7) * 34, (at / 7) * 34] }
      game_loop {}
    end
    error = assert_raises(VBlank::BuildError) { VBlank::IR::Backends::SNES.new.build(program) }

    assert_match(/more different 8×8 squares/, error.message)
  end
end
