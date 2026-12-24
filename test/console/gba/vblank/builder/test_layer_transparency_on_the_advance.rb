# frozen_string_literal: true

require "test_helper"
require "differential"
require "see_through_scenery_tests"

# The tests of vblank/builder/test_layer_transparency.rb that only the Game Boy Advance can play, kept apart so that the
# Game Boy Color's run never loads them (test/console/gba); the rest are in that file. The same
# pictures read back from the Advance's cartridge in the emulator are in
# test/lowering/gba/vblank/builder/test_layer_transparency_on_the_advance_cartridge.rb.
#
# Seeing through a layer to what is behind it — water, glass, fog, a dimmed backdrop
# behind a menu.
#
# The author says it where the layer is opened (`layer :water, transparency: 40`) and
# never learns which of the console's two mechanisms carried it. A layer of scenery is
# blended by the display's own effect unit; a layer of sprites carries a bit in each
# sprite's own table entry. Same keyword, and these prove the same picture.
#
# What it means is what it looks like: whatever sits directly under the layer at a pixel
# shows through it, anything in front draws solid, and where the layer has a see-through
# tile what is behind shows plain. Every one of those is what a reader guesses and also
# what the console does, so the tests below read as the picture rather than as a rule.
# The one thing a reader would not guess is that a see-through sprite never shows another
# sprite through it, only scenery; that has tests of its own below.
#
# The tests of a see-through layer of scenery that the PlayStation plays too are in
# SeeThroughSceneryTests (test/see_through_scenery_tests.rb).
class TestLayerTransparencyOnTheAdvance < Minitest::Test
  include Differential
  include SeeThroughSceneryTests

  RED = VBlank::Graphics::Color.resolve(:red)
  WHITE = VBlank::Graphics::Color.resolve(:white)
  GREEN = VBlank::Graphics::Color.resolve(:green)

  # White over red, half way: each channel takes half of each side and the sixteenth is
  # dropped once, from the sum. Named rather than derived — it is the number the console
  # was measured to give, and deriving it would let a wrong rule move both sides.
  HALF_WHITE_OVER_RED = 0x3DFF

  private def program(&block)
    b = Builder.new
    b.instance_eval(&block)
    b.finalize_program
    b.program
  end

  # The same, as a compiled game: a fade, a flash or a tint written in a scene is game code, which a
  # raw Builder cannot play.
  private def compiled_program(&block)
    VBlank.game("MISTY", consoles: [game_console], &block)
          .program(console: game_console, variant: VBlank::Testing.variant)
  end

  # A red floor with a white pane over it, the pane's layer see-through by +amount+.
  private def scenery_program(amount)
    tile = SOLID_TILE
    program do
      screen :tiled
      image(:back, "#" => :red) { tile }
      image(:front, "#" => :white) { tile }
      tiles :backset, "#" => :back
      tiles :frontset, "#" => :front
      layers :deep, :glass
      layer(:deep) { background :floor, tiles: :backset, map: Array.new(20) { "#" * 30 } }
      layer(:glass, transparency: amount) do
        background :pane, tiles: :frontset, map: Array.new(20) { "#" * 30 }
      end
      game_loop { wait_vblank }
    end
  end

  # The same picture with the front layer a sprite instead — the other mechanism, and the
  # author writes the same thing.
  private def sprite_program(amount)
    tile = SOLID_TILE
    program do
      screen :tiled
      image(:back, "#" => :red) { tile }
      image(:ghost, "#" => :white) { tile }
      tiles :backset, "#" => :back
      layers :deep, :spooks
      layer(:deep) { background :floor, tiles: :backset, map: Array.new(20) { "#" * 30 } }
      layer(:spooks, transparency: amount) { sprite :ghost, at: [64, 64] }
      game_loop { wait_vblank }
    end
  end

  SCENERY_XY = [8, 8].freeze
  SPRITE_XY = [66, 66].freeze

  private def shown(program, x, y, frames: 2)
    game_player.run(program, frames: frames).screen.pixel(x, y)
  end

  # --- the picture ---

  # One see-through sprite in a game that names no other layer — a ghost, a shield bubble —
  # needs no verb of its own: a stack of one layer holding it is two lines, and nothing else
  # in the game has to name a layer, since what names none keeps the place it had. The layer
  # and a per-sprite word would reach the same bit of the sprite's table entry and share the
  # console's one amount, so a second spelling would only be a second way to ask.
  private def lone_ghost_program
    tile = SOLID_TILE
    program do
      screen :tiled
      image(:back, "#" => :red) { tile }
      image(:ghost, "#" => :white) { tile }
      image(:hero, "#" => :green) { tile }
      tiles :backset, "#" => :back
      background :floor, tiles: :backset, map: Array.new(20) { "#" * 30 }
      sprite :hero, at: [24, 24]
      layers :ghosts
      layer(:ghosts, transparency: 50) { sprite :ghost, at: [64, 64] }
      game_loop { wait_vblank }
    end
  end

  # A see-through sprite shows the scenery under it, never another sprite. Of all the
  # sprites at a pixel the console draws the front one and no other, and only then mixes
  # it with the layer beneath, which is scenery or the backdrop. So a ghost passing over
  # the hero hides the hero where it covers them, and the floor shows through instead.
  #
  # A green hero, a white ghost over their corner, and a blue ghost over the white one's
  # corner. With +scrolling+ the floor is striped and moves a pixel a pass, which is the
  # other of the two ways the interpreter builds a picture — and stripes, so that scenery
  # kept a pixel out of place under a ghost is a different colour from the right one.
  private def ghost_over_hero_program(scrolling: false)
    tile = SOLID_TILE
    stripes = (["###....."] * 8).join("\n")
    program do
      screen :tiled
      image(:back, "#" => :red, "." => :yellow) { scrolling ? stripes : tile }
      image(:ghost, "#" => :white) { tile }
      image(:wisp, "#" => :blue) { tile }
      image(:hero, "#" => :green) { tile }
      tiles :backset, "#" => :back
      floor = background :floor, tiles: :backset, map: Array.new(32) { "#" * 32 }
      sprite :hero, at: [60, 60]
      layers :ghosts
      layer(:ghosts, transparency: 50) do
        sprite :ghost, at: [64, 64]
        sprite :wisp, at: [68, 68]
      end
      game_loop { floor.scroll_by 1, 0 if scrolling }
    end
  end

  HERO_ALONE = [61, 61].freeze
  GHOST_OVER_HERO = [65, 65].freeze
  WISP_OVER_GHOST = [69, 69].freeze

  # Blue over red, half way, as HALF_WHITE_OVER_RED is white over red: the number the
  # console was measured to give for this program, not one worked out.
  HALF_BLUE_OVER_RED = 0x3C0F

  # The same ghost over the same hero with a fence in the stack: a layer of scenery whose
  # tiles are blue bars with gaps between them. +stack+ says where the fence stands. In
  # front of both, the ghost shows through the gaps mixed with the floor. Between the two,
  # the ghost is mixed with a bar where there is one and with the floor through a gap, and
  # the hero behind the gap is still not seen.
  private def ghost_and_fence_program(stack)
    tile = SOLID_TILE
    program do
      screen :tiled
      image(:back, "#" => :red) { tile }
      image(:bars, "#" => :blue, "." => :transparent) { (["##..##.."] * 8).join("\n") }
      image(:ghost, "#" => :white) { tile }
      image(:hero, "#" => :green) { tile }
      tiles :backset, "#" => :back
      tiles :fenceset, "#" => :bars
      layers(*stack)
      layer(:deep) { background :floor, tiles: :backset, map: Array.new(20) { "#" * 30 } }
      layer(:fence) { background :fence, tiles: :fenceset, map: Array.new(20) { "#" * 30 } }
      layer(:actors) { sprite :hero, at: [60, 60] }
      layer(:ghosts, transparency: 50) { sprite :ghost, at: [64, 64] }
      game_loop { wait_vblank }
    end
  end

  # --- and the console agrees, which is the point of having two backends ---

  # --- an amount the game works out (fog that thickens) ---
  #
  # A number the author writes is sent to the display once at boot and never again. An
  # amount the game works out has to be sent again before every frame — so the same
  # keyword covers fog that thickens, water that gets murkier as you go down, a menu
  # backdrop that dims in. The author writes a variable where they wrote a number.

  # A white pane over a red floor whose see-through amount walks from all the way
  # through (100) to solid (0), a step a frame.
  private def clearing_program(worked_out: false)
    tile = SOLID_TILE
    program do
      screen :tiled
      image(:back, "#" => :red) { tile }
      image(:front, "#" => :white) { tile }
      tiles :backset, "#" => :back
      tiles :frontset, "#" => :front
      layers :deep, :glass
      layer(:deep) { background :floor, tiles: :backset, map: Array.new(20) { "#" * 30 } }
      clear = 100
      layer(:glass, transparency: worked_out ? 100 - (100 - clear) : clear) do
        background :pane, tiles: :frontset, map: Array.new(20) { "#" * 20 }
      end
      game_loop { clear += (0 - clear).clamp(-10, 10) }
    end
  end

  private def walked(program, frames) = (1..frames).map { |f| shown(program, *SCENERY_XY, frames: f) }

  # The console is drawing while it boots, and the tiles are uploaded before the blend is
  # set up, so the first frame is the layer solid — the same on a fixed amount as on one
  # the game works out. Measured, not chosen.
  CONSOLE_LAG = 2

  # --- ...and what it costs, which is the reason it is not simply the same feature ---

  # An amount the game works out is not free, and the two tests above say exactly why: a
  # fixed one puts nothing in the frame, a worked-out one puts one write there. That is the
  # whole difference, and it is a fact about the tree rather than a claim about time.

  # --- a fade takes the blend, and hands it back ---
  #
  # Fading the screen and seeing through a layer are the display's one blend unit, told
  # which of the two it is doing. So while a fade runs the layer is solid and darkens with
  # everything else — which is what a fade out is supposed to look like — and it comes
  # back the moment the fade lifts. The bug this exists to remove is the second half: a
  # fade ends at zero, which is invisible but still a fade, so one hit flash used to turn
  # the water solid for the rest of the game with nothing anywhere to say why.

  # The same picture, with a fade held at a fixed amount. `hold` of 0 is a lifted fade.
  private def faded_program(kind, amount, hold, toward: :black)
    tile = SOLID_TILE
    program do
      screen :tiled
      image(:back, "#" => :red) { tile }
      image(:front, "#" => :white) { tile }
      tiles :backset, "#" => :back
      tiles :frontset, "#" => :front
      layers :deep, :glass
      layer(:deep) { background :floor, tiles: :backset, map: Array.new(20) { "#" * 30 } }
      layer(:glass, transparency: amount) do
        if kind == :scenery
          background :pane, tiles: :frontset, map: Array.new(20) { "#" * 20 }
        else
          sprite :front, at: [64, 64]
        end
      end
      game_loop { fade toward, hold }
    end
  end

  private def faded_xy(kind) = kind == :scenery ? SCENERY_XY : SPRITE_XY

  # A fade the display does, left on from a bitmap screen. A bitmap screen holds a whole
  # colour in every pixel, so a fade there is the display's own, and it stays until it is
  # lifted. The title is blue, faded half way to black; from the fifth pass a room takes
  # over, with mist over its floor and a walker in front of the mist. The display fades the
  # picture or sees through a layer, never both, so while the fade is on the mist is solid
  # and dark with everything else.
  #
  # +paints+ says how the title paints its blue: every pass, or on its first pass and then
  # left alone, which is how a title that draws nothing more is written. +room_at+ is the
  # pass the room takes over on. A block is what the room says on each of its passes, handed
  # the count of passes: lifting the fade on one of them, say.
  #
  # With +rooms+ the game has a second room drawn from tiles, a hall of two solid layers
  # with nothing seen through, and +rooms+ names the one the title hands over to. The other
  # is never gone to. What it changes is that the rooms want different things of the
  # display's blend, so each says its own on every pass it runs, not once for the game.
  private def faded_title_then_misty_room(paints: :every_pass, room_at: 4, rooms: nil, &says)
    tile = SOLID_TILE
    program do
      screen :tiled
      image(:dim_floor, "#" => rgb(20, 4, 30)) { tile }
      image(:dim_pane, "#" => rgb(16, 8, 2)) { tile }
      image(:walker, "#" => :red) { tile }
      tiles :floors, "d" => :dim_floor
      tiles :panes, "d" => :dim_pane
      where = 0
      pass = 0
      rooms ? layers(:ground, :mist, :panelling, :walkers) : layers(:ground, :mist, :walkers)
      scene :title do
        screen :bitmap
        paints == :once ? (clear_screen :blue if pass == 1) : clear_screen(:blue)
        fade :black, 50
      end
      scene :room do
        layer(:ground) { background :floor, tiles: :floors, map: Array.new(20) { "d" * 30 } }
        layer(:mist, transparency: 50) { background :pane, tiles: :panes, map: Array.new(20) { "d" * 30 } }
        walker = layer(:walkers) { sprite :walker, at: [40, 40] }
        walker.x = 40 + pass
        instance_exec(pass, &says) if says && rooms != :hall
      end
      if rooms
        scene :hall do
          layer(:ground) { background :hall_floor, tiles: :floors, map: Array.new(20) { "d" * 30 } }
          layer(:panelling) { background :hall_pane, tiles: :panes, map: Array.new(20) { "d" * 30 } }
          instance_exec(pass, &says) if says && rooms == :hall
        end
      end
      game_loop do
        pass += 1
        where = rooms == :hall ? 2 : 1 if pass == room_at
        screens = { 0 => :title, 1 => :room }
        screens[2] = :hall if rooms
        call screens, number: :where
      end
    end
  end

  private def rgb5(r, g, b) = r | (g << 5) | (b << 10)

  # Blue half way to black, and the pane's own colour half way to black: the mist drawn
  # solid under the fade. Blue lands on 15, not 16: the display's fade loses the fraction of
  # a channel kept above red (see Framebuffer#darkened_by_display).
  BLUE_FADED = [0, 0, 15].freeze
  SOLID_MIST_FADED = [8, 4, 1].freeze

  # Both backends agree on the game at each of +frames+, a fade or a see-through mix in force.
  private def assert_backends_agree_through_the_fade(game, frames)
    frames.each { |at| assert_backends_agree(game, frames: at, console_frames: at + 1) }
  end

  private def seen_through_mist = game_player.run(scene_mist_with_no_fade, frames: 8).screen.pixel(200, 100)

  # The same of a fade placed in the stack, which is the display's own on any screen: a tint
  # said after it takes its place, and the mist it had made solid is seen through again.
  private def placed_fade_then_a_tint
    tile = SOLID_TILE
    program do
      screen :tiled
      image(:dim_floor, "#" => rgb(20, 4, 30)) { tile }
      image(:dim_pane, "#" => rgb(16, 8, 2)) { tile }
      tiles :floors, "d" => :dim_floor
      tiles :panes, "d" => :dim_pane
      pass = 0
      layers :ground, :mist, :top
      layer(:ground) { background :floor, tiles: :floors, map: Array.new(20) { "d" * 30 } }
      layer(:mist, transparency: 50) { background :pane, tiles: :panes, map: Array.new(20) { "d" * 30 } }
      game_loop do
        pass += 1
        fade :black, 50, under: :top if pass == 3
        tint :red, 0 if pass == 6
      end
    end
  end

  def test_a_tint_takes_the_place_of_a_fade_placed_in_the_stack
    game = placed_fade_then_a_tint
    [2, 4, 5, 7, 8, 10].each { |frames| assert_backends_agree(game, frames: frames) }

    assert_equal rgb5(8, 4, 1), game_player.run(game, frames: 5).screen.pixel(200, 100), "solid and dark under the fade"
    assert_equal seen_through_mist, game_player.run(game, frames: 10).screen.pixel(200, 100), "seen through after the tint"
  end

  # The same room with no title and no fade: what the mist looks like seen through.
  private def scene_mist_with_no_fade
    tile = SOLID_TILE
    program do
      screen :tiled
      image(:dim_floor, "#" => rgb(20, 4, 30)) { tile }
      image(:dim_pane, "#" => rgb(16, 8, 2)) { tile }
      tiles :floors, "d" => :dim_floor
      tiles :panes, "d" => :dim_pane
      layers :ground, :mist
      layer(:ground) { background :floor, tiles: :floors, map: Array.new(20) { "d" * 30 } }
      layer(:mist, transparency: 50) { background :pane, tiles: :panes, map: Array.new(20) { "d" * 30 } }
      game_loop { wait_vblank }
    end
  end

  # A fade placed in the stack is still a fade — it takes the same blend unit, whatever it
  # leaves alone — so the rule and the hand-back have to reach it too.
  private def placed_fade_program(amount, hold)
    tile = SOLID_TILE
    program do
      screen :tiled
      image(:back, "#" => :red) { tile }
      image(:front, "#" => :white) { tile }
      image(:badge, "#" => :green) { tile }
      tiles :backset, "#" => :back
      tiles :frontset, "#" => :front
      layers :deep, :glass, :ui
      layer(:deep) { background :floor, tiles: :backset, map: Array.new(20) { "#" * 30 } }
      layer(:glass, transparency: amount) do
        background :pane, tiles: :frontset, map: Array.new(20) { "#" * 20 }
      end
      layer(:ui) { sprite :badge, at: [200, 8] }
      game_loop { fade :black, hold, under: :ui }
    end
  end

  def test_a_fade_placed_in_the_stack_takes_the_blend_and_gives_it_back_too
    solid = shown(placed_fade_program(0, 25), *SCENERY_XY)

    assert_equal solid, shown(placed_fade_program(50, 25), *SCENERY_XY),
                 "a placed fade left the layer blending"
    assert_equal HALF_WHITE_OVER_RED, shown(placed_fade_program(50, 0), *SCENERY_XY)
  end

  # The real shape of it: a hit flash, walked over frames by the effects pack, whose last
  # act is a fade of zero. This is the failure the bead describes — and the amount here is
  # one the game works out as it runs, which is the branch rather than the settled zero.
  FLASH_AT = 3
  AFTER_THE_FLASH = 20

  private def flashing_program(kind)
    tile = SOLID_TILE
    program do
      screen :tiled
      image(:back, "#" => :red) { tile }
      image(:front, "#" => :white) { tile }
      tiles :backset, "#" => :back
      tiles :frontset, "#" => :front
      layers :deep, :glass
      layer(:deep) { background :floor, tiles: :backset, map: Array.new(20) { "#" * 30 } }
      layer(:glass, transparency: 50) do
        if kind == :scenery
          background :pane, tiles: :frontset, map: Array.new(20) { "#" * 20 }
        else
          sprite :front, at: [64, 64]
        end
      end
      tick = 0
      game_loop do
        tick += 1
        flash_screen :black, frames: 6 if tick == FLASH_AT
      end
    end
  end

  # A plain bitmap title and a misty room, in either order, with nothing faded until a block
  # says so. +first+ is the scene the game starts in and +swap_at+ the pass the other takes
  # over on; +title+ and +room+ are what each says on its passes, handed the count.
  #
  # A fade or a flash in this game walks the colors, since the mist is seen through. The
  # title has no colors to walk — it holds a whole color in every pixel — so there the
  # display does it, and whichever screen comes next takes it up its own way.
  #
  # +title+ is what the title does on its third pass: `:tint` (a red tint from its first) or `:flash`.
  # +room+ is what the room does on its third pass: `:fade_out`.
  private def title_and_misty_room(first:, swap_at:, title: nil, room: nil)
    tile = SOLID_TILE
    compiled_program do
      screen :tiled
      image(:dim_floor, "#" => rgb(20, 4, 30)) { tile }
      image(:dim_pane, "#" => rgb(16, 8, 2)) { tile }
      tiles :floors, "d" => :dim_floor
      tiles :panes, "d" => :dim_pane
      where = first == :title ? 0 : 1
      pass = 0
      layers :ground, :mist
      scene :title do
        screen :bitmap
        clear_screen :blue
        tint :red, 50 if title == :tint
        flash_screen frames: 8 if title == :flash && pass == 3
      end
      scene :room do
        layer(:ground) { background :floor, tiles: :floors, map: Array.new(20) { "d" * 30 } }
        layer(:mist, transparency: 50) { background :pane, tiles: :panes, map: Array.new(20) { "d" * 30 } }
        fade_out frames: 4 if room == :fade_out && pass == 3
      end
      game_loop do
        pass += 1
        where = first == :title ? 1 : 0 if pass == swap_at
        call({ 0 => :title, 1 => :room }, number: :where)
      end
    end
  end

  # Two rooms, each seeing through a layer of its own by its own amount, taking turns. The
  # display holds one pair of amounts, so each room has to tell it its own as it takes over —
  # on that frame, not the one after, or the room's first frame is mixed by the other room's
  # amounts.
  #
  # With +walker+ the misty room has a sprite of its own walking in front of its mist. With
  # +title+ the game opens on a plain bitmap title and goes title, misty, foggy, misty.
  private def two_misty_rooms(walker: false, title: false)
    tile = SOLID_TILE
    program do
      screen :tiled
      image(:back, "#" => :red) { tile }
      image(:front, "#" => :white) { tile }
      image(:walker, "#" => :green) { tile }
      tiles :backset, "#" => :back
      tiles :frontset, "#" => :front
      full = Array.new(20) { "#" * 30 }
      layers :deep, :mist, :fog, :walkers
      where = title ? 2 : 0
      pass = 0
      if title
        scene :title do
          screen :bitmap
          clear_screen :blue
        end
      end
      scene :misty do
        layer(:deep) { background :floor, tiles: :backset, map: full }
        layer(:mist, transparency: 50) { background :pane, tiles: :frontset, map: full }
        layer(:walkers) { sprite :walker, at: [40, 40] }.x += 1 if walker
      end
      scene :foggy do
        layer(:deep) { background :fog_floor, tiles: :backset, map: full }
        layer(:fog, transparency: 25) { background :fog_pane, tiles: :frontset, map: full }
      end
      game_loop do
        pass += 1
        where = 0 if title && pass == 3
        where = 1 if pass == (title ? 6 : 4)
        where = 0 if pass == (title ? 9 : 8)
        screens = { 0 => :misty, 1 => :foggy }
        screens[2] = :title if title
        call screens, number: :where
      end
    end
  end

  def test_a_see_through_layer_of_sprites_shows_what_is_behind_it
    seen = [0, 50, 100].map { |amount| shown(sprite_program(amount), *SPRITE_XY) }

    assert_equal [WHITE, HALF_WHITE_OVER_RED, RED], seen
  end

  # A sprite is see-through where its own pixels are; the scenery beside it is not. The
  # two mechanisms differ most here, and this is what says the sprite path picks out
  # exactly the sprites in that layer rather than blending the screen.
  def test_only_the_see_through_layer_blends
    screen = game_player.run(sprite_program(50), frames: 2).screen

    assert_equal HALF_WHITE_OVER_RED, screen.pixel(*SPRITE_XY), "the sprite blends"
    assert_equal RED, screen.pixel(*SCENERY_XY), "the floor beside it does not"
  end

  def test_one_see_through_sprite_needs_only_a_layer_of_its_own
    screen = game_player.run(lone_ghost_program, frames: 2).screen

    assert_equal HALF_WHITE_OVER_RED, screen.pixel(*SPRITE_XY), "the ghost blends"
    assert_equal GREEN, screen.pixel(26, 26), "the sprite that named no layer does not"
    assert_equal RED, screen.pixel(*SCENERY_XY), "nor the floor"
    assert_backends_agree(lone_ghost_program, frames: 2)
  end

  def test_a_see_through_sprite_over_another_sprite_shows_the_scenery_and_not_the_sprite
    screen = game_player.run(ghost_over_hero_program, frames: 3).screen

    assert_equal GREEN, screen.pixel(*HERO_ALONE), "the hero, where nothing covers them"
    assert_equal HALF_WHITE_OVER_RED, screen.pixel(*GHOST_OVER_HERO), "the ghost hides the hero it covers"
    assert_equal HALF_BLUE_OVER_RED, screen.pixel(*WISP_OVER_GHOST), "and the wisp hides the ghost it covers"
  end

  def test_both_backends_draw_a_see_through_sprite_over_another_sprite_the_same
    assert_backends_agree(ghost_over_hero_program, frames: 2)
    [3, 6, 11].each { |frames| assert_backends_agree(ghost_over_hero_program(scrolling: true), frames: frames) }
  end

  def test_both_backends_draw_it_the_same_with_scenery_in_front_of_or_between_the_two
    assert_backends_agree(ghost_and_fence_program(%i[deep actors ghosts fence]), frames: 2)
    assert_backends_agree(ghost_and_fence_program(%i[deep actors fence ghosts]), frames: 2)
  end

  # The whole screen, not the two pixels above — a blend that reached the wrong layer, or
  # the wrong pixels of the right one, shows up here and nowhere else.
  def test_the_two_backends_draw_the_same_see_through_screen
    assert_backends_agree(scenery_program(40), frames: 2)
    assert_backends_agree(sprite_program(40), frames: 2)
  end

  # It starts at the floor (nothing of the pane shows) and ends at the pane (none of the
  # floor does), and every frame between is a different mix — which is the whole claim:
  # the amount is being re-read rather than settled once.
  def test_the_layer_thickens_as_the_game_works_it_out
    seen = walked(clearing_program, 11)

    assert_equal RED, seen.first, "it did not start see-through"
    assert_equal WHITE, seen.last, "it never became solid"
    assert_equal seen.uniq, seen, "the amount was not re-read every frame"
  end

  # An amount is a value, not only a variable — so it can be worked out from the game's
  # own state on the spot. `100 - mist` is what an example actually writes.
  def test_the_amount_can_be_worked_out_on_the_spot
    from_a_sum = clearing_program(worked_out: true)

    assert_equal walked(clearing_program, 8), walked(from_a_sum, 8)
  end

  def test_the_two_backends_draw_the_same_thickening_screen
    assert_backends_agree(clearing_program, frames: 6, console_frames: 6 + CONSOLE_LAG)
  end

  # A see-through layer under a fade does not show what a solid layer under the same fade
  # shows. Said that way round on purpose: it needs no number of its own, so it cannot be
  # satisfied by a wrong blend that happens to match a constant written beside it.
  def test_a_fade_leaves_the_layer_see_through
    %i[scenery sprite].each do |kind|
      solid = shown(faded_program(kind, 0, 25), *faded_xy(kind))

      refute_equal solid, shown(faded_program(kind, 50, 25), *faded_xy(kind)),
                   "the see-through #{kind} layer went solid while a fade ran"
    end
  end

  # ...and a fade of nothing is a lifted fade, not a fade of zero left in force.
  def test_a_lifted_fade_leaves_the_layer_see_through
    %i[scenery sprite].each do |kind|
      assert_equal HALF_WHITE_OVER_RED, shown(faded_program(kind, 50, 0), *faded_xy(kind))
    end
  end

  # A picture painted once is still there under the fade on the frames after. A bitmap
  # screen has no scenery to build a picture from again, so nothing may ask it to.
  def test_a_fade_leaves_a_picture_painted_once_on_a_bitmap_screen
    title = faded_title_then_misty_room(paints: :once, room_at: 12)

    [3, 6].each do |frames|
      assert_equal [rgb5(*BLUE_FADED)], game_player.run(title, frames: frames).screen.shown.uniq
      assert_backends_agree(title, frames: frames, console_frames: frames + 2)
    end
  end

  # The walker has moved on from where it started, and what is left there is the mist as the
  # rest of the screen shows it — not a patch of the mist drawn see-through.
  def test_a_sprite_leaves_the_solid_mist_behind_it_under_a_fade
    shown = game_player.run(faded_title_then_misty_room, frames: 14).screen.shown

    assert_equal rgb5(*SOLID_MIST_FADED), shown[(41 * 240) + 41], "where the walker started"
    assert_equal [rgb5(*SOLID_MIST_FADED), rgb5(16, 0, 0)].sort, shown.uniq.sort,
                 "one colour of mist everywhere, and the walker's red, both half way to black"
  end

  # The fade is the display's and the room's see-through layer is the display's too, the
  # same piece of it. A screen taking over sets its layers up, and must not take the fade's
  # place while doing so: both backends show the room dark, with the mist solid, on the
  # frames before, on and after the room takes over.
  def test_a_fade_left_on_stays_as_a_see_through_screen_takes_over
    room = faded_title_then_misty_room
    [2, 3, 4, 5, 8].each do |frames|
      assert_backends_agree(room, frames: frames, console_frames: frames + 1)
    end
  end

  # The same in a game whose rooms each tell the display what they blend on every pass: the
  # fade is still there on the passes after the room took over, and lifts when it is lifted.
  def test_that_fade_stays_where_each_room_says_what_it_blends_every_pass
    room = faded_title_then_misty_room(rooms: :room) { |pass| fade :black, 0 if pass == 10 }

    assert_backends_agree_through_the_fade(room, [5, 8, 10, 11, 14])
  end

  # In that game the fade can be lifted in a room that sees through nothing. What it hands
  # the blend back to is that room's layers, both solid, and not the misty room's.
  def test_that_fade_lifted_in_a_room_with_nothing_seen_through_leaves_its_layers_solid
    hall = faded_title_then_misty_room(rooms: :hall) { |pass| fade :black, 0 if pass == 6 }

    assert_backends_agree_through_the_fade(hall, [5, 6, 7, 10])
    assert_equal rgb5(16, 8, 2), game_player.run(hall, frames: 10).screen.pixel(200, 100),
                 "the hall's upper layer in its own colour, with nothing behind it showing"
  end

  # ...and the room lifting it brings the mist back see-through, on the same frame on both.
  def test_lifting_that_fade_in_the_room_brings_the_layer_back_see_through
    room = faded_title_then_misty_room { |pass| fade :black, 0 if pass == 8 }

    assert_backends_agree_through_the_fade(room, [7, 8, 9, 12])
    assert_equal seen_through_mist, game_player.run(room, frames: 12).screen.pixel(200, 100),
                 "the mist is seen through again, at full brightness"
  end

  # A tint takes the fade's place as another fade would: a picture has one such effect at a
  # time, and the last one said is the one in force. So a room that tints, however little,
  # has ended the fade it arrived under, and its mist is seen through again from then on.
  def test_a_tint_said_in_the_room_ends_that_fade_and_the_layer_is_seen_through_again
    room = faded_title_then_misty_room { tint :red, 0 }

    assert_backends_agree_through_the_fade(room, [5, 8, 12])
    assert_equal seen_through_mist, game_player.run(room, frames: 12).screen.pixel(200, 100)
  end

  def test_one_flash_does_not_cost_the_layer_for_the_rest_of_the_game
    %i[scenery sprite].each do |kind|
      screen = game_player.run(flashing_program(kind), frames: AFTER_THE_FLASH).screen

      assert_equal HALF_WHITE_OVER_RED, screen.pixel(*faded_xy(kind)),
                   "the #{kind} layer never came back after the flash"
    end
  end

  # The whole screen, once the flash is over and both backends have settled.
  def test_the_two_backends_draw_the_same_screen_after_a_fade
    assert_backends_agree(flashing_program(:scenery), frames: AFTER_THE_FLASH)
    assert_backends_agree(flashing_program(:sprite), frames: AFTER_THE_FLASH)
  end

  # A tint said on the title is still in force as the room takes over: both backends tint the
  # room, by walking its colors, from its first frame.
  def test_a_tint_left_on_from_the_title_tints_the_room
    game = title_and_misty_room(first: :title, swap_at: 4, title: :tint)
    assert_backends_agree_through_the_fade(game, [3, 4, 5, 8])
    untinted = title_and_misty_room(first: :title, swap_at: 4)

    refute_equal game_player.run(untinted, frames: 8).screen.pixel(200, 100),
                 game_player.run(game, frames: 8).screen.pixel(200, 100), "the room is tinted"
  end

  # A flash on the title shows there, done by the display.
  def test_a_flash_on_the_title_shows_on_the_title
    game = title_and_misty_room(first: :title, swap_at: 12, title: :flash)
    assert_backends_agree_through_the_fade(game, [3, 4, 5, 7, 9, 11])
  end

  # A flash said on the title's last pass reaches the room's first frame, and walks on in the
  # room's colors from there.
  def test_a_flash_from_the_title_goes_on_in_the_room
    game = title_and_misty_room(first: :title, swap_at: 4, title: :flash)
    assert_backends_agree_through_the_fade(game, [3, 4, 5, 6, 9])
  end

  # A fade out in the room leaves the title that follows it dark, until something lifts it.
  def test_a_fade_out_in_the_room_leaves_the_title_dark
    game = title_and_misty_room(first: :room, swap_at: 8, room: :fade_out)
    assert_backends_agree_through_the_fade(game, [4, 6, 7, 8, 9, 12])
    assert_equal [0], game_player.run(game, frames: 10).screen.shown.uniq, "the title, faded all the way to black"
  end

  def test_each_room_is_seen_through_by_its_own_amount_from_the_frame_it_takes_over
    [3, 4, 5, 8, 9].each { |frames| assert_backends_agree(two_misty_rooms, frames: frames) }
  end

  # A sprite shows the numbers of the pass before, so on the frame the next room takes over
  # the leaving room's walker is still drawn — over the new room's scenery, which went up
  # after it in that frame — and gone the frame after.
  def test_a_leaving_rooms_sprite_is_drawn_over_the_next_rooms_scenery_for_one_frame
    rooms = two_misty_rooms(walker: true)
    [3, 4, 5].each { |frames| assert_backends_agree(rooms, frames: frames) }
    green = VBlank::Graphics::Color.resolve(:green)

    assert_includes game_player.run(rooms, frames: 4).screen.shown, green, "the walker on the frame the fog takes over"
    refute_includes game_player.run(rooms, frames: 5).screen.shown, green, "and gone the frame after"
  end

  # The whole round from a plain bitmap title: the misty room, the foggy one, and the misty one
  # again, compared on every frame a room takes over and the one after.
  def test_rooms_after_a_title_agree_on_every_change_of_room
    rooms = two_misty_rooms(walker: true, title: true)
    [2, 3, 4, 6, 7, 9, 10, 12].each { |frames| assert_backends_agree(rooms, frames: frames, console_frames: frames + 1) }
  end

  # --- a see-through layer holding a background and a sprite ---
  #
  # The display mixes a see-through sprite with the one thing directly behind it. Over the
  # layer's own background that is the background as drawn, before it was mixed with the floor,
  # so the console cannot show the sprite over both the bar and the floor behind it, which is
  # what the interpreter draws. The build refuses the arrangement, as it refuses two see-through
  # layers on one screen.
  def test_a_see_through_layer_holding_a_background_and_a_sprite_is_refused
    %i[declared pool put_in_layer showing scene_sprite].each do |how|
      error = assert_raises(VBlank::IR::Guardrails::ValidationError, "a sprite #{how} in the layer is not refused") do
        refuse_on_the_advance!(glass_of_bars_and_a_sprite(how))
      end

      assert_match(/:glass/, error.message)
      assert_match(/background and a sprite/, error.message)
    end
  end

  # NEAR-MISS: the layer's background and its sprite on different screens never meet.
  def test_a_see_through_layer_with_its_background_and_sprite_in_different_scenes_is_built
    game = glass_of_bars_and_a_sprite(:other_scene)

    refuse_on_the_advance!(game)
    [1, 4].each { |frames| assert_backends_agree(game, frames: frames) }
  end

  # Raises the Advance's build's error for +game+, as the console's answers give it.
  private def refuse_on_the_advance!(game)
    for_the_advance = game.copy.tap { |copy| copy.console = :gba }
    checks = [VBlank::IR::Guardrails::Checks::ConsoleAnswers.new]
    VBlank::IR::Guardrails::Validator.new(checks: checks).run(for_the_advance, autofix: false).raise_on_error!
  end

  # A red floor and a half see-through layer of blue bars with gaps, and a white sprite that is
  # in that layer as +how+ says: declared there, a pool's thing declared there, put there as the
  # game runs, put there by a `showing:` list, declared there in a scene while the bars are on
  # every screen, or declared there in a scene of its own that the bars are not in.
  private def glass_of_bars_and_a_sprite(how)
    tile = SOLID_TILE
    compiled_program do
      screen :tiled
      image(:floor, "#" => :red) { tile }
      image(:bar, "#" => :blue) { tile }
      image(:ghost, "#" => :white) { tile }
      tiles :floors, "#" => :floor
      tiles :bars, "#" => :bar
      layers :deep, :glass, :front
      layer(:deep) { background :floor_bg, tiles: :floors, map: Array.new(20) { "#" * 30 } }
      bars = proc { layer(:glass, transparency: 50) { background :bars_bg, tiles: :bars, map: Array.new(20) { "# " * 15 } } }
      case how
      when :declared
        bars.call
        layer(:glass) { sprite :ghost, at: [100, 16] }
        game_loop { depth += 1 if pressed(:a) } # a write, so that depth is a number the game keeps
      when :pool
        bars.call
        ghosts = layer(:glass) { pool :ghosts, x: 0, y: 0, capacity: 2, image: :ghost }
        ghosts.spawn x: 100, y: 16
        game_loop {}
      when :put_in_layer
        bars.call
        ghost = layer(:front) { sprite :ghost, at: [100, 16] }
        game_loop { ghost.put_in_layer :glass }
      when :showing
        bars.call
        ghost = layer(:front) { sprite :ghost, at: [100, 16] }
        depth = 0
        game_loop { ghost.put_in_layer %i[front glass], showing: depth }
      when :scene_sprite
        bars.call
        scene(:haunted) { layer(:glass) { sprite :ghost, at: [100, 16] } }
        where = 0
        game_loop do
          where += 1 if pressed(:a) # a write, so that where is a number the game keeps
          call({ 0 => :haunted }, number: :where)
        end
      when :other_scene
        scene(:barred, &bars)
        scene(:haunted) { layer(:glass) { sprite :ghost, at: [100, 16] } }
        where = 0
        game_loop do
          where += (1 - where).clamp(-1, 1)
          call({ 0 => :barred, 1 => :haunted }, number: :where)
        end
      end
    end
  end
end
