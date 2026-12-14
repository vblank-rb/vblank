#!/usr/bin/env ruby
# frozen_string_literal: true

# Hero — walk a character through a world bigger than the screen, with the camera
# following along.
#
# This is the follow-you camera almost every adventure game uses: the hero stays
# planted in the middle of the screen, and when you walk, the WORLD slides past
# underneath. That's two things you've seen on their own — a SPRITE (the hero) and
# a scrolling BACKGROUND (the world) — working together. The console draws the
# hero on top of the moving scenery for free, so the hero never smears and the
# scenery never tears.
#
# You say it once — `camera_follows hero, across: world` — and from then on the hero
# is an ORDINARY SPRITE you move with `move`, exactly like one in a game that fits on
# a single screen. The framework does the swap: every frame it sees how far the hero
# walked, slides the world by that much, and puts the hero back where it stands. The
# world is a torus, so you can walk forever in any direction and it wraps around.
#
# That the hero stays an ordinary sprite is the part that matters. Written by hand,
# a world bigger than the screen forces you to keep the hero's world position in
# variables of your own — and then the hero is a pair of numbers rather than a
# sprite, so `move` and its automatic facing, walk cycles and poses are all out of
# reach.
#
# And there is WEATHER. Walk north and mist closes in; walk back south and it clears.
# Two things make that work, and neither is a drawing:
#
#     layers :ground, :actors, :air        # the fog is declared in FRONT of the hero
#     layer :air, transparency: 100 - mist do ... end
#
# The first line is why the mist covers the hero rather than hiding behind them. Scenery
# is normally behind everything that moves, so a background in front of a sprite is the
# one arrangement a picture cannot fall into by accident — you say it, in the one line
# that says what is in front of what.
#
# The second is how thick it is, and the point is that it is not a number. `transparency:`
# is how much of what is BEHIND the layer shows through, so `100 - mist` thins as the mist
# thickens — and `mist` is an ordinary variable the game adds to when you walk north. The
# display blends the two layers as it draws each line, so nothing is redrawn however thick
# the fog gets; the only per-frame cost is telling it the new amount, which is one write.
#
# And there are SAVE FILES. The game opens on a file screen with three of them, each saying
# how far its walk got. Pick one, then NEW GAME starts a walk in it, START saves the walk
# while you are out walking, and SELECT comes back to the file screen, where CONTINUE puts
# you back exactly where you saved — even after the console was switched off.
# A walk you never saved is gone when the power goes, which is what a save file is for.
#
#     walk = save_list        walk.keep mist          # listed where each thing is made
#     files = save_data :file, copies: 3              walk.keep_in files
#     files[slot].save        files[slot].load        files[n].peek(steps)
#
# The rows Continue, Copy to next and Erase are grey while the picked file is empty: a menu row can
# ask a question the game works out, `enabled: files[slot].good?`, and it is asked every
# frame. A save cut off by the power going out keeps the last good one — each file is kept
# twice — and none of that is anything the game says.
#
# And two PICTURES THE GAME DRAWS AS IT RUNS. A signpost stands a few steps from where a walk
# starts: press A beside it and a box along the bottom types out which file you are walking
# in, how many steps it has taken and what the weather ahead will be, a letter every two
# frames — words nobody could have drawn before the game was built. And a little map in the
# corner gains a dot wherever you walk. Both are a `canvas`, a picture you draw into with
# words — a pixel, a rectangle, a letter, a number — that shows what you drew on the next frame:
#
#     box = canvas :box, width: 192, height: 16, colors: [...]
#     pen += box.draw_letter(note[typed], pen, 5, :white)
#     trail.pixel (px & 255) >> 3, (py & 255) >> 3, :white
#
# What you never touch: object memory, tile numbers, palettes, the sprite table, save
# memory, or a single scroll register. A tile is an `image`, the world is a `background`,
# and the hero is a `sprite`.
#
# Its companion, examples/scroll.rb, pans the same kind of world with no hero —
# the camera on its own. This is that camera locked onto a character.
#
# Run it to build examples/hero.gba:
#   ruby examples/hero.rb

require_relative "../lib/vblank"

module Hero
  # The weather. Walking north thickens the mist and south thins it, a couple of points a
  # step, so a second or so of walking takes you from clear air into a whiteout.
  MIST_PER_STEP = 2
  THICKEST = 90 # never quite solid — you can always see where you are going

  # Where a new game starts in the world: standing by a corner of the pond.
  START_X = 120
  START_Y = 80

  # A pond of water tiles, a few cells across, dropped into the grass as a landmark
  # you can watch slide by as you walk (and walk back around to, since the world wraps).
  POND_COLS = (10..12)
  POND_ROWS = (10..11)

  # A signpost a few steps east of where a new game starts, and where you have to stand to
  # read it: within a tile or so of its middle, in the world's own pixels.
  SIGN_COL = 17
  SIGN_ROW = 10
  SIGN_X = (SIGN_COL * 8) + 4
  SIGN_Y = (SIGN_ROW * 8) + 4
  READING_REACH_X = 24
  READING_REACH_Y = 16

  # A 32x32 world (256x256 pixels — far bigger than the screen): grass, the pond, and
  # trees scattered across it so there's plenty of scenery moving past as you walk.
  MAP = (0...32).map do |r|
    (0...32).map do |c|
      if POND_ROWS.cover?(r) && POND_COLS.cover?(c) then "~" # the pond
      elsif r == SIGN_ROW && c == SIGN_COL           then "S" # the signpost
      elsif ((r * 3) + (c * 5)) % 11 == 0            then "T" # scattered trees
      else "."                                              # grass
      end
    end.join
  end

  GAME = VBlank.game("HERO", consoles: %i[gba snes], plain_ruby: :compiled) do
    screen :tiled # tile mode: a scrolling background for the world + a hardware sprite on top

    # Pixels the hero walks per frame while a direction is held. A setting rather than a
    # plain number, so the same game can be built again with a quicker hero:
    # `Hero.build_rom(settings: { speed: 3 })`.
    speed = setting :speed, 2

    image :grass, "." => rgb(3, 18, 5), "'" => rgb(5, 24, 7) do
      <<~ART
        ........
        ..'.....
        ........
        .....'..
        ........
        ...'....
        ........
        ......'.
      ART
    end
    image :tree, "^" => rgb(0, 26, 0), "|" => rgb(12, 7, 2), "." => rgb(3, 18, 5) do
      <<~ART
        ...^^...
        ..^^^^..
        .^^^^^^.
        ^^^^^^^^
        ..^^^^..
        ...||...
        ...||...
        ..|||...
      ART
    end
    image :water, "~" => :blue, "=" => rgb(12, 12, 31) do
      <<~ART
        ~~~~~~~~
        ~~==~~~~
        ~~~~~~~~
        ~~~~~~==
        ==~~~~~~
        ~~~~~~~~
        ~~~==~~~
        ~~~~~~~~
      ART
    end

    image :sign, "=" => rgb(24, 18, 8), "|" => rgb(12, 7, 2), "." => rgb(3, 18, 5) do
      <<~ART
        ........
        .======.
        .======.
        .======.
        ...||...
        ...||...
        ...||...
        ..||||..
      ART
    end

    tiles :terrain, "." => :grass, "T" => :tree, "~" => :water, "S" => :sign

    # A sheet of pale mist, in tiles like anything else. On its own it would be a flat
    # white wall over the game; it is the layer it goes in that makes it weather.
    image :cloud, "." => rgb(28, 29, 31), "'" => rgb(31, 31, 31) do
      <<~ART
        ........
        ..'.....
        ....'...
        ........
        .'......
        ......'.
        ........
        ...'....
      ART
    end
    tiles :weather, "#" => :cloud

    # THE STACK, back to front. The fog is declared IN FRONT of the hero, which is the one
    # arrangement a picture cannot fall into by accident — normally scenery is behind
    # everything that moves. Saying it here is the whole of it; once one background is in
    # front of a sprite, every background and sprite has to say where it sits, which is why
    # the world and the hero get blocks of their own below. The file screen's words go on
    # top of everything, mist included.
    layers :ground, :actors, :air, :words

    world = layer(:ground) { background :world, tiles: :terrain, map: MAP }

    # The hero: a little round face, its corners see-through so the grass shows around
    # it, its eyes and nose a second color. It's pinned to the center of the screen and
    # never moves from there — the world moves instead.
    #
    # It is drawn LOOKING RIGHT, and that is the only way it is drawn. The left-facing
    # pose is `mirror(:guy_right)` — the same picture the other way round, which is how
    # nearly every 2D game faces a character. The console reverses a sprite for nothing,
    # so the left pose keeps no pixels of its own: half the sprite memory of a character
    # that faces both ways, and half the art to draw.
    image :guy_right, "." => :transparent, "#" => :red, "o" => :white do
      <<~ART
        ..####..
        .######.
        ###o##o#
        ########
        #######o
        ########
        .######.
        ..####..
      ART
    end

    # `move :left` turns them as well as walking them, so nothing below says `face`.
    hero = layer(:actors) do
      sprite :guy, at: [0, 0], facing: { right: :guy_right, left: mirror(:guy_right) }
    end
    hero.center_on_screen # the middle of the screen, worked out from the hero's own size

    # HOW THICK THE MIST IS, which the game works out as you walk: 0 in the south, 100 in
    # the north. `transparency:` is how much of what is BEHIND the layer shows through, so
    # it is 100 minus the mist — thicker mist, less world.
    #
    # A number written here would be sent to the display once and never again. A value is
    # sent again before every frame, and that is the only difference: one register write
    # per frame, and nothing is redrawn.
    #
    # A SUPER NINTENDO MIXES A LAYER ONLY BY HALF, never by degrees, so there the mist is a
    # haze that stays half thick wherever you walk: `console` is the console the game is being
    # built for, and the one line says each console's best. (`mist` is still worked out and
    # saved on both, so a file means the same walk on either.)
    mist = 0
    # What a walk's file holds. Each thing is put on the list where it is made, and the list is
    # given to the files once they exist.
    walk = save_list
    walk.keep mist
    layer(:air, transparency: console.mixes_by_half ? 50 : 100 - mist) do
      background :fog, tiles: :weather, map: Array.new(32) { "#" * 32 }
    end

    # ...and the camera follows them. From here the hero is an ordinary sprite you move
    # with `move`, and the world slides underneath instead: every frame the framework
    # sees how far they walked, scrolls the world by exactly that, and puts them back.
    camera_follows hero, across: world, at: [START_X, START_Y] # standing by a corner of the pond

    # --- SAVE FILES ---
    #
    # Three files, each a walk kept in the cartridge's save memory: where the hero stands in
    # the world, how thick the mist is there, and how many steps it took to get there.
    # Nothing is saved until the player presses START, so a walk the console is switched off
    # in the middle of comes back as it was at the last save — which is what a save file is.
    #
    # Where the hero stands in the WORLD is the game's own to keep. The follow camera keeps
    # the hero in one place on the screen and slides the world instead, so the hero's own
    # position never says how far they walked; these two do, moved by the same steps.
    #
    # `random_numbers` goes in the file too. The sign below tosses a coin for its forecast, and
    # the coin is a hidden number the game keeps churning. Leave it out and a walk loaded back
    # tosses differently from the walk that was saved; kept, it reads the same forecast.
    px = START_X
    py = START_Y
    steps = 0
    walk.keep px, py, steps, random_numbers
    files = save_data(:file, copies: 3)
    walk.keep_in files

    # This game saves in the middle of a walk, and such a save is right only while it keeps
    # everything the walk depends on. The quiet way it goes wrong is a variable added later
    # and never added to the file: a load puts back the rest and leaves that one as it was.
    # Said once, this makes the build refuse any variable or list that no file keeps and that
    # is not named here. What is named here is what a load must leave alone: the file screen,
    # its menu and which file is picked, and the sign's box, which a fresh walk opens shut.
    saves_keep_everything except: %i[slot saved mode shown number choosing next_choosing opening open_on
                                     note reading typed pen tick]

    slot = 0     # the file picked on the file screen, and the one START saves to
    saved = 0   # frames left of "SAVED" after START
    mode = :files
    shown = Array.new(3, 0) # each file's steps, for the file screen
    number = 1 # the picked file's number, as the second step shows it

    # The file screen is two steps: pick a file, then say what to do with it. Which step is
    # on screen changes at the top of a frame, never part way through one — both menus read
    # the A button, and a press that opened the second step must not also choose in it.
    choosing = false
    next_choosing = false
    opening = false # the first frame of the second step
    open_on = 0 # the row its cursor opens on: 0 for a file with a walk in it, 1 for an empty one
    # --- PICTURES THE GAME DRAWS WHILE IT RUNS ---
    #
    # Everything above was drawn before the game was built. These two are drawn by the game,
    # out of what is happening: a box along the bottom that a signpost's words are typed into
    # a letter at a time — words that say which file you are walking in and how far you have
    # come, so nothing could have drawn them in advance — and a little map in the corner that
    # gains a dot wherever you walk. A `canvas` is a picture you draw into with words (a
    # pixel, a rectangle, a letter, a number), and what you draw shows on the next frame.
    #
    #     box = canvas :box, width: 192, height: 16, colors: [...]
    #     pen += box.draw_letter(note[typed], pen, 5, :white)   # one letter, then the next
    #
    # A SUPER NINTENDO SHOWS TWO BACKGROUNDS AT ONCE, and the world and the mist are both of
    # them, so there the box is a picture sprites show instead (`as: :sprite`): the same words,
    # typed the same way.
    two_backgrounds = console.backgrounds < 3
    note = Array.new(capacity: 32, width: :byte) # the sign's words, as letters, put together as you read
    box = canvas :box, width: 192, height: 16, colors: [:transparent, :white, rgb(2, 4, 12)],
                       as: two_backgrounds ? :sprite : :tiles
    # The map the box's tiles are shown through: a blank screen's worth of rows with the box along the bottom,
    # three tiles in from each side. Worked out once, here, since it never changes.
    box_map = two_backgrounds ? nil : Array.new(18) { [nil] * 30 } + box.cells.map { |row| [nil] * 3 + row + [nil] * 3 }
    trail = canvas :trail, width: 32, height: 32, colors: %i[transparent white blue], as: :sprite
    reading = false # true while the sign's box is open
    typed = 0     # how many of its letters are up
    pen = 0         # where the next one goes
    tick = 0

    # One more letter of the sign's words, where the last one ended. A `func`, because two
    # places type a letter and drawing one is a fair amount of code: as a routine it is
    # written once and called from both.
    func(:type_a_letter) do
      pen += box.draw_letter(note[typed], pen, 5, :white)
      typed += 1
    end

    # Open the sign's box and put its words together, from the file you are walking in and
    # the steps it has taken. It runs on the one frame A is pressed, so it is kept out of the
    # quick memory (`fast: false`) where the code every frame runs would rather be.
    func(:open_the_sign, fast: false) do
      note.clear
      "FILE ".each_char { |char| note.push char.ord }
      note.push slot + 49 # the file's number, 1 to 3, as the letter that draws it
      ", ".each_char { |char| note.push char.ord }
      [10_000, 1000, 100, 10].each do |power|
        note.push ((steps / power) % 10) + 48 if steps >= power
      end
      note.push (steps % 10) + 48
      " STEPS".each_char { |char| note.push char.ord }
      # The forecast, a toss of a coin: `chance(50)` is true on half the times it is asked.
      # It stays on the verb, not a Ruby `Random`, because the save file keeps the game's own
      # `random_numbers` (see `files` above), and a Ruby `Random` has no such number to keep.
      if chance(50)
        " FAIR".each_char { |char| note.push char.ord }
      else
        " MIST".each_char { |char| note.push char.ord }
      end
      box.clear rgb(2, 4, 12)
      typed = 0
      pen = 4
      reading = true
    end

    # A fresh walk starts with no box open and a map showing only the pond — one dot of the
    # map for every tile of the world, which is 8 pixels.
    fresh_pictures = lambda do
      box.clear
      reading = false
      trail.clear
      trail.fill_rect POND_COLS.first, POND_ROWS.first, POND_COLS.size, POND_ROWS.size, :blue
    end

    # Put the world back around the hero at the place a file says. The window's corner sits
    # as far back from the hero's world position as the hero sits into the screen.
    place_hero = lambda do
      world.scroll_to px - hero.x, py - hero.y
      fresh_pictures.call
    end

    # A plain backdrop for the file screen, so its words are not read over scenery — on a
    # console with backgrounds to spare. On a Super Nintendo the words are read over the misty
    # world instead.
    image :panel, "#" => rgb(2, 4, 12) do
      "########\n" * 8
    end
    tiles :panels, "#" => :panel

    # THE FILE SCREEN. First the three files, each with how far its walk got — read out of
    # the save without loading it — or EMPTY. Pick one, and then what to do with it:
    # CONTINUE, COPY TO NEXT and ERASE are grey while it is empty, because the menu reads
    # `files[slot].good?` every frame.
    scene :files do
      hero.hide
      opening = next_choosing && !choosing
      choosing = next_choosing
      number = slot + 1
      layer(:words) do
        background :backdrop, tiles: :panels, map: Array.new(20) { "#" * 30 } unless two_backgrounds
        # The map of the walk you left, in the same corner it had while you walked. A
        # picture the game paints can be shown on any number of screens; each one puts it
        # up from what the game last drew, so nothing here has to draw it again.
        sprite :trail, at: [204, 4]

        # Second step, written first: on the frame a file is picked this menu is not yet up,
        # so the press that picked the file is not taken as a choice here too.
        if choosing
          draw_text "FILE", 72, 32, :yellow
          draw_number number, 104, 32, :yellow, digits: 1
          actions = menu :actions, at: [72, 60], starts_on: 1 do |m|
            m.item("CONTINUE", enabled: files[slot].good?) do
              files[slot].load
              place_hero.call
              mode = :walking
            end
            m.item("NEW GAME") do
              files.reset
              place_hero.call
              mode = :walking
            end
            m.item("COPY TO NEXT", enabled: files[slot].good?) do
              files.copy slot, to: (slot + 1) % 3
              next_choosing = false
            end
            m.item("ERASE", enabled: files[slot].good?) do
              files[slot].erase
              next_choosing = false
            end
            m.item("BACK") { next_choosing = false }
          end
          # The cursor opens on CONTINUE for a file there is something in, and on NEW GAME for an empty one.
          actions.picked = open_on if opening
        end

        # EVERY LETTER ON THIS SCREEN IS A SPRITE, and a game has 128 of those for all its
        # screens together — so the words here are kept short. A row that greys itself is
        # drawn both ways, and costs its letters twice.
        unless choosing
          3.times do |n|
            row = 60 + (n * 16)
            shown[n] = files[n].peek(steps)
            if files[n].good?
              draw_number shown[n], 136, row, :white, digits: 4
            else
              draw_text "NEW", 136, row, :gray
            end
          end
          menu :files, at: [64, 60], spacing: 16 do |m|
            3.times do |n|
              m.item("FILE #{n + 1}") do
                slot = n
                open_on = files[n].good? ? 0 : 1
                next_choosing = true
              end
            end
          end
        end
      end
    end

    scene :walking do
      hero.show
      # Hold a direction to walk. This is the same `move` any sprite takes — nothing
      # here knows the world is bigger than the screen. The world is a torus, so there's
      # no edge to bump into: keep going and it wraps.
      if held(:left)
        hero.move :left, by: speed
        px -= speed
      end
      if held(:right)
        hero.move :right, by: speed
        px += speed
      end
      # Walking north takes you into the mist and south brings you back out of it. The
      # layer is see-through by whatever this holds, so the weather is one variable.
      if held(:up)
        hero.move :up, by: speed
        py -= speed
        mist += MIST_PER_STEP
      end
      if held(:down)
        hero.move :down, by: speed
        py += speed
        mist -= MIST_PER_STEP
      end
      mist.clamp! 0, THICKEST
      steps += 1 if held(:left) || held(:right) || held(:up) || held(:down)

      # START saves the walk into the picked file; SELECT goes back to the file screen.
      if pressed(:start)
        files[slot].save
        saved = 60
      end
      if pressed(:select)
        next_choosing = false
        mode = :files
      end
      saved -= 1 if saved > 0
      layer(:words) { draw_text "SAVED", :center, 16, :white if saved > 0 }

      # THE SIGN. Stand by it and press A: the box opens and its words type themselves out,
      # two frames a letter. A while they are typing puts the rest up at once, and A once
      # they are all up closes it. The words are put together as the box opens, from the
      # file you are walking in and the steps it has taken — a number no picture drawn
      # before the game was built could hold.
      layer(:words) do
        if two_backgrounds
          sprite :box, at: [24, 144]
        else
          background :sign_box, tiles: :box, map: box_map
        end
        sprite :trail, at: [204, 4]
      end
      tick += 1
      if pressed(:a) && reading
        if typed >= note.length
          box.clear
          reading = false
        else
          repeat(32) do
            break if typed >= note.length

            call :type_a_letter
          end
        end
      end
      near = ((px - SIGN_X).abs < READING_REACH_X) && ((py - SIGN_Y).abs < READING_REACH_Y)
      call :open_the_sign if pressed(:a) && !reading && near
      call :type_a_letter if reading && typed < note.length && tick.even?

      # THE MAP: a dot wherever you are, a pixel for every tile of the world. It is never
      # cleared while you walk, so it is a map of everywhere you have been.
      trail.pixel (px & 255) >> 3, (py & 255) >> 3, :white
    end

    # Whichever screen `mode` names runs this frame, and owns what it shows while it runs.
    game_loop { call mode }
  end

  def self.program = GAME.program
  def self.build_rom(**kwargs) = GAME.build_rom(**kwargs)
end

Hero::GAME.write_if_main
