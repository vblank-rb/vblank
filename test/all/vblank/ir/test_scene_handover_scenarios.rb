# frozen_string_literal: true

require "test_helper"
require "differential"

# Which scene a game is in and the frames it has counted, held by the game, by the helper that runs
# its loop and by the scenes it hands to.
SceneState = Struct.new(:state, :tick)

# The scrolled room of the bent games below, as a scene class: a bend is declared once, where the
# background is made, so it is written in `initialize`. Its rows are bent, every other one a pixel
# further along; the room scrolls three pixels a pass and leaves for the bare scene on SCENE_AWAY.
class BentRoomScene < VBlank::Scene
  def initialize(shared)
    @shared = shared
    @field = background :field, tiles: :set, map: Array.new(20) { "r" + ("b" * 29) }
    @field.scroll_each_row { |row| row & 1 }
    sprite :blue_box, at: [112, 72]
  end

  def update
    @field.scroll_by 3, 0
    @shared.state = 1 if @shared.tick == TestSceneHandoverScenarios::SCENE_AWAY
  end
end

# The same room, whose game puts the scroll back where it was declared as it hands over.
class BentRoomPutBackScene < VBlank::Scene
  def initialize(shared)
    @shared = shared
    @field = background :field, tiles: :set, map: Array.new(20) { "r" + ("b" * 29) }
    @field.scroll_each_row { |row| row & 1 }
    sprite :blue_box, at: [112, 72]
  end

  def update
    @field.scroll_by 3, 0
    return unless @shared.tick == TestSceneHandoverScenarios::SCENE_AWAY

    @field.scroll_to 0, 0
    @shared.state = 1
  end
end

# The bare scene the bent room hands over to, and comes back from on SCENE_BACK.
class BareScene < VBlank::Scene
  def initialize(shared)
    @shared = shared
  end

  def update
    @shared.state = 0 if @shared.tick == TestSceneHandoverScenarios::SCENE_BACK
  end
end

# A bent background held at one scroll each pass, made once with its bend.
class BentFieldScene < VBlank::Scene
  def initialize
    @field = background :field, tiles: :set, map: Array.new(20) { "r" + ("b" * 29) }
    @field.scroll_each_row { |row| row & 1 }
    sprite :blue_box, at: [112, 72]
  end

  def update
    @field.scroll_to 3, 0
  end
end

# What a scene puts up as it takes over, asked the same way of both backends.
#
# A scene owns its scenery, its sprites' pictures and the tiles it paints, and they go up as
# declared each time it takes over (see IR::SceneHandover). The interpreter and the console do
# that each in their own way, and the way they have drifted apart before is a test written for
# one of them and never for the other. So every scenario here is one row, and every row is run
# both ways: the interpreter's picture is checked at one point against the colour the scenario
# says it must be — so both backends cannot agree on something wrong — and then the console's
# whole screen is compared with the interpreter's, pixel for pixel.
#
# A program usually has two rows: one looking while the game is away, and one after it comes
# back. The first is what proves the second means something — a scene that never left would
# pass a row that only looks at the return.
#
# A new thing a scene owns is a new row, and it is tested on both backends by being a row.
class TestSceneHandoverScenarios < Minitest::Test
  include Differential

  # One scenario: its name, the program (the name of a method below that builds it), how many
  # frames the interpreter plays, where to look and what colour must be there.
  #
  # +console_frames+ is how many frames the console plays, for a program that changes screen
  # kind: there the two backends' frame counts cannot be lined up on their own (see
  # Differential#console_frames_for). A row that ends on a tiled screen takes the tiled offset,
  # one frame more than the interpreter; one that ends on the bitmap screen takes two.
  #
  # +framework_drawn+ is true where the probe reads what the framework draws (a scroll), which the
  # Color shows the pass just ended and the Advance a pass late (framework_drawing_lag): the frame
  # is then one earlier on the Color.
  #
  # +broken+ is a Broken, for a scenario a backend gets wrong today and nobody has fixed yet.
  Scenario = Data.define(:name, :program, :frames, :probe, :color, :console_frames, :framework_drawn, :broken) do
    def initialize(name:, program:, frames:, probe:, color:, console_frames: nil, framework_drawn: false,
                   broken: nil) = super
  end

  # What a broken scenario does today, pinned exactly, so the row fails if it gets better — the
  # day it does, the broken: comes out — and also if it goes wrong some other way, which a row
  # that merely expected to fail would hide. +why+ is the fault in words. +interpreter_shows+ is
  # the colour the interpreter shows at the probe instead of the right one (nil when it is
  # right), and +differing+ how many pixels of the console's screen differ from the
  # interpreter's (0 when they agree).
  Broken = Data.define(:why, :interpreter_shows, :differing)

  # The colour a probe reads where nothing is drawn.
  BACKDROP = :backdrop

  # Steps, frame by frame, of the programs below: away on SCENE_AWAY, back on SCENE_BACK, and
  # each looked at once while away (LOOK_AWAY) and once after it is back (LOOK_BACK). The ones
  # that cross to a bitmap screen use the BITMAP_ steps.
  SCENE_AWAY = 4
  SCENE_BACK = 7
  LOOK_AWAY = 6
  LOOK_BACK = 12
  BITMAP_AWAY = 5
  BITMAP_BACK = 9
  LOOK_IN_BITMAP = 7
  LOOK_BACK_FROM_BITMAP = 13
  # ...and the one that then leaves the tiled scene for a bare one on LEAVE_AFTER_BITMAP.
  LEAVE_AFTER_BITMAP = 12
  LOOK_AFTER_LEAVING = 15

  SCENARIOS = [
    Scenario.new(name: :door_open_while_the_room_is_up, program: :door_opened_then_a_bare_scene,
                 frames: SCENE_AWAY, probe: [120, 80], color: :blue),
    Scenario.new(name: :scenery_gone_during_a_bare_scene, program: :door_opened_then_a_bare_scene,
                 frames: LOOK_AWAY, probe: [120, 80], color: BACKDROP),
    Scenario.new(name: :scenery_back_as_declared_after_a_bare_scene, program: :door_opened_then_a_bare_scene,
                 frames: LOOK_BACK, probe: [120, 80], color: :red),
    Scenario.new(name: :second_map_while_the_room_is_up, program: :second_map_then_a_bare_scene,
                 frames: SCENE_AWAY, probe: [0, 0], color: :blue),
    Scenario.new(name: :first_map_back_after_a_bare_scene, program: :second_map_then_a_bare_scene,
                 frames: LOOK_BACK, probe: [0, 0], color: :red),
    Scenario.new(name: :sprite_gone_during_a_bare_scene, program: :sprite_then_a_bare_scene,
                 frames: LOOK_AWAY, probe: [120, 80], color: BACKDROP),
    Scenario.new(name: :sprite_art_back_after_a_bare_scene, program: :sprite_then_a_bare_scene,
                 frames: LOOK_BACK, probe: [120, 80], color: :red),
    Scenario.new(name: :other_scenes_sprite_while_away, program: :sprite_then_another_scenes_sprite,
                 frames: LOOK_AWAY, probe: [120, 80], color: :blue),
    Scenario.new(name: :sprite_art_back_after_another_scene, program: :sprite_then_another_scenes_sprite,
                 frames: LOOK_BACK, probe: [120, 80], color: :red),
    Scenario.new(name: :bitmap_screen_while_away_from_scenery, program: :scenery_then_a_bitmap_screen,
                 frames: LOOK_IN_BITMAP, probe: [0, 0], color: :blue, console_frames: LOOK_IN_BITMAP + 2),
    Scenario.new(name: :scenery_back_after_a_bitmap_screen, program: :scenery_then_a_bitmap_screen,
                 frames: LOOK_BACK_FROM_BITMAP, probe: [0, 0], color: :red,
                 console_frames: LOOK_BACK_FROM_BITMAP + 1),
    Scenario.new(name: :scenery_back_after_a_bitmap_screen_goes_with_its_scene,
                 program: :scenery_across_a_bitmap_screen_then_a_bare_scene,
                 frames: LOOK_AFTER_LEAVING, probe: [0, 0], color: BACKDROP,
                 console_frames: LOOK_AFTER_LEAVING + 1),
    Scenario.new(name: :bitmap_scenes_background_drawn_where_written, program: :bitmap_scene_clears_then_draws_scenery,
                 frames: 2, probe: [4, 4], color: :red),
    Scenario.new(name: :sprite_art_back_after_a_bitmap_screen, program: :sprite_then_a_bitmap_screen,
                 frames: LOOK_BACK_FROM_BITMAP, probe: [120, 80], color: :red,
                 console_frames: LOOK_BACK_FROM_BITMAP + 1),
    Scenario.new(name: :painted_tiles_back_with_their_scene, program: :painted_tiles_in_a_scene,
                 frames: 13, probe: [0, 0], color: :white),
    Scenario.new(name: :painted_sprite_back_with_its_scene, program: :painted_sprite_in_a_scene,
                 frames: 13, probe: [0, 0], color: :white),
    Scenario.new(name: :always_up_background_across_a_bitmap_screen, program: :always_up_background,
                 frames: LOOK_BACK_FROM_BITMAP, probe: [0, 0], color: :red,
                 console_frames: LOOK_BACK_FROM_BITMAP + 1),
    Scenario.new(name: :always_up_door_shut_after_a_bitmap_screen, program: :always_up_door_opened,
                 frames: LOOK_BACK_FROM_BITMAP, probe: [0, 0], color: :red,
                 console_frames: LOOK_BACK_FROM_BITMAP + 1),
    Scenario.new(name: :always_up_first_map_after_a_bitmap_screen, program: :always_up_second_map_twice,
                 frames: BITMAP_BACK + 1, probe: [0, 0], color: :red, console_frames: BITMAP_BACK + 2),
    Scenario.new(name: :always_up_second_map_again_after_a_bitmap_screen, program: :always_up_second_map_twice,
                 frames: LOOK_BACK_FROM_BITMAP, probe: [0, 0], color: :blue,
                 console_frames: LOOK_BACK_FROM_BITMAP + 1),
    Scenario.new(name: :always_up_painted_tiles_across_a_bitmap_screen, program: :always_up_painted_tiles,
                 frames: LOOK_BACK_FROM_BITMAP, probe: [0, 0], color: :white,
                 console_frames: LOOK_BACK_FROM_BITMAP + 1),
    Scenario.new(name: :always_up_painted_sprite_across_a_bitmap_screen, program: :always_up_painted_sprite,
                 frames: LOOK_BACK_FROM_BITMAP, probe: [0, 0], color: :white,
                 console_frames: LOOK_BACK_FROM_BITMAP + 1),
    # Tiles and a map stood in the memory the painted screen shows, so a screen painted again after
    # a tiled one has only what it paints now, on the backdrop.
    # The console's sprite layer is off while a painted screen is up, in a game whose view is
    # rebuilt every frame and in one like this whose view is not.
    Scenario.new(name: :sprite_every_screen_shows_is_off_while_a_painted_screen_is_up,
                 program: :always_up_sprite_over_a_bitmap_screen, frames: LOOK_IN_BITMAP, probe: [120, 80],
                 color: :blue, console_frames: LOOK_IN_BITMAP + 2),
    Scenario.new(name: :painted_screen_back_from_a_tiled_one_shows_nothing_of_it,
                 program: :painted_then_tiled_then_painted, frames: 18, probe: [120, 0], color: BACKDROP,
                 console_frames: 20),
    Scenario.new(name: :tear_free_screen_back_from_a_tiled_one_shows_nothing_of_it,
                 program: :tear_free_then_tiled_then_tear_free, frames: 18, probe: [120, 0], color: BACKDROP,
                 console_frames: 20),
    Scenario.new(name: :tear_free_screen_draws_a_picture_declared_outside_it,
                 program: :tear_free_picture_beside_tiles, frames: 3, probe: [44, 44], color: :blue,
                 console_frames: 5),
    Scenario.new(name: :tear_free_screen_back_from_a_tiled_one_keeps_its_colors,
                 program: :tear_free_then_tiled_then_tear_free, frames: 18, probe: [4, 42], color: :blue,
                 console_frames: 21),
    Scenario.new(name: :bitmap_title_painted_once_stays_beside_a_room_that_scrolls,
                 program: :title_painted_once_then_a_scrolling_room,
                 frames: 5, probe: [120, 80], color: :blue, console_frames: 5 + 2),
    Scenario.new(name: :list_recolored_while_its_scene_is_up, program: :recolored_sprite_then_another_scenes_sprite,
                 frames: SCENE_AWAY, probe: [120, 80], color: :blue),
    Scenario.new(name: :other_scenes_colors_while_a_recolored_list_is_away,
                 program: :recolored_sprite_then_another_scenes_sprite,
                 frames: LOOK_AWAY, probe: [120, 80], color: :red),
    Scenario.new(name: :recolored_list_back_with_its_scene, program: :recolored_sprite_then_another_scenes_sprite,
                 frames: LOOK_BACK, probe: [120, 80], color: :blue),
    Scenario.new(name: :list_not_yet_recolored_before_its_scene_leaves, program: :list_recolored_while_its_scene_is_away,
                 frames: SCENE_AWAY, probe: [120, 80], color: :red),
    Scenario.new(name: :list_recolored_while_away_shows_when_its_scene_is_back,
                 program: :list_recolored_while_its_scene_is_away,
                 frames: LOOK_BACK, probe: [120, 80], color: :blue),
    Scenario.new(name: :recolored_list_back_after_a_bitmap_screen, program: :recolored_sprite_then_a_bitmap_screen,
                 frames: LOOK_BACK_FROM_BITMAP, probe: [120, 80], color: :blue,
                 console_frames: LOOK_BACK_FROM_BITMAP + 1),
    Scenario.new(name: :always_up_recolored_list_across_a_bitmap_screen, program: :always_up_recolored_sprite,
                 frames: LOOK_BACK_FROM_BITMAP, probe: [120, 80], color: :blue,
                 console_frames: LOOK_BACK_FROM_BITMAP + 1),
    Scenario.new(name: :scrolled_room_back_with_a_sprite_shows_from_its_corner, program: :scrolled_room_with_a_sprite,
                 frames: SCENE_BACK + 1, probe: [0, 0], color: :red),
    Scenario.new(name: :scrolled_room_back_with_a_sprite_scrolls_again, program: :scrolled_room_with_a_sprite,
                 frames: SCENE_BACK + 2, probe: [0, 0], color: :blue),
    # ...and the same room with its rows bent (`scroll_each_row`), each row along by its own bend.
    # It is gone while the game is away, which is what shows that the rows after this one look at a
    # room that came back.
    Scenario.new(name: :bent_scrolled_room_gone_during_a_bare_scene,
                 program: :bent_scrolled_room_with_a_sprite, frames: LOOK_AWAY, probe: [0, 0], color: BACKDROP),
    # A scene class makes its background once, so the room keeps the scroll it left with (blue at
    # the corner), as scenery declared outside any scene does, on the frame it comes back too.
    # Today that one frame shows it from its corner, a known fault this row pins with broken:.
    # A game that wants it back at its declared place says so as it hands over (the rows below).
    Scenario.new(name: :bent_scrolled_room_back_keeps_the_scroll_it_left_with,
                 program: :bent_scrolled_room_with_a_sprite, frames: SCENE_BACK + 1, probe: [0, 0], color: :blue,
                 broken: Broken.new(why: "a room that kept its scroll shows from its corner on the frame it comes back",
                                    interpreter_shows: :red, differing: 0)),
    # Looking at the same pass, the put-back room shows red and the room that kept its scroll shows
    # blue; one frame later the put-back room has scrolled past its red column.
    Scenario.new(name: :bent_scrolled_room_keeps_the_scroll_on_the_frame_the_other_is_put_back,
                 program: :bent_scrolled_room_with_a_sprite, frames: SCENE_BACK + 3, probe: [0, 0], color: :blue,
                 framework_drawn: true),
    Scenario.new(name: :bent_scrolled_room_put_back_by_the_game_gone_during_a_bare_scene,
                 program: :bent_scrolled_room_put_back_by_the_game, frames: LOOK_AWAY, probe: [0, 0], color: BACKDROP),
    Scenario.new(name: :bent_scrolled_room_put_back_by_the_game_scrolls_again,
                 program: :bent_scrolled_room_put_back_by_the_game, frames: SCENE_BACK + 4, probe: [0, 0], color: :blue,
                 framework_drawn: true),
    Scenario.new(name: :bent_scrolled_room_put_back_by_the_game_starts_again_from_its_corner,
                 program: :bent_scrolled_room_put_back_by_the_game, frames: SCENE_BACK + 3, probe: [0, 0], color: :red,
                 framework_drawn: true),
    # Row 1 is bent a pixel along, so its last red pixel at the corner shows the blue cell
    # beside it.
    Scenario.new(name: :bent_scrolled_room_back_keeps_its_bend, program: :bent_scrolled_room_with_a_sprite,
                 frames: SCENE_BACK + 1, probe: [7, 1], color: :blue),
    Scenario.new(name: :bent_scrolled_room_back_scrolls_again, program: :bent_scrolled_room_with_a_sprite,
                 frames: SCENE_BACK + 2, probe: [0, 0], color: :blue),
    Scenario.new(name: :bent_background_held_every_pass_shows_from_its_corner, program: :bent_field_held_every_pass,
                 frames: SCENE_AWAY, probe: [0, 0], color: :red),
    Scenario.new(name: :bent_background_held_every_pass_shows_the_same_on_a_later_pass, program: :bent_field_held_every_pass,
                 frames: LOOK_BACK, probe: [0, 0], color: :red),
  ].freeze

  SCENARIOS.each_with_index do |scenario, i|
    class_eval <<~RUBY, __FILE__, __LINE__ + 1
      def test_#{scenario.name}
        run_scenario(SCENARIOS[#{i}])
      end
    RUBY
  end

  private def program_named(name)
    case name
    when :door_opened_then_a_bare_scene then door_opened_then_a_bare_scene
    when :second_map_then_a_bare_scene then second_map_then_a_bare_scene
    when :sprite_then_a_bare_scene then sprite_then_a_bare_scene
    when :sprite_then_another_scenes_sprite then sprite_then_another_scenes_sprite
    when :scenery_then_a_bitmap_screen then scenery_then_a_bitmap_screen
    when :scenery_across_a_bitmap_screen_then_a_bare_scene then scenery_across_a_bitmap_screen_then_a_bare_scene
    when :bitmap_scene_clears_then_draws_scenery then bitmap_scene_clears_then_draws_scenery
    when :sprite_then_a_bitmap_screen then sprite_then_a_bitmap_screen
    when :painted_tiles_in_a_scene then painted_tiles_in_a_scene
    when :painted_sprite_in_a_scene then painted_sprite_in_a_scene
    when :always_up_background then always_up_background
    when :always_up_door_opened then always_up_door_opened
    when :always_up_second_map_twice then always_up_second_map_twice
    when :always_up_painted_tiles then always_up_painted_tiles
    when :always_up_painted_sprite then always_up_painted_sprite
    when :always_up_sprite_over_a_bitmap_screen then always_up_sprite_over_a_bitmap_screen
    when :painted_then_tiled_then_painted then painted_then_tiled_then_painted
    when :tear_free_then_tiled_then_tear_free then tear_free_then_tiled_then_tear_free
    when :tear_free_picture_beside_tiles then tear_free_picture_beside_tiles
    when :title_painted_once_then_a_scrolling_room then title_painted_once_then_a_scrolling_room
    when :recolored_sprite_then_another_scenes_sprite then recolored_sprite_then_another_scenes_sprite
    when :list_recolored_while_its_scene_is_away then list_recolored_while_its_scene_is_away
    when :recolored_sprite_then_a_bitmap_screen then recolored_sprite_then_a_bitmap_screen
    when :always_up_recolored_sprite then always_up_recolored_sprite
    when :scrolled_room_with_a_sprite then scrolled_room_with_a_sprite
    when :bent_scrolled_room_with_a_sprite then bent_scrolled_room_with_a_sprite
    when :bent_scrolled_room_put_back_by_the_game then bent_scrolled_room_put_back_by_the_game
    when :bent_field_held_every_pass then bent_field_held_every_pass
    end
  end

  private def run_scenario(scenario)
    program = program_named(scenario.program)
    broken = scenario.broken
    frames = scenario.framework_drawn ? scenario.frames - 1 + framework_drawing_lag : scenario.frames
    screen = game_player.run(program, frames: frames).screen
    x, y = scenario.probe
    assert_equal color_value(broken&.interpreter_shows || scenario.color), screen.pixel(x, y),
                 probe_message(scenario)
    return assert_backends_agree(program, frames: scenario.frames, name: "HANDOVER",
                                          console_frames: scenario.console_frames) unless broken

    oracle, console = backend_pictures(program, frames: scenario.frames, name: "HANDOVER",
                                                console_frames: scenario.console_frames)
    assert_equal broken.differing, mismatched_pixels(oracle, console).size,
                 "#{scenario.name} is broken (#{broken.why}), and the backends now differ somewhere else: " \
                 "if it is fixed, take out its broken:"
  end

  private def probe_message(scenario)
    return "the interpreter shows the wrong colour at #{scenario.probe.inspect}" unless scenario.broken

    "#{scenario.name} is broken (#{scenario.broken.why}), and the interpreter no longer shows what it " \
      "did at #{scenario.probe.inspect}: if it is fixed, take out its broken:"
  end

  private def color_value(color) = color == BACKDROP ? 0 : VBlank::Graphics::Color.resolve(color)

  private def built(&block)
    builder = Builder.new
    builder.instance_eval do
      uses Words
      instance_exec(&block)
    end
    builder.finalize_program
    builder.program
  end

  # The steps the programs below share, given to the one Builder each is built with (see
  # #built) and to no other.
  module Words
    # A whole tile of one colour, and a 16x16 picture of one.
    SOLID = Array.new(8) { "#" * 8 }.join("\n").freeze
    BOX = Array.new(16) { "#" * 16 }.join("\n").freeze

    # The red and blue art the programs draw with.
    def red_and_blue_art
      image(:red_art, "#" => :red) { SOLID }
      image(:blue_art, "#" => :blue) { SOLID }
      image(:red_box, "#" => :red) { BOX }
      image(:blue_box, "#" => :blue) { BOX }
    end

    # A red 16x16 box with a list of its own, a list :slot holding the same red, and a list
    # :sea holding blue: a sprite drawn with :slot is red until :slot is recoloured with :sea.
    def slot_box
      image :slot_box, width: 16, height: 16, data: Array.new(256, :red), colors: %i[transparent red]
      colors :slot, %i[transparent red]
      colors :sea, %i[transparent blue]
    end

    # Two tiles' worth of pixels, all see-through, and the colour list they are drawn from.
    def blank_canvas
      colors :ink, %i[transparent white]
      canvas = list :canvas, capacity: 64, width: :byte
      repeat(64) { canvas.push 0 }
      canvas
    end

    # A game loop counting frames in +shared+'s tick and running scene +first+ while its state is 0
    # and +second+ while it is 1.
    def two_scene_loop(shared, first, second)
      instance_eval do
        game_loop do
          shared.tick += 1
          call({ 0 => first, 1 => second }, number: shared.state)
        end
      end
    end

    # A tiled scene that hands over to a bitmap screen — all blue — on frame BITMAP_AWAY and takes
    # over again on frame BITMAP_BACK. +tiled+ is what the tiled scene declares. +each_pass+, when
    # given, is called every frame with the frame count. +third+ names a scene run while the state
    # is 2, which it is from frame +leave_on+.
    def across_a_bitmap_screen(tiled: -> {}, third: nil, each_pass: nil, leave_on: nil)
      instance_eval do
        state = 0
        tick = 0
        scene(:tiled_screen) do
          instance_exec(&tiled)
          state = 1 if tick == BITMAP_AWAY
        end
        scene(:bitmap_screen) do
          screen :bitmap
          clear_screen :blue
          state = 0 if tick == BITMAP_BACK
        end
        game_loop do
          tick += 1
          each_pass&.call(tick)
          state = 2 if leave_on && tick == leave_on
          screens = { 0 => :tiled_screen, 1 => :bitmap_screen }
          screens[2] = third if third
          call screens, number: state
        end
      end
    end
  end

  # A red room whose door (the cell under the middle of the screen) is opened, in blue, on frame
  # 2; the game walks away to a scene with nothing of its own and comes back. The door is shut
  # again, since the room's scenery goes up as declared.
  private def door_opened_then_a_bare_scene
    built do
      screen :tiled
      red_and_blue_art
      tiles :room, "#" => :red_art, "o" => :blue_art
      shared = SceneState.new(0, 0)
      scene(:room) do
        hall = background :hall, tiles: :room, map: Array.new(20) { "#" * 30 }
        hall.set_tile 15, 10, "o" if shared.tick == 2
        shared.state = 1 if shared.tick == SCENE_AWAY
      end
      scene(:walk) { shared.state = 0 if shared.tick == SCENE_BACK }
      two_scene_loop(shared, :room, :walk)
    end
  end

  # A room with two maps, red and blue, that shows the blue one on frame 2. Away to a bare
  # scene and back, it shows its first map again.
  private def second_map_then_a_bare_scene
    built do
      screen :tiled
      red_and_blue_art
      tiles :room, "r" => :red_art, "b" => :blue_art
      shared = SceneState.new(0, 0)
      scene(:room) do
        rooms = background :rooms, tiles: :room, map: { red: Array.new(20) { "r" * 30 },
                                                        blue: Array.new(20) { "b" * 30 } }
        rooms.show_map :blue if shared.tick == 2
        shared.state = 1 if shared.tick == SCENE_AWAY
      end
      scene(:walk) { shared.state = 0 if shared.tick == SCENE_BACK }
      two_scene_loop(shared, :room, :walk)
    end
  end

  # A red sprite in the middle of a room, away to a scene with nothing and back.
  private def sprite_then_a_bare_scene
    built do
      screen :tiled
      red_and_blue_art
      shared = SceneState.new(0, 0)
      scene(:room) do
        sprite :red_box, at: [112, 72]
        shared.state = 1 if shared.tick == SCENE_AWAY
      end
      scene(:walk) { shared.state = 0 if shared.tick == SCENE_BACK }
      two_scene_loop(shared, :room, :walk)
    end
  end

  # A red sprite in one scene and a blue one in another, in the same place: back in the first
  # scene, its own picture is up again rather than the other scene's.
  private def sprite_then_another_scenes_sprite
    built do
      screen :tiled
      red_and_blue_art
      shared = SceneState.new(0, 0)
      scene(:red_room) do
        sprite :red_box, at: [112, 72]
        shared.state = 1 if shared.tick == SCENE_AWAY
      end
      scene(:blue_room) do
        sprite :blue_box, at: [112, 72]
        shared.state = 0 if shared.tick == SCENE_BACK
      end
      two_scene_loop(shared, :red_room, :blue_room)
    end
  end

  # A tiled scene's red scenery, away to the bitmap screen — which uses the video memory the
  # scenery was in — and back.
  private def scenery_then_a_bitmap_screen
    built do
      screen :tiled
      red_and_blue_art
      tiles :set, "#" => :red_art
      across_a_bitmap_screen(tiled: -> { background :field, tiles: :set, map: Array.new(20) { "#" * 30 } })
    end
  end

  # The same, and then on to a tiled scene with nothing of its own: the scenery that came back
  # after the bitmap screen goes again with its scene.
  private def scenery_across_a_bitmap_screen_then_a_bare_scene
    built do
      screen :tiled
      red_and_blue_art
      tiles :set, "#" => :red_art
      scene(:walk) { nil }
      across_a_bitmap_screen(tiled: -> { background :field, tiles: :set, map: Array.new(20) { "#" * 30 } },
                             third: :walk, leave_on: LEAVE_AFTER_BITMAP)
    end
  end

  # A scene on the bitmap screen that clears it and then declares its red scenery. A bitmap
  # screen is one picture, and a background is painted into it where it is written, so the
  # clear comes first and the scenery is over it.
  private def bitmap_scene_clears_then_draws_scenery
    built do
      screen :bitmap
      red_and_blue_art
      tiles :set, "#" => :red_art
      state = 0
      scene(:field) do
        clear_screen :blue
        background :field, tiles: :set, map: Array.new(4) { "#" * 4 }
      end
      game_loop do
        call({ 0 => :field }, number: state)
        state += 1 if pressed(:start) # a write, since scenes are picked by a number the game changes
      end
    end
  end

  # A painted scene that draws one blue bar each pass and clears nothing, a tiled scene of one
  # red background for ticks 6 to 11, and the painted scene again.
  private def painted_then_tiled_then_painted(**painted)
    built do
      red_and_blue_art
      tiles :room_tiles, "#" => :red_art
      state = 0
      tick = 0
      scene(:paint) do
        screen :bitmap, **painted
        fill_rect 0, 40, 40, 8, :blue
        state = 1 if tick == 5
      end
      scene(:play) do
        screen :tiled
        background :room, tiles: :room_tiles, map: Array.new(32) { "#" * 32 }
        state = 0 if tick == 11
      end
      game_loop do
        tick += 1
        call({ 0 => :paint, 1 => :play }, number: state)
      end
    end
  end

  private def tear_free_then_tiled_then_tear_free = painted_then_tiled_then_painted(tear_free: true)

  # A tear-free scene drawing a picture declared outside it, beside a tiled scene with tiles of
  # another colour, which that screen's colours are never asked to hold.
  private def tear_free_picture_beside_tiles
    built do
      red_and_blue_art
      tiles :room_tiles, "#" => :red_art
      state = 0
      tick = 0
      scene(:paint) do
        screen :bitmap, tear_free: true
        blit :blue_art, 40, 40
        state = 1 if tick == 5
      end
      scene(:play) do
        screen :tiled
        background :room, tiles: :room_tiles, map: Array.new(32) { "#" * 32 }
        sprite :red_box, at: [40, 40]
        state = 0 if tick == 11
      end
      game_loop do
        tick += 1
        call({ 0 => :paint, 1 => :play }, number: state)
      end
    end
  end

  # A sprite declared in no scene, over a tiled scene, in a game that scrolls nothing, and
  # the bitmap screen cleared blue once.
  private def always_up_sprite_over_a_bitmap_screen
    built do
      screen :tiled
      red_and_blue_art
      sprite :red_box, at: [112, 72]
      state = 0
      tick = 0
      scene(:tiled_screen) { state = 1 if tick == BITMAP_AWAY }
      scene(:bitmap_screen) do
        screen :bitmap
        clear_screen :blue if tick == BITMAP_AWAY + 1
      end
      game_loop do
        tick += 1
        call({ 0 => :tiled_screen, 1 => :bitmap_screen }, number: state)
      end
    end
  end

  # A tiled scene's red sprite, away to the bitmap screen and back.
  private def sprite_then_a_bitmap_screen
    built do
      screen :tiled
      red_and_blue_art
      across_a_bitmap_screen(tiled: -> { sprite :red_box, at: [112, 72] })
    end
  end

  # Tiles a scene paints from a list: the list is written while the scene is away, without a
  # word, and the scene shows the list as it is when it takes over again on frame 9.
  private def painted_tiles_in_a_scene
    built do
      screen :tiled
      canvas = blank_canvas
      shared = SceneState.new(0, 0)
      scene(:talking) do
        tiles :box, from: canvas, count: 2, colors: :ink
        background :box, tiles: :box, map: [[1, 2]]
        shared.state = 1 if shared.tick == 5
      end
      scene(:walking) do
        canvas[0] = 0x01 if shared.tick == 7 # the top-left pixel, in white
        shared.state = 0 if shared.tick == 9
      end
      two_scene_loop(shared, :talking, :walking)
    end
  end

  # The same for a sprite's painted picture.
  private def painted_sprite_in_a_scene
    built do
      screen :tiled
      canvas = blank_canvas
      shared = SceneState.new(0, 0)
      scene(:talking) do
        image :tag, from: canvas, width: 16, height: 8, colors: :ink
        sprite :tag, at: [0, 0]
        shared.state = 1 if shared.tick == 5
      end
      scene(:walking) do
        canvas[0] = 0x01 if shared.tick == 7
        shared.state = 0 if shared.tick == 9
      end
      two_scene_loop(shared, :talking, :walking)
    end
  end

  # A red background every tiled screen shows, away to the bitmap screen and back.
  private def always_up_background
    built do
      screen :tiled
      red_and_blue_art
      tiles :set, "#" => :red_art
      background :field, tiles: :set, map: Array.new(20) { "#" * 30 }
      across_a_bitmap_screen
    end
  end

  # The same red background with its top-left cell opened, in blue, on frame 2. The bitmap screen
  # replaced the display, so it comes back as declared: shut.
  private def always_up_door_opened
    built do
      screen :tiled
      red_and_blue_art
      tiles :set, "#" => :red_art, "o" => :blue_art
      field = background :field, tiles: :set, map: Array.new(20) { "#" * 30 }
      across_a_bitmap_screen(each_pass: ->(tick) { field.set_tile 0, 0, "o" if tick == 2 })
    end
  end

  # A background every tiled screen shows, with a red map and a blue one: the blue one is shown
  # on frame 2, the bitmap screen puts the first back, and asking for the blue one again on
  # frame 11 shows it — which it would not if the background still counted the blue one as up.
  private def always_up_second_map_twice
    built do
      screen :tiled
      red_and_blue_art
      tiles :set, "#" => :red_art, "o" => :blue_art
      field = background :field, tiles: :set,
                                 map: { red: Array.new(20) { "#" * 30 }, blue: Array.new(20) { "o" * 30 } }
      across_a_bitmap_screen(each_pass: ->(tick) { field.show_map :blue if tick == 2 || tick == 11 })
    end
  end

  # Tiles painted from a list on a background every tiled screen shows: painted on frame 2, then
  # away to the bitmap screen and back.
  private def always_up_painted_tiles
    built do
      screen :tiled
      canvas = blank_canvas
      box = tiles :box, from: canvas, count: 2, colors: :ink
      background :box, tiles: :box, map: [[1, 2]]
      across_a_bitmap_screen(each_pass: ->(tick) { if tick == 2 then canvas[0] = 0x01; box.changed end })
    end
  end

  # The same for a sprite's painted picture.
  private def always_up_painted_sprite
    built do
      screen :tiled
      canvas = blank_canvas
      tag = image :tag, from: canvas, width: 16, height: 8, colors: :ink
      sprite :tag, at: [0, 0]
      across_a_bitmap_screen(each_pass: ->(tick) { if tick == 2 then canvas[0] = 0x01; tag.changed end })
    end
  end

  # A title on the bitmap screen that paints itself blue on its first frame and then leaves
  # the picture alone, in a game whose tiled room scrolls under a sprite. A room that scrolls
  # is built again from its scenery every frame; the title has no scenery, only what it
  # painted, and that is still there on the frames after.
  private def title_painted_once_then_a_scrolling_room
    built do
      screen :tiled
      red_and_blue_art
      tiles :set, "#" => :red_art
      shared = SceneState.new(0, 0)
      scene(:title) do
        screen :bitmap
        clear_screen :blue if shared.tick == 1
        shared.state = 1 if shared.tick == 9
      end
      scene(:room) do
        field = background :field, tiles: :set, map: Array.new(20) { "#" * 30 }
        sprite :blue_box, at: [112, 72]
        field.scroll_by 1, 0
      end
      two_scene_loop(shared, :title, :room)
    end
  end

  # A sprite drawn with a list of colours that is told to hold blue on frame 2, in one scene,
  # and a red sprite in the same place in another. The list's colours are in the console only
  # while its scene is up, and back in that scene it still holds the blue it was told.
  private def recolored_sprite_then_another_scenes_sprite
    built do
      screen :tiled
      red_and_blue_art
      slot_box
      shared = SceneState.new(0, 0)
      scene(:slot_room) do
        sprite(:slot_box, at: [112, 72]).draw_with :slot
        recolor :slot, :sea if shared.tick == 2
        shared.state = 1 if shared.tick == SCENE_AWAY
      end
      scene(:red_room) do
        sprite :red_box, at: [112, 72]
        shared.state = 0 if shared.tick == SCENE_BACK
      end
      two_scene_loop(shared, :slot_room, :red_room)
    end
  end

  # The same, with the list told to hold blue on frame 6, while the other scene is up: the
  # other scene's sprite keeps its red, and the list shows blue once its own scene is back.
  private def list_recolored_while_its_scene_is_away
    built do
      screen :tiled
      red_and_blue_art
      slot_box
      shared = SceneState.new(0, 0)
      scene(:slot_room) do
        sprite(:slot_box, at: [112, 72]).draw_with :slot
        shared.state = 1 if shared.tick == SCENE_AWAY
      end
      scene(:red_room) do
        sprite :red_box, at: [112, 72]
        recolor :slot, :sea if shared.tick == 6
        shared.state = 0 if shared.tick == SCENE_BACK
      end
      two_scene_loop(shared, :slot_room, :red_room)
    end
  end

  # A tiled scene's sprite drawn with a list told to hold blue on frame 2, away to the bitmap
  # screen and back.
  private def recolored_sprite_then_a_bitmap_screen
    built do
      screen :tiled
      slot_box
      across_a_bitmap_screen(tiled: -> { sprite(:slot_box, at: [112, 72]).draw_with :slot },
                             each_pass: ->(tick) { recolor :slot, :sea if tick == 2 })
    end
  end

  # A room scrolled three pixels a pass under a blue sprite, its first column of tiles red and
  # the rest blue, away to a bare scene and back. The console shows a background it puts up from
  # its top-left corner until the frame after, so the room comes back red at the corner and is
  # scrolled again, blue there, the frame after.
  private def scrolled_room_with_a_sprite
    built do
      screen :tiled
      red_and_blue_art
      tiles :set, "r" => :red_art, "b" => :blue_art
      shared = SceneState.new(0, 0)
      scene(:room) do
        field = background :field, tiles: :set, map: Array.new(20) { "r" + ("b" * 29) }
        sprite :blue_box, at: [112, 72]
        field.scroll_by 3, 0
        shared.state = 1 if shared.tick == SCENE_AWAY
      end
      scene(:walk) { shared.state = 0 if shared.tick == SCENE_BACK }
      two_scene_loop(shared, :room, :walk)
    end
  end

  # The scrolled room with its rows bent, every other one a pixel further along.
  private def bent_scrolled_room_with_a_sprite
    built do
      screen :tiled
      red_and_blue_art
      tiles :set, "r" => :red_art, "b" => :blue_art
      shared = SceneState.new(0, 0)
      room = scene BentRoomScene, shared
      walk = scene BareScene, shared
      game_loop do
        shared.tick += 1
        if shared.state == 0
          room.update
        else
          walk.update
        end
      end
    end
  end

  # The bent room again, its game scrolling it back to where it was declared as it hands over.
  private def bent_scrolled_room_put_back_by_the_game
    built do
      screen :tiled
      red_and_blue_art
      tiles :set, "r" => :red_art, "b" => :blue_art
      shared = SceneState.new(0, 0)
      room = scene BentRoomPutBackScene, shared
      walk = scene BareScene, shared
      game_loop do
        shared.tick += 1
        if shared.state == 0
          room.update
        else
          walk.update
        end
      end
    end
  end

  # A bent background held at one scroll every pass, made once with its bend:
  # it shows from its corner on every pass, the first and a later one alike.
  private def bent_field_held_every_pass
    built do
      screen :tiled
      red_and_blue_art
      tiles :set, "r" => :red_art, "b" => :blue_art
      field = scene BentFieldScene
      game_loop { field.update }
    end
  end

  # The same for a sprite every tiled screen shows.
  private def always_up_recolored_sprite
    built do
      screen :tiled
      slot_box
      sprite(:slot_box, at: [112, 72]).draw_with :slot
      across_a_bitmap_screen(each_pass: ->(tick) { recolor :slot, :sea if tick == 2 })
    end
  end
end
