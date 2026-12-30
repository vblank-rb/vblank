# frozen_string_literal: true

require "test_helper"

# The game of a scene's own sprite behind others as the scene changes, for the tests below and the
# Advance's cartridge (test/lowering/gba/vblank/builder/test_sprite_cartridge.rb).
module SceneSpriteInTurnGames
  PLACES = { green: [54, 53], white: [47, 55], red: [50, 50] }.freeze
  ENDS = { green: [100, 50], white: [100, 80], red: [100, 20] }.freeze
  WHOLE = 8 * 8

  # The pass a game changes scene on, in the games below, and the pass its sprites have parted by.
  CHANGE = 4
  PARTED = 13

  # A green sprite of scene :one's own behind a red one every scene shows. The scene changes on
  # pass CHANGE, written in the game loop or in the scene itself (+change_in+), and back on
  # +back_on+. The red one leaves on pass 9. +others+ adds a white one: { white: :all } for one
  # every scene shows, { white: :two } for scene :two's own. +stack+ is the layers, back to front.
  private def handover_program(change_in, stack: %i[green red], others: {}, back_on: nil)
    VBlank.game("HANDOVER", consoles: [game_console]) do
      screen :bitmap
      layers(*stack)
      %i[green white red].each { |color| image(:"blob_#{color}", "#" => color) { (["#" * 8] * 8).join("\n") } }
      clear_screen :black
      red = layer(:red) { sprite :blob_red, at: PLACES[:red] }
      white = layer(:white) { sprite :blob_white, at: PLACES[:white] } if others[:white] == :all
      pass = 0
      mode = 0
      scene(:one) do
        layer(:green) { sprite :blob_green, at: PLACES[:green] }
        mode = 1 if pass == CHANGE && change_in == :scene
      end
      scene(:two) do
        layer(:white) { sprite :blob_white, at: PLACES[:green] } if others[:white] == :two
        pass += 0
      end
      game_loop do
        pass += 1
        mode = 1 if pass == CHANGE && change_in == :loop
        mode = 0 if pass == back_on
        red.move_to(*ENDS[:red]) if pass == 9
        white.move_to(*ENDS[:white]) if white && pass == 10
        case mode
        when 0 then call :one
        when 1 then call :two
        end
      end
    end.program(console: game_console, variant: VBlank::Testing.variant)
  end
end

# Games whose two scenes draw on screens of different kinds, with a sprite behind another one:
# one game hides and shows sprites in both scenes, and one gives each scene a sprite of its own to
# leave with. For the tests below and the Advance's cartridge
# (test/lowering/gba/vblank/builder/test_sprite_cartridge.rb).
module ScreenKindInTurnGames
  KINDS = { plain: [:bitmap, {}], tear_free: [:bitmap, { tear_free: true }], tiled: [:tiled, {}] }.freeze

  # The passes the second scene takes over and gives back on.
  SECOND_SCENE_FROM = 6
  SECOND_SCENE_TO = 12

  GREEN_RED = %i[green red].freeze
  GREEN_WHITE_RED = %i[green white red].freeze

  private def square_art = (["#" * 8] * 8).join("\n")

  # A green sprite behind a red one, both shown by every scene. The first scene shows the red one
  # again, and the second hides it. With +back_in+ :scenes the first scene hides the green one and
  # the second shows it. With :loop the game loop hides it, so that only the front one has lines
  # in both modes, and nothing is in front of it.
  private def hide_show_across_screens(first, second, back_in: :scenes)
    kinds = KINDS.values_at(first, second)
    art = square_art
    VBlank.game("KINDHIDE", consoles: [game_console]) do
      screen :bitmap
      GREEN_RED.each { |color| image(:"blob_#{color}", "#" => color) { art } }
      back = sprite :blob_green, at: [10, 10]
      front = sprite :blob_red, at: [14, 14]
      pass = 0
      mode = 0
      scene(:one) do
        screen kinds[0][0], **kinds[0][1]
        back.hide if pass == 3 && back_in == :scenes
        front.show if pass == 16
      end
      scene(:two) do
        screen kinds[1][0], **kinds[1][1]
        front.hide if pass == 8
        back.show if pass == 9 && back_in == :scenes
      end
      game_loop do
        pass += 1
        mode = 1 if pass == SECOND_SCENE_FROM
        mode = 0 if pass == SECOND_SCENE_TO
        back.hide if pass == 3 && back_in == :loop
        case mode
        when 0 then call :one
        when 1 then call :two
        end
      end
    end.program(console: game_console, variant: VBlank::Testing.variant)
  end

  # A red sprite every scene shows, in front, and behind it a green one of scene :one's own and a
  # white one of scene :two's. The red one leaves them both on pass 18.
  private def leave_across_screens(first, second)
    kinds = KINDS.values_at(first, second)
    art = square_art
    VBlank.game("KINDLEAVE", consoles: [game_console]) do
      screen :bitmap
      layers :back, :front
      GREEN_WHITE_RED.each { |color| image(:"blob_#{color}", "#" => color) { art } }
      front = layer(:front) { sprite :blob_red, at: [14, 14] }
      pass = 0
      mode = 0
      scene(:one) do
        screen kinds[0][0], **kinds[0][1]
        layer(:back) { sprite :blob_green, at: [10, 10] }
        pass += 0
      end
      scene(:two) do
        screen kinds[1][0], **kinds[1][1]
        layer(:back) { sprite :blob_white, at: [18, 10] }
        pass += 0
      end
      game_loop do
        pass += 1
        mode = 1 if pass == SECOND_SCENE_FROM
        mode = 0 if pass == SECOND_SCENE_TO
        front.move_to(30, 30) if pass == 18
        case mode
        when 0 then call :one
        when 1 then call :two
        end
      end
    end.program(console: game_console, variant: VBlank::Testing.variant)
  end

  # The pixels of each colour after each of +passes+, against what +wanted+ gives for the pass.
  private def assert_pixels_by_pass(program, passes, colors, label)
    shown = passes.map do |pass|
      screen = game_player.run(program, frames: pass).screen
      [pass, *colors.map { |color| count(screen, color) }]
    end
    assert_equal passes.map { |pass| [pass, *yield(pass)] }, shown, "pass, #{colors.join(', ')}: #{label}"
  end

  private def count(screen, color)
    want = VBlank::Graphics::Color.resolve(color)
    240.times.sum { |x| 160.times.count { |y| screen.pixel(x, y) == want } }
  end

  # The green and red pixels of #hide_show_across_screens, where both scenes are painted.
  private def hide_show_painted_pixels(pass)
    case pass
    when 1..2, 16.. then [48, 64]
    when 3..7 then [0, 64]
    when 8 then [0, 0]
    else [64, 0]
    end
  end

  # ...and the green, red and white of #leave_across_screens.
  private def leave_painted_pixels(pass)
    case pass
    when 1, SECOND_SCENE_FROM, SECOND_SCENE_TO then [0, 64, 0]
    when 2..5, 13..18 then [48, 64, 0]
    when 7..11 then [0, 64, 48]
    else [64, 64, 0]
    end
  end
end

# Sprites hidden and shown behind others that overlap them, on a painted screen. Each remembers the
# pixels of those behind it, so one hidden or shown by itself would leave a piece of one sprite in
# what another remembers, and on the picture for good once they part.
#
# Every game here is played three ways: with no layers, with layers in the order the sprites are
# declared in, and with layers in the opposite order. The green sprite is the back one each time.
class TestSpritesInTurn < Minitest::Test
  include SharedConstants
  include SceneSpriteInTurnGames
  include ScreenKindInTurnGames

  # Where green and red overlap and white is not, and where green alone is.
  OVERLAP = [56, 54].freeze
  GREEN_ALONE = [60, 60].freeze

  # The order the sprites are declared in and the layers, back to front, for +colors+ back to front.
  private def ways(colors)
    { "no layers" => [colors, nil], "layers as declared" => [colors, colors],
      "layers the other way round" => [colors.reverse, colors] }
  end

  # +colors+ are the sprites, back to front. They leave one a pass from pass 8 on. The block is run
  # each pass, with the sprites by colour and the pass.
  private def blobs_program(declared, stack, &each_pass)
    VBlank.game("INTURN", consoles: [game_console]) do
      screen :bitmap
      layers(*stack) if stack
      declared.each { |color| image(:"blob_#{color}", "#" => color) { (["#" * 8] * 8).join("\n") } }
      clear_screen :black # with three sprites, the 4 colours a Color shows in a square
      blobs = declared.to_h do |color|
        [color, stack ? layer(color) { sprite :"blob_#{color}", at: PLACES[color] } : sprite(:"blob_#{color}", at: PLACES[color])]
      end
      pass = 0
      game_loop do
        pass += 1
        instance_exec(blobs, pass, &each_pass)
        blobs.each_with_index { |(color, blob), nth| blob.move_to(*ENDS[color]) if pass == 8 + nth }
      end
    end.program(console: game_console, variant: VBlank::Testing.variant)
  end

  # Play the game each way and hand the block what it played after so many passes, as a reader.
  private def played_each_way(colors, each_pass)
    ways(colors).each do |way, (declared, stack)|
      program = blobs_program(declared, stack, &each_pass)
      yield way, ->(passes) { game_player.run(program, frames: passes).screen }
    end
  end

  private def assert_shown(screen, wanted, label)
    wanted.each { |color, pixels| assert_equal pixels, count(screen, color), "pixels of #{color}, #{label}" }
  end

  private def assert_color(color, screen, at, label)
    assert_equal Color.resolve(color), screen.pixel(*at), label
  end

  # A sprite painted into the picture is not on a screen of tiles.
  def test_a_sprite_hidden_and_shown_in_a_painted_and_a_tiled_scene_stays_whole
    assert_pixels_by_pass(hide_show_across_screens(:plain, :tiled), 1..18, %i[green red], "painted then tiles") do |pass|
      case pass
      when 1..2, 16.. then [48, 64]
      when 3..5 then [0, 64]
      when 6..12 then [0, 0]
      else [64, 0]
      end
    end
    assert_pixels_by_pass(hide_show_across_screens(:tiled, :plain), 1..18, %i[green red], "tiles then painted") do |pass|
      case pass
      when 7 then [0, 64]
      when 9..11 then [64, 0]
      else [0, 0]
      end
    end
  end

  def test_a_front_sprite_hidden_in_one_of_a_painted_and_a_tiled_scene_stays_whole
    assert_pixels_by_pass(hide_show_across_screens(:plain, :tiled, back_in: :loop), 1..18, %i[green red], "painted then tiles") do |pass|
      case pass
      when 1..2 then [48, 64]
      when 3..5, 16.. then [0, 64]
      else [0, 0]
      end
    end
  end

  # A scene's sprite on a screen of tiles is one the console draws, so it is on the picture as far
  # behind as the console draws (Testing#framework_drawing_lag).
  def test_a_scenes_sprite_leaves_whole_between_a_painted_and_a_tiled_scene
    lag = framework_drawing_lag
    assert_pixels_by_pass(leave_across_screens(:plain, :tiled), 1..19, %i[green red white], "painted then tiles") do |pass|
      case pass
      when SECOND_SCENE_FROM...SECOND_SCENE_TO then [0, 0, pass - lag >= SECOND_SCENE_FROM ? 64 : 0]
      when SECOND_SCENE_TO then [0, 0, 0]
      else leave_painted_pixels(pass)
      end
    end
    assert_pixels_by_pass(leave_across_screens(:tiled, :plain), 1..19, %i[green red white], "tiles then painted") do |pass|
      case pass
      when 1...SECOND_SCENE_FROM then [pass - lag >= 1 ? 64 : 0, 0, 0]
      when SECOND_SCENE_FROM then [0, 0, 0]
      when SECOND_SCENE_FROM...SECOND_SCENE_TO then [0, 64, 48]
      else [pass - lag >= SECOND_SCENE_TO ? 64 : 0, 0, 0]
      end
    end
  end

  # The Advance's cartridge refuses a painted sprite on a tear-free screen, so the pairs with one
  # have no test on it (test/lowering/gba/).
  def test_a_sprite_hidden_and_shown_in_a_plain_and_a_tear_free_scene_stays_whole
    [%i[plain tear_free], %i[tear_free plain]].each do |first, second|
      assert_pixels_by_pass(hide_show_across_screens(first, second), 1..18, %i[green red], "#{first} then #{second}") do |pass|
        hide_show_painted_pixels(pass)
      end
    end
  end

  def test_a_front_sprite_hidden_in_one_of_a_plain_and_a_tear_free_scene_stays_whole
    [%i[plain tear_free], %i[tear_free plain]].each do |first, second|
      assert_pixels_by_pass(hide_show_across_screens(first, second, back_in: :loop), 1..18, %i[green red], "#{first} then #{second}") do |pass|
        case pass
        when 1..2 then [48, 64]
        when 3..7, 16.. then [0, 64]
        else [0, 0]
        end
      end
    end
  end

  def test_a_scenes_sprite_leaves_whole_between_a_plain_and_a_tear_free_scene
    [%i[plain tear_free], %i[tear_free plain]].each do |first, second|
      assert_pixels_by_pass(leave_across_screens(first, second), 1..19, %i[green red white], "#{first} then #{second}") do |pass|
        leave_painted_pixels(pass)
      end
    end
  end

  def test_a_sprite_hidden_and_shown_in_a_tear_free_and_a_tiled_scene_stays_whole
    assert_pixels_by_pass(hide_show_across_screens(:tear_free, :tiled), 1..18, %i[green red], "tear-free then tiles") do |pass|
      case pass
      when 1..2, 16.. then [48, 64]
      when 3..5 then [0, 64]
      when 6..12 then [0, 0]
      else [64, 0]
      end
    end
    assert_pixels_by_pass(hide_show_across_screens(:tiled, :tear_free), 1..18, %i[green red], "tiles then tear-free") do |pass|
      case pass
      when 7 then [0, 64]
      when 9..11 then [64, 0]
      else [0, 0]
      end
    end
  end

  # The console draws the scene's sprite on a screen of tiles as far behind as it draws.
  def test_a_scenes_sprite_leaves_whole_between_a_tear_free_and_a_tiled_scene
    lag = framework_drawing_lag
    assert_pixels_by_pass(leave_across_screens(:tear_free, :tiled), 1..19, %i[green red white], "tear-free then tiles") do |pass|
      case pass
      when SECOND_SCENE_FROM...SECOND_SCENE_TO then [0, 0, pass - lag >= SECOND_SCENE_FROM ? 64 : 0]
      when SECOND_SCENE_TO then [0, 0, 0]
      else leave_painted_pixels(pass)
      end
    end
    assert_pixels_by_pass(leave_across_screens(:tiled, :tear_free), 1..19, %i[green red white], "tiles then tear-free") do |pass|
      case pass
      when 1...SECOND_SCENE_FROM then [pass - lag >= 1 ? 64 : 0, 0, 0]
      when SECOND_SCENE_FROM then [0, 0, 0]
      when SECOND_SCENE_FROM...SECOND_SCENE_TO then [0, 64, 48]
      else [pass - lag >= SECOND_SCENE_TO ? 64 : 0, 0, 0]
      end
    end
  end

  def test_the_back_sprite_hidden_for_good_leaves_nothing_behind
    hide = proc { |blobs, pass| blobs[:green].hide if pass == 3 }
    played_each_way(%i[green red], hide) do |way, after|
      assert_shown after.call(12), { green: 0, red: WHOLE }, way
    end
  end

  def test_the_back_sprite_hidden_and_shown_on_a_later_pass_leaves_nothing_behind
    hide_and_show = proc do |blobs, pass|
      blobs[:green].hide if pass == 3
      blobs[:green].show if pass == 5
    end
    played_each_way(%i[green red], hide_and_show) do |way, after|
      assert_shown after.call(12), { green: WHOLE, red: WHOLE }, way
    end
  end

  # The hide and the show are each on the picture of the pass they are written for.
  def test_the_front_sprite_stays_whole_as_the_back_one_goes_and_comes
    hide_and_show = proc do |blobs, pass|
      blobs[:green].hide if pass == 3
      blobs[:green].show if pass == 5
    end
    played_each_way(%i[green red], hide_and_show) do |way, after|
      { 2 => true, 3 => false, 4 => false, 5 => true, 6 => true }.each do |pass, shown|
        screen = after.call(pass)
        label = "#{way}, pass #{pass}"
        assert_shown screen, { red: WHOLE }, label
        assert_color :red, screen, OVERLAP, "the front one is on top, #{label}"
        assert_color(shown ? :green : :black, screen, GREEN_ALONE, "the back one #{shown ? "shows" : "is hidden"}, #{label}")
      end
    end
  end

  def test_the_back_sprite_hidden_and_shown_in_one_pass_stays_behind
    both = proc do |blobs, pass|
      if pass == 3
        blobs[:green].hide
        blobs[:green].show
      end
    end
    played_each_way(%i[green red], both) do |way, after|
      same_pass = after.call(3)
      assert_shown same_pass, { red: WHOLE }, "#{way}, on the pass"
      assert_color :green, same_pass, GREEN_ALONE, "the back one shows, #{way}"
      assert_shown after.call(12), { green: WHOLE, red: WHOLE }, way
    end
  end

  def test_the_middle_one_of_three_hidden_and_shown_leaves_nothing_behind
    hide_and_show = proc do |blobs, pass|
      blobs[:white].hide if pass == 3
      blobs[:white].show if pass == 5
    end
    played_each_way(%i[green white red], hide_and_show) do |way, after|
      before = after.call(2)
      assert_shown after.call(3), { white: 0, red: WHOLE }, "#{way}, hidden"
      again = after.call(5)
      %i[green white red].each { |color| assert_equal count(before, color), count(again, color), "#{color} again, #{way}" }
      assert_shown after.call(13), { green: WHOLE, white: WHOLE, red: WHOLE }, way
    end
  end

  # The front one touches the middle one and not the back one. The middle one has to come off as
  # the back one goes, so the front one, which remembers its pixels, does too.
  def test_a_sprite_that_touches_the_back_one_only_through_another_leaves_nothing_behind
    chain = proc do |blobs, pass|
      blobs[:green].move_to(40, 40) if pass == 1
      blobs[:white].move_to(46, 40) if pass == 1
      blobs[:red].move_to(52, 40) if pass == 1
      blobs[:green].hide if pass == 4
    end
    played_each_way(%i[green white red], chain) do |way, after|
      on_the_pass = after.call(4)
      assert_shown on_the_pass, { green: 0, white: WHOLE - 16, red: WHOLE }, "#{way}, on the pass"
      assert_shown after.call(13), { green: 0, white: WHOLE, red: WHOLE }, way
    end
  end

  # A move and a turn show at the next pass, as they do in a game that hides nothing.
  def test_a_front_sprite_moved_and_turned_as_the_back_one_hides_changes_at_the_next_pass
    program = VBlank.game("TURNLATER", consoles: [game_console]) do
      screen :bitmap
      image(:back, "#" => :green) { (["#" * 8] * 8).join("\n") }
      image(:one, "#" => :red) { (["#" * 8] * 8).join("\n") }
      image(:other, "#" => :white) { (["#" * 8] * 8).join("\n") }
      clear_screen :black
      back = sprite :back, at: [54, 53]
      front = sprite :front, at: [50, 50], facing: { left: :one, right: :other }
      pass = 0
      game_loop do
        pass += 1
        front.face :right if pass == 3
        front.x += 40 if pass == 3
        back.hide if pass == 3
      end
    end.program(console: game_console, variant: VBlank::Testing.variant)

    on_the_pass = game_player.run(program, frames: 3).screen
    assert_shown on_the_pass, { green: 0, red: WHOLE, white: 0 }, "on the pass"
    assert_color :red, on_the_pass, [50, 50], "the front one is where it was"
    assert_shown game_player.run(program, frames: 4).screen, { green: 0, red: 0, white: WHOLE }, "a pass later"
  end

  # What the game paints over a sprite stays until the next pass, and a sprite hidden somewhere else
  # on the screen does not take it off sooner.
  def test_paint_over_a_front_sprite_stays_as_one_that_does_not_touch_it_hides
    program = VBlank.game("PAINTSTAYS", consoles: [game_console]) do
      screen :bitmap
      image(:back, "#" => :green) { (["#" * 8] * 8).join("\n") }
      image(:front, "#" => :red) { (["#" * 8] * 8).join("\n") }
      clear_screen :black
      back = sprite :back, at: [20, 20]
      sprite :front, at: [50, 50]
      pass = 0
      game_loop do
        pass += 1
        fill_rect 52, 52, 4, 4, :white if pass == 3
        back.hide if pass == 3
      end
    end.program(console: game_console, variant: VBlank::Testing.variant)

    assert_shown game_player.run(program, frames: 3).screen, { green: 0, white: 4 * 4 }, "on the pass"
  end

  # The back sprite is a scene's own, and the front one every scene shows.
  def test_a_scenes_sprite_hidden_and_shown_behind_one_every_scene_shows
    program = VBlank.game("INSCENE", consoles: [game_console]) do
      screen :bitmap
      layers :back, :front
      image(:green, "#" => :green) { (["#" * 8] * 8).join("\n") }
      image(:red, "#" => :red) { (["#" * 8] * 8).join("\n") }
      clear_screen :black
      front = layer(:front) { sprite :red, at: [50, 50] }
      pass = 0
      mode = 0
      scene :only do
        back = layer(:back) { sprite :green, at: [54, 53] }
        back.hide if pass == 4
        back.show if pass == 6
        back.move_to(100, 50) if pass == 9
      end
      game_loop do
        pass += 1
        front.move_to(100, 20) if pass == 8
        case mode
        when 0 then call :only
        end
      end
    end.program(console: game_console, variant: VBlank::Testing.variant)

    [4, 6].each { |pass| assert_shown game_player.run(program, frames: pass).screen, { red: WHOLE }, "pass #{pass}" }
    assert_shown game_player.run(program, frames: 13).screen, { green: WHOLE, red: WHOLE }, "apart"
  end

  # A sprite hidden while painting is held to an area is rubbed out inside it. One in front that
  # reaches out of the area is still whole, and still leaves nothing when it moves.
  def test_a_front_sprite_reaching_out_of_an_area_is_whole_as_one_inside_hides
    program = VBlank.game("INAREA", consoles: [game_console]) do
      screen :bitmap
      image(:green, "#" => :green) { (["#" * 8] * 8).join("\n") }
      image(:red, "#" => :red) { (["#" * 8] * 8).join("\n") }
      clear_screen :black
      back = sprite :green, at: [50, 50]
      front = sprite :red, at: [54, 53]
      pass = 0
      game_loop do
        pass += 1
        inside(48, 48, 10, 10) { back.hide if pass == 3 }
        front.move_to(100, 20) if pass == 6
      end
    end.program(console: game_console, variant: VBlank::Testing.variant)

    [3, 5, 9].each do |pass|
      assert_shown game_player.run(program, frames: pass).screen, { green: 0, red: WHOLE }, "pass #{pass}"
    end
  end

  # A change written in the loop is on the picture of that pass, and one in the scene, which has
  # run by then, on the next.
  private def assert_leaves_on_its_pass(change_in, program)
    gone_on = change_in == :loop ? CHANGE : CHANGE + 1
    before = game_player.run(program, frames: gone_on - 1).screen
    assert_color :green, before, GREEN_ALONE, "still up the pass before, changed in the #{change_in}"
    assert_shown before, { red: WHOLE }, "the pass before, changed in the #{change_in}"
    assert_shown game_player.run(program, frames: gone_on).screen, { green: 0, red: WHOLE }, "gone, changed in the #{change_in}"
  end

  def test_a_scenes_sprite_behind_another_goes_whole_as_the_scene_changes
    %i[loop scene].each do |change_in|
      program = handover_program(change_in)
      assert_leaves_on_its_pass(change_in, program)
      assert_shown game_player.run(program, frames: PARTED).screen, { green: 0, red: WHOLE }, "parted, changed in the #{change_in}"
    end
  end

  # With no layers a scene's sprite is behind one of a `func` declared after the scene.
  def test_a_scenes_sprite_behind_a_funcs_goes_whole_with_no_layers
    %i[loop scene].each do |change_in|
      program = VBlank.game("FUNCFRONT", consoles: [game_console]) do
        screen :bitmap
        %i[green red].each { |color| image(:"blob_#{color}", "#" => color) { (["#" * 8] * 8).join("\n") } }
        clear_screen :black
        pass = 0
        mode = 0
        scene(:one) do
          sprite :blob_green, at: PLACES[:green]
          mode = 1 if pass == CHANGE && change_in == :scene
        end
        scene(:two) { pass += 0 }
        func(:hero) do
          red = sprite :blob_red, at: PLACES[:red]
          red.move_to(*ENDS[:red]) if pass == 9
        end
        game_loop do
          pass += 1
          mode = 1 if pass == CHANGE && change_in == :loop
          call :hero
          case mode
          when 0 then call :one
          when 1 then call :two
          end
        end
      end.program(console: game_console, variant: VBlank::Testing.variant)

      assert_leaves_on_its_pass(change_in, program)
      assert_shown game_player.run(program, frames: PARTED).screen, { green: 0, red: WHOLE }, "parted, changed in the #{change_in}"
    end
  end

  def test_a_new_scenes_sprite_in_the_same_spot_takes_over_behind
    %i[loop scene].each do |change_in|
      program = handover_program(change_in, stack: %i[green white red], others: { white: :two })
      assert_leaves_on_its_pass(change_in, program)
      up = game_player.run(program, frames: CHANGE + 2).screen
      assert_shown up, { green: 0, red: WHOLE }, "the new one up, changed in the #{change_in}"
      assert_color :white, up, GREEN_ALONE, "the new one is up, changed in the #{change_in}"
      assert_shown game_player.run(program, frames: PARTED).screen, { green: 0, white: WHOLE, red: WHOLE },
                   "parted, changed in the #{change_in}"
    end
  end

  def test_a_scene_left_and_come_back_to_leaves_nothing_of_either_ones_sprite
    %i[loop scene].each do |change_in|
      program = handover_program(change_in, stack: %i[green white red], others: { white: :two }, back_on: 7)
      assert_shown game_player.run(program, frames: 7).screen, { white: 0, red: WHOLE }, "back, changed in the #{change_in}"
      assert_shown game_player.run(program, frames: PARTED).screen, { green: WHOLE, white: 0, red: WHOLE },
                   "parted, changed in the #{change_in}"
    end
  end

  def test_a_scenes_sprite_between_two_others_goes_whole_as_the_scene_changes
    %i[loop scene].each do |change_in|
      program = handover_program(change_in, stack: %i[white green red], others: { white: :all })
      assert_leaves_on_its_pass(change_in, program)
      # Red covers 15 pixels of the white one, and green 3 more.
      gone_on = change_in == :loop ? CHANGE : CHANGE + 1
      { gone_on - 1 => WHOLE - 18, gone_on => WHOLE - 15 }.each do |pass, pixels|
        assert_shown game_player.run(program, frames: pass).screen, { white: pixels }, "pass #{pass}, changed in the #{change_in}"
      end
      assert_shown game_player.run(program, frames: PARTED).screen, { green: 0, white: WHOLE, red: WHOLE },
                   "parted, changed in the #{change_in}"
    end
  end

  # A move and a turn made on the pass of the change show on the next pass, as they always do.
  def test_a_front_sprite_moved_and_turned_as_the_scene_changes_is_whole
    program = VBlank.game("TURNSCENE", consoles: [game_console]) do
      screen :bitmap
      layers :back, :front
      %i[green white red].each { |color| image(:"blob_#{color}", "#" => color) { (["#" * 8] * 8).join("\n") } }
      clear_screen :black
      front = layer(:front) { sprite :blob_red, at: PLACES[:red], facing: { left: :blob_red, right: :blob_white } }
      pass = 0
      mode = 0
      scene(:one) { layer(:back) { sprite :blob_green, at: PLACES[:green] } }
      scene(:two) { pass += 0 }
      game_loop do
        pass += 1
        mode = 1 if pass == CHANGE
        front.face :right if pass == CHANGE
        front.x += 40 if pass == CHANGE
        case mode
        when 0 then call :one
        when 1 then call :two
        end
      end
    end.program(console: game_console, variant: VBlank::Testing.variant)

    on_the_pass = game_player.run(program, frames: CHANGE).screen
    assert_shown on_the_pass, { green: 0, red: WHOLE, white: 0 }, "on the pass"
    assert_color :red, on_the_pass, PLACES[:red], "the front one is where it was"
    assert_shown game_player.run(program, frames: CHANGE + 1).screen, { green: 0, red: 0, white: WHOLE }, "a pass later"
  end
end
