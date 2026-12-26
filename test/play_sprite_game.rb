# frozen_string_literal: true

require "vblank"

# Small games for the tests of `assert_shown` and `refute_shown` (VBlank::Testing::Play): sprites
# shown, hidden, turned to another picture, moved to each edge of the screen and past it, and one
# a game paints into its picture.
module PlaySpriteGame
  # A picture whose left half is see-through: a sprite with only that half on the screen shows
  # nothing.
  HALF = Ractor.make_shareable(Array.new(64) { |at| at % 8 < 4 ? :transparent : :yellow })

  # The hero walks with right and left, and B, Start, L and R put it at an edge. A shows the mark,
  # Up moves it so that only its see-through half is on the screen, Down so that only the half it
  # draws is. Select hides every sprite for as long as it is held.
  WALK = VBlank.game("WALK", consoles: %i[gba]) do
    screen :tiled, backdrop: :black
    image :hero_right, width: 8, height: 8, data: Array.new(64, :white)
    image :hero_left, width: 8, height: 8, data: Array.new(64, :red)
    image :mark, width: 8, height: 8, data: PlaySpriteGame::HALF
    image :spare, width: 8, height: 8, data: Array.new(64, :green)
    hero = sprite :hero, at: [100, 40], facing: { right: :hero_right, left: :hero_left }
    mark = sprite :mark, at: [20, 60], shown: false
    sprite :spare, at: [50, 90]
    game_loop do
      hero.move :right if held(:right)
      hero.move :left if held(:left)
      hero.x = 240 if pressed(:b)
      hero.x = 239 if pressed(:start)
      hero.x = -8 if pressed(:l)
      hero.x = -7 if pressed(:r)
      mark.show if pressed(:a)
      mark.x = 236 if pressed(:up)
      mark.x = -4 if pressed(:down)
      hide_sprites if held(:select)
    end
  end

  # Drops drawn as sprites by the Array that holds them, two at first, under the name of the
  # Array.
  DROPS = VBlank.game("DROPS", consoles: %i[gba]) do
    screen :tiled, backdrop: :black
    image :drop, width: 8, height: 8, data: Array.new(64, :white)
    drop_shape = Struct.new(:x, :y) do
      drawn_as :drop
    end
    drops = Array.new(capacity: 4)
    drops << drop_shape.new(10, 10)
    drops << drop_shape.new(60, 20)
    game_loop do
      drops.each { |drop| drop.y += 1 if held(:down) }
    end
  end

  # A title of tiles and a map painted on a bitmap screen, which shows none of the sprites. A goes
  # from one to the other.
  MIXED = VBlank.game("MIXED", consoles: %i[gba]) do
    screen :tiled, backdrop: :black
    image :coin, width: 8, height: 8, data: Array.new(64, :white)
    sprite :coin, at: [10, 10]
    mode = :title
    scene :title do
      mode = :map if pressed(:a)
    end
    scene :map do
      screen :bitmap
      clear_screen :blue
    end
    game_loop { call mode }
  end

  # A camera that looks ten pixels across the world, over a mirrored sprite.
  CAMERA = VBlank.game("CAMERASPRITE", consoles: %i[gba]) do
    screen :tiled, backdrop: :black
    image :guy, width: 8, height: 8, data: PlaySpriteGame::HALF
    sprite :guy, at: [100, 40], facing: { left: mirror(:guy), right: :guy }
    game_loop { camera 10, 0 }
  end

  # The console's own sprite over a painted screen, which a test finds as any other.
  OVER = VBlank.game("OVERSPRITE", consoles: %i[gba]) do
    screen :bitmap
    image :aim, width: 8, height: 8, data: Array.new(64, :white)
    sprite :aim, at: [30, 30], over_picture: true
    game_loop {}
  end

  # A status bar from row 144 down that A tells to cover the sprites. The ball is wholly under
  # it and the rock half under it.
  BAR = VBlank.game("BARSPRITE", consoles: %i[gba]) do
    screen :tiled, backdrop: :black
    image :tile, width: 8, height: 8, data: Array.new(64, :green)
    tiles :strip, "#" => :tile
    image :ball, width: 8, height: 8, data: Array.new(64, :red)
    image :rock, width: 8, height: 8, data: Array.new(64, :white)
    bar = status_bar :score, tiles: :strip, map: ["#" * 32, "#" * 32], top: 144
    sprite :ball, at: [40, 150]
    sprite :rock, at: [70, 140]
    game_loop { bar.covers_sprites = true if pressed(:a) }
  end

  # A roof of tiles shown alone without sprites above row 16. The lamp is under it.
  ROOF = VBlank.game("ROOFSPRITE", consoles: %i[snes]) do
    screen :tiled, backdrop: :black
    image :tile, width: 8, height: 8, data: Array.new(64, :green)
    tiles :strip, "#" => :tile
    image :lamp, width: 8, height: 8, data: Array.new(64, :white)
    background :roof, tiles: :strip, map: ["#" * 32], above_row: 16, alone: :without_sprites
    sprite :lamp, at: [100, 4]
    game_loop {}
  end

  # Two sprites of one picture, the second named apart from it with `image:`. A hides the first.
  TWINS = VBlank.game("TWINSPRITE", consoles: %i[gba]) do
    screen :tiled, backdrop: :black
    image :walker, width: 8, height: 8, data: Array.new(64, :white)
    walker = sprite :walker, at: [10, 10]
    sprite :walker2, image: :walker, at: [50, 10]
    game_loop { walker.hide if pressed(:a) }
  end

  # An iris that A closes on the middle of the screen, ten pixels of radius a frame.
  IRIS = VBlank.game("IRISSPRITE", consoles: %i[gba]) do
    screen :tiled, backdrop: :black
    image :coin, width: 8, height: 8, data: Array.new(64, :white)
    sprite :near, image: :coin, at: [116, 76]
    sprite :far, image: :coin, at: [4, 4]
    game_loop { iris_out from: 150, by: 10 if pressed(:a) }
  end

  # A light over the middle that darkens the rest three quarters, which a player still sees by.
  LANTERN = VBlank.game("LANTERNSPRITE", consoles: %i[gba]) do
    screen :tiled, backdrop: :black
    image :coin, width: 8, height: 8, data: Array.new(64, :white)
    sprite :far, image: :coin, at: [4, 4]
    spotlight at: [120, 80], radius: 20, dark: 75
    game_loop {}
  end

  # Sprites in two layers, one drawn with other colors once A is pressed.
  DRESSED = VBlank.game("DRESSEDSPRITE", consoles: %i[gba]) do
    screen :tiled, backdrop: :black
    layers :back, :front
    image :coin, width: 8, height: 8, data: Array.new(64, :white), colors: %i[transparent white]
    colors :hurt, %i[transparent red]
    hero = nil
    layer(:front) { hero = sprite :hero, image: :coin, at: [10, 10] }
    layer(:back) { sprite :shadow, image: :coin, at: [12, 12] }
    game_loop { hero.draw_with :hurt if pressed(:a) }
  end

  # A sprite painted into the picture, which no test can find.
  PAINTED = VBlank.game("PAINTEDSPRITE", consoles: %i[gba]) do
    screen :bitmap
    image :ball, width: 8, height: 8, data: Array.new(64, :white)
    sprite :ball, at: [30, 30]
    game_loop {}
  end
end
