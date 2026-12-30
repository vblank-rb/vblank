# frozen_string_literal: true

require "test_helper"

# The sprite games, shared with the Advance cartridge's own tests of them
# (test/lowering/gba/vblank/builder/test_sprite_cartridge.rb).
module SpriteGames
  include SharedConstants

  BLOCK = 4           # a 4x4 solid-red sprite
  FIELD = :blue       # the field it moves over
  START = [100, 60].freeze

  # Build a sprite program: a blue field cleared once, a red block sprite, the given
  # loop body, and a halt after `frames` so the screen is read on a settled frame.
  private def sprite_program(frames:, &body)
    builder = Builder.new
    builder.instance_eval do
      screen :bitmap
      image(:block, "#" => :red) { "####\n####\n####\n####" }
      clear_screen FIELD
      hero = sprite :block, at: START
      game_loop do
        wait_vblank
        after(frames) { halt }
        instance_exec(hero, &body) if body
      end
    end
    builder.finalize_program
    builder.program
  end

  # A red band with a distinct blue detail set into it, in the sprite's path. After
  # the sprite has driven across the detail, every pixel it passed over must be
  # exactly as it was — the blue detail intact, the red band unbroken around it.
  private def scenery_program(frames:)
    builder = Builder.new
    builder.instance_eval do
      screen :bitmap
      image(:block, "#" => :white) { "####\n####\n####\n####" }
      fill_rect 0, 40, 240, 16, :red    # a red band
      fill_rect 30, 44, 4, 4, :blue     # a blue detail inside it, in the path
      hero = sprite :block, at: [8, 44]
      game_loop do
        wait_vblank
        after(frames) { halt }
        hero.x += 2                    # drive right, across the blue detail
      end
    end
    builder.finalize_program
    builder.program
  end

  # Overlapping sprites, each in the layer of its own colour: +declared+ is the order they are
  # declared in, and +stack+ is the layers, back to front. All of them overlap until they leave,
  # one a frame from frame 6 on. A block given is run each frame, with the sprites by colour and
  # the frame.
  BLOB_PLACES = { red: [50, 50], green: [54, 53], white: [47, 55] }.freeze
  BLOB_ENDS = { red: [100, 20], green: [100, 50], white: [100, 80] }.freeze
  WHOLE_BLOB = 8 * 8

  private def layered_blobs_program(declared:, stack:, &each_frame)
    VBlank.game("LAYERTRAIL", consoles: [game_console]) do
      screen :bitmap
      layers(*stack)
      declared.each { |color| image(:"blob_#{color}", "#" => color) { (["#" * 8] * 8).join("\n") } }
      clear_screen :black # with three sprites, the 4 colours a Color shows in a square
      blobs = declared.to_h { |color| [color, layer(color) { sprite :"blob_#{color}", at: BLOB_PLACES[color] }] }
      frame = 0
      game_loop do
        frame += 1
        instance_exec(blobs, frame, &each_frame) if each_frame
        blobs.each_with_index { |(color, blob), nth| blob.move_to(*BLOB_ENDS[color]) if frame == 6 + nth }
      end
    end.program(console: game_console, variant: VBlank::Testing.variant)
  end
end

# The `sprite` helper: a named image that moves around leaving no trail, repainted
# by the framework each frame. These assert behavior on both backends — the sprite
# appears, moves without smearing, and hides/shows cleanly — the interpreter as the
# oracle, the emulator for the console.
#
# The no-trail invariant is asserted crisply by counting: a sprite of a solid block
# should colour exactly one block's worth of pixels no matter how far it has moved.
# A trail would leave more. Each program ends with `after(N) { halt }` so the run
# stops on a settled frame (right after a completed repaint), making the count exact.
class TestSprite < Minitest::Test
  include VBlank::Console::Hardware
  include SpriteGames

  private def count_color(screen, color)
    want = Color.resolve(color)
    n = 0
    240.times { |x| 160.times { |y| n += 1 if screen.pixel(x, y) == want } }
    n
  end

  # ---- it appears at its start ----

  def test_a_sprite_shows_up_at_its_start_position
    screen = game_player.run(sprite_program(frames: 3)).screen
    (0...BLOCK).each do |dy|
      (0...BLOCK).each do |dx|
        assert_equal Color.resolve(:red), screen.pixel(START[0] + dx, START[1] + dy),
                     "sprite pixel (#{dx},#{dy}) missing at start"
      end
    end
    assert_equal BLOCK * BLOCK, count_color(screen, :red), "more than one block of red at rest — a trail?"
  end

  # ---- it restores patterned scenery pixel-for-pixel as it passes ----

  def test_a_sprite_restores_patterned_scenery_it_passes_over
    screen = game_player.run(scenery_program(frames: 25)).screen # ends near x=58, past the detail
    # the blue detail the sprite drove across is intact
    (30...34).each do |x|
      (44...48).each { |y| assert_equal Color.resolve(:blue), screen.pixel(x, y), "blue detail torn at (#{x},#{y})" }
    end
    # the red band around it is unbroken where the sprite passed
    (10...28).each { |x| assert_equal Color.resolve(:red), screen.pixel(x, 46), "red band torn at x=#{x}" }
    assert_equal BLOCK * BLOCK, count_color(screen, :white), "the sprite left a trail across the scenery"
  end

  # ---- it moves, and leaves no trail ----

  def test_moving_the_sprite_leaves_no_trail
    prog = sprite_program(frames: 20) { |hero| hero.x += 2 } # drift right every frame
    screen = game_player.run(prog).screen

    # exactly one block of red survives, wherever it ended up — no smear
    assert_equal BLOCK * BLOCK, count_color(screen, :red), "a trail of red was left behind"
    # it actually moved: the start cells are field-coloured again
    assert_equal Color.resolve(FIELD), screen.pixel(START[0] + 1, START[1] + 1), "the start cell wasn't restored"
    # and the block sits to the right of where it began
    moved = (0...240).any? { |x| x > START[0] + BLOCK && (0...160).any? { |y| screen.pixel(x, y) == Color.resolve(:red) } }
    assert moved, "the sprite didn't move right"
  end

  # Two overlapping sprites that both move — the case the single-sprite test above
  # cannot reach, and the one the repaint gets wrong if its two passes run the same way
  # round.
  #
  # A sprite remembers what was under it when it drew, so where two overlap the front
  # one's memory holds the back one's pixels. Putting them back has to undo the drawing
  # exactly — front first. Erase the back one first and the front one's restore paints
  # those borrowed pixels over background already cleaned, and nothing repaints them: a
  # stale copy sits there for the rest of the game.
  #
  # So the tell is the overlap square once both have left it.
  def test_two_overlapping_sprites_leave_no_copy_of_each_other_behind
    b = VBlank::Builder.new
    b.instance_eval do
      screen :bitmap
      image(:blob_a, "#" => :green) { (["#" * 8] * 8).join("\n") }
      image(:blob_b, "#" => :red) { (["#" * 8] * 8).join("\n") }
      clear_screen :blue

      back = sprite :blob_a, at: [50, 50]
      front = sprite :blob_b, at: [54, 50] # overlaps the right half of the green one
      frame = 0
      game_loop do
        frame += 1
        front.move_to 120, 50 if frame == 2 # the front one leaves first...
        back.move_to 50, 130 if frame == 3  # ...then the back one
      end
    end
    b.finalize_program
    screen = game_player.run(b.program, frames: 6).screen

    whole_sprite = 8 * 8 # these two are 8x8, not the 4x4 BLOCK the rest of the file uses

    assert_equal Color.resolve(:blue), screen.pixel(55, 52),
                 "a copy of the sprite behind was left in the overlap"
    assert_equal whole_sprite, count_color(screen, :green), "there is more than one green block"
    assert_equal whole_sprite, count_color(screen, :red), "there is more than one red block"
  end

  # The same in a game whose layers put the sprites in another order than they were declared in
  # (SpriteGames#layered_blobs_program).
  private def layered_blobs(frames:, **order, &each_frame)
    game_player.run(layered_blobs_program(**order, &each_frame), frames: frames).screen
  end

  private def assert_whole_blobs(screen, colors, told = nil)
    colors.each { |color| assert_equal WHOLE_BLOB, count_color(screen, color), ["pixels of #{color}", told].compact.join(", ") }
  end

  def test_overlapping_sprites_layered_against_their_declaration_leave_nothing_behind
    screen = layered_blobs(declared: %i[red green], stack: %i[green red], frames: 12)

    assert_equal Color.resolve(:black), screen.pixel(55, 54), "a piece of a sprite was left in the overlap"
    assert_whole_blobs(screen, %i[red green])
  end

  def test_three_overlapping_sprites_leave_nothing_behind_whatever_order_they_are_declared_in
    BLOB_PLACES.keys.permutation do |declared|
      screen = layered_blobs(declared: declared, stack: %i[red green white], frames: 12)
      assert_whole_blobs(screen, declared, "declared #{declared.join(", ")}")
    end
  end

  def test_a_layered_sprite_hidden_and_shown_again_over_another_leaves_nothing_behind
    hide_and_show = proc do |blobs, frame|
      blobs[:red].hide if frame == 2
      blobs[:red].show if frame == 4
    end
    away = layered_blobs(declared: %i[red green], stack: %i[green red], frames: 3, &hide_and_show)
    assert_equal 0, count_color(away, :red), "the front sprite is hidden"
    assert_whole_blobs(away, %i[green], "with the front one hidden")

    screen = layered_blobs(declared: %i[red green], stack: %i[green red], frames: 12, &hide_and_show)
    assert_whole_blobs(screen, %i[red green])
  end

  def test_the_sprite_in_the_front_layer_is_drawn_on_top_while_they_overlap
    [1, 2, 5].each do |frames|
      screen = layered_blobs(declared: %i[red white green], stack: %i[white green red], frames: frames)
      assert_whole_blobs(screen, %i[red], "after #{frames} frames")
      assert_equal Color.resolve(:green), screen.pixel(54, 60), "the middle one is over the back one"
    end
  end

  # Clearing the screen takes the sprites off it, so what the setting up paints after that is under
  # them, though a sprite of a layer behind was declared in between.
  def test_a_wall_painted_after_a_clear_is_kept_under_layered_sprites
    program = VBlank.game("LAYERWALL", consoles: [game_console]) do
      screen :bitmap
      layers :back, :front
      image(:blob_red, "#" => :red) { (["#" * 8] * 8).join("\n") }
      image(:blob_green, "#" => :green) { (["#" * 8] * 8).join("\n") }
      front = layer(:front) { sprite :blob_red, at: [50, 50] }
      clear_screen :black
      back = layer(:back) { sprite :blob_green, at: [54, 53] }
      fill_rect 48, 50, 4, 4, :white
      frame = 0
      game_loop do
        frame += 1
        front.move_to(100, 20) if frame == 3
        back.move_to(100, 50) if frame == 4
      end
    end.program(console: game_console, variant: VBlank::Testing.variant)
    screen = game_player.run(program, frames: 8).screen

    assert_equal 4 * 4, count_color(screen, :white), "the wall has a hole where the sprite stood"
    assert_whole_blobs(screen, %i[red green])
  end

  # A scene's sprite is declared after the ones above the loop, and here goes behind both of them:
  # one of the two is in no layer, and the order of those two is the one the whole game gives.
  def test_a_scenes_layered_sprite_leaves_no_piece_of_the_ones_above_the_loop
    program = VBlank.game("LAYERSCENE", consoles: [game_console]) do
      screen :bitmap
      layers :back, :front
      %i[red green white].each { |color| image(:"blob_#{color}", "#" => color) { (["#" * 8] * 8).join("\n") } }
      clear_screen :black
      red = layer(:front) { sprite :blob_red, at: [50, 50] }
      green = sprite :blob_green, at: [54, 53]
      frame = 0
      mode = 0
      scene :only do
        layer(:back) { sprite :blob_white, at: [100, 80] }
      end
      game_loop do
        frame += 1
        red.move_to(100, 20) if frame == 4
        green.move_to(100, 50) if frame == 5
        case mode
        when 0 then call :only
        end
      end
    end.program(console: game_console, variant: VBlank::Testing.variant)

    assert_whole_blobs(game_player.run(program, frames: 10).screen, %i[red green white])
  end

  def test_steering_with_held_input_moves_the_sprite
    prog = sprite_program(frames: 15) { |hero| hero.x += 2 if held(:right) }
    i = game_player.input_each_frame { |_f| [:right] }.run(prog)
    assert_operator i.sprite(:block).x, :>, START[0], "holding right didn't move the sprite"
    assert_equal BLOCK * BLOCK, count_color(i.screen, :red), "held-move left a trail"
  end

  # ---- directional move: say it the way the player thinks it ----

  def test_move_by_direction_steps_the_right_way
    # Press left then up-right; the sprite should end up moved accordingly, in pixels.
    prog = VBlank.game("DIRMOVE", consoles: [game_console]) do
      screen :bitmap
      image(:block, "#" => :red) { "####\n####\n####\n####" }
      clear_screen FIELD
      hero = sprite :block, at: START
      game_loop do
        wait_vblank
        after(4) { halt }
        after(1) { hero.move :left, by: 3 }      # x: 100 -> 97
        after(2) { hero.move :up_right, by: 2 }  # x: 97 -> 99, y: 60 -> 58
      end
    end.program(console: game_console, variant: VBlank::Testing.variant)
    i = game_player.run(prog)
    assert_equal 99, i.sprite(:block).x, "left then up_right didn't land x where expected"
    assert_equal 58, i.sprite(:block).y, "up_right didn't move y up"
    assert_equal BLOCK * BLOCK, count_color(i.screen, :red), "a directional move left a trail"
  end

  def test_an_unknown_direction_is_a_friendly_error
    err = assert_raises(ArgumentError) do
      Builder.new.instance_eval do
        screen :bitmap
        image(:b, "#" => :red) { "##\n##" }
        sprite(:b, at: [0, 0]).move(:sideways)
      end
    end
    assert_match(/sideways/, err.message)
    assert_match(/direction/, err.message)
  end

  # ---- hide restores the background; show brings it back ----

  def test_hide_removes_the_sprite_and_show_brings_it_back
    hidden = game_player.input_each_frame { |f| f >= 2 ? [:a] : [] }
                 .run(sprite_program(frames: 6) { |hero| hero.hide if pressed(:a) }).screen
    assert_equal 0, count_color(hidden, :red), "hide left the sprite on screen"
    assert_equal Color.resolve(FIELD), hidden.pixel(START[0] + 1, START[1] + 1), "hide didn't restore the field"

    shown = game_player.input_each_frame { |f| f == 2 ? [:a] : (f == 4 ? [:b] : []) }
                .run(sprite_program(frames: 8) do |hero|
                  hero.hide if pressed(:a)
                  hero.show if pressed(:b)
                end).screen
    assert_equal BLOCK * BLOCK, count_color(shown, :red), "show didn't bring the sprite back"
  end

  # ---- a sprite that arrives late (a boss): reserved up front, shown on cue ----

  # A boss declared shown: false, revealed on `show_on`, with the run halted on
  # `halt_on` so the screen is read at a known frame.
  private def boss_program(show_on:, halt_on:)
    builder = Builder.new
    builder.instance_eval do
      screen :bitmap
      image(:boss, "#" => :red) { "####\n####\n####\n####" }
      clear_screen FIELD
      boss = sprite :boss, at: [50, 50], shown: false
      game_loop do
        wait_vblank
        after(show_on) { boss.show }
        after(halt_on) { halt }
      end
    end
    builder.finalize_program
    builder.program
  end

  def test_a_hidden_sprite_stays_dark_until_it_is_shown
    # Halt before the reveal: the boss (its RAM reserved all along) has drawn nothing.
    before = game_player.run(boss_program(show_on: 5, halt_on: 3)).screen
    assert_equal 0, count_color(before, :red), "a hidden sprite drew before it was shown"

    # Reveal on frame 3, halt on 6: the boss has appeared at its declared spot.
    after_show = game_player.run(boss_program(show_on: 3, halt_on: 6)).screen
    assert_equal BLOCK * BLOCK, count_color(after_show, :red), "the boss didn't appear after show"
    assert_equal Color.resolve(:red), after_show.pixel(52, 52), "the boss isn't at its declared spot"
  end

  # ---- reading a sprite back by name ----

  # Two walkers turning between two pictures, each named for itself, and a banner showing the flag
  # image. The second walker turns right, steps on 3 a pass and is hidden at its third; the first stands.
  private def walkers_program(kind)
    builder = Builder.new
    builder.instance_eval do
      screen kind
      image(:left, "#" => :red) { "####\n####\n####\n####" }
      image(:right, "#" => :green) { "####\n####\n####\n####" }
      image(:flag, "#" => :white) { "####\n####\n####\n####" }
      sprite :walker1, at: [10, 20], facing: { left: :left, right: :right }
      second = sprite :walker2, at: [40, 50], facing: { left: :left, right: :right }
      sprite :banner, image: :flag, at: [90, 30]
      steps = 0
      game_loop do
        if steps < 3
          steps += 1
          second.x += 3
          second.face :right
          second.hide if steps == 3
        end
      end
    end
    builder.finalize_program
    builder.program
  end

  def test_a_sprite_is_read_by_its_name_whatever_image_it_shows
    %i[bitmap tiled].each do |kind|
      played = game_player.run(walkers_program(kind), frames: 10)

      first = played.sprite(:walker1)
      second = played.sprite(:walker2)
      banner = played.sprite(:banner)
      assert_equal [10, 20, true, :left], [first.x, first.y, first.shown?, first.pose], "on #{kind}"
      assert_equal [49, 50, false, :right], [second.x, second.y, second.shown?, second.pose], "on #{kind}"
      assert_equal [90, 30, :flag], [banner.x, banner.y, banner.pose], "on #{kind}"
    end
  end

  def test_a_name_no_sprite_has_is_refused_naming_the_ones_there_are
    played = game_player.run(walkers_program(:tiled), frames: 2)
    error = assert_raises(ArgumentError) { played.sprite(:walker3) }

    assert_match "no sprite :walker3", error.message
    assert_match ":walker2", error.message
  end

  def test_a_name_several_sprites_share_says_to_name_each
    builder = Builder.new
    builder.instance_eval do
      screen :tiled
      image(:dot, "#" => :white) { "####\n####\n####\n####" }
      2.times { |n| sprite :dot, at: [10 * n, 10] }
      game_loop {}
    end
    builder.finalize_program
    error = assert_raises(ArgumentError) { game_player.run(builder.program, frames: 2).sprite(:dot) }

    assert_match "2 sprites are called :dot", error.message
    assert_match "image: :dot", error.message
  end

  # Its bits were taken as a count of pixels, which put the sprite off the screen.
  def test_a_place_that_holds_a_fraction_is_refused
    %i[bitmap tiled].product([0, 1]).each do |kind, coordinate|
      error = assert_raises(VBlank::BuildError, ArgumentError, "coordinate #{coordinate} on #{kind}") do
        VBlank.game("FRACT", consoles: [game_console]) do
          screen kind
          image(:dot, "#" => :white) { "##" }
          across = 0.5
          game_loop do
            across += 0.25
            coordinate.zero? ? sprite(:dot, at: [across, 16]) : sprite(:dot, at: [16, across])
          end
        end.program(console: game_console)
      end

      assert_match "Sprite :dot was given a number that holds a fraction in `at:`", error.message
      assert_match ["at: [across.to_i, 16]", "at: [16, down.to_i]"][coordinate], error.message
    end
  end

  def test_an_image_beside_facing_is_refused
    error = assert_raises(ArgumentError) do
      Builder.new.instance_eval do
        screen :tiled
        image(:dot, "#" => :white) { "####\n####\n####\n####" }
        sprite :spot, image: :dot, facing: { left: :dot, right: :dot }, at: [0, 0]
      end
    end

    assert_match "both image: and facing:", error.message
  end

  # ---- misuse ----

  def test_a_sprite_of_an_undefined_image_is_a_friendly_error
    err = assert_raises(ArgumentError) do
      Builder.new.instance_eval do
        screen :bitmap
        sprite :ghost, at: [0, 0]
      end
    end
    assert_match(/ghost/, err.message)
    assert_match(/image/, err.message)
  end
end
