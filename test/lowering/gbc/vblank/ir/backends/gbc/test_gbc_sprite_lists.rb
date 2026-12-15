# frozen_string_literal: true

require "test_helper"
require "compiled_program"

# The color's eight lists of sprite colours. A game whose sprites wear more lists than eight
# still builds: each list borrows one of the eight as a sprite wearing it is placed
# (test/all/vblank/dsl/test_sprite_borrowed_colors.rb and test/all/vblank/builder/test_colors_in_use.rb
# play that on every lowering). What cannot fit is a set given to `colors_in_use` with more than
# eight lists, since a set's lists are shown together; that is refused here, naming the set.
class TestGBCSpriteLists < Minitest::Test
  include CompiledProgram

  GBC = VBlank::IR::Backends::GBC

  SHIP = Array.new(64) { |i| (i % 8) < 4 ? :red : :green }.freeze

  def test_a_set_of_more_than_eight_lists_is_refused_naming_the_set
    error = assert_raises(GBC::LoweringError) { GBC.new.build(one_set_of(9)) }

    assert_match(/needs 9 lists of colours at once/, error.message)
    assert_match(/holds 8 lists for sprites/, error.message)
    assert_match(/test_gbc_sprite_lists\.rb:\d+/, error.message)
    assert_match(/give that set 8 lists or fewer/, error.message)
  end

  def test_a_set_of_eight_lists_builds
    assert GBC.new.build(one_set_of(8))
  end

  # The most rounds of filler tried, a bound for the search below: the first scene's code is some
  # 20 bytes an addition, so a bank of 16,384 bytes is passed well before this many.
  MOST_FILLER_ROUNDS = 40

  # The ship and the sprites of a scene in the game that splits the banks (see
  # .rounds_that_split_the_banks): a ship of 64 is sixty-four pieces, and seven sprites a scene make
  # the scene's lists and the ship's pieces more than the first bank holds beside the code.
  BANK_SPLIT_SHIP = 64
  BANK_SPLIT_SPRITES = 7

  # The fewest rounds of filler that put the ship's pieces, the scene's colours and the later
  # scenes' code in three different banks, with the scene's colours lent from a bank after the
  # first. Found by building the game with one round more each time, as the size of the code a
  # round makes is the compiler's to change, and a count written down here would not stay right.
  # The linker keeps the code that runs most in the first bank and places what is left where there
  # is room (CallClusters), so the filler runs on every pass of the first scene: code that runs
  # only as the game starts is placed after the busy code and leaves the data beside it.
  def self.rounds_that_split_the_banks
    (1..MOST_FILLER_ROUNDS).find do |rounds|
      code = GBC.new.build(bank_split_game(rounds).program(console: :gbc)).built.code
      colors = code.fetch("art_lent_scene_1_colors").bank
      pieces = code.fetch("art_pieces_0").bank
      colors.positive? && pieces != colors && pieces != code.fetch("routine _scene_fading1").bank
    end
  end

  def self.bank_split_game(rounds)
    fading_scenes(size: BANK_SPLIT_SHIP, sprites: BANK_SPLIT_SPRITES, filler: rounds)
  end

  # Scenes that each fade their own sprites, as a game fades every screen in and out: three
  # scenes, three sprites each, each sprite stepping through 33 lists of its own. That is 297
  # lists in all, more than the 254 a build numbers for the whole game, and 99 for any one
  # scene, since a scene never shows another's sprites. +size+ is the ships' width and height, so
  # a ship of 16 is four pieces. With +filler+ rounds of 60 additions each, code the first scene
  # never runs, each addition written out, the first scene is too big for one bank, so the ship's
  # pieces and the other scenes' code are not in the same bank (see .rounds_that_split_the_banks).
  def self.fading_scenes(scenes: 3, sprites: 3, steps: 33, size: 8, filler: 0)
    ship = Array.new(size * size) { |i| ((i % size) + (i / size)).even? ? :red : :green }
    VBlank.game("FADING SCENES", consoles: %i[gbc]) do
      screen :tiled
      image :ship, width: size, height: size, data: ship, colors: %i[transparent red green]
      showing = 0
      scenes.times do |s|
        scene :"fading#{s}" do
          if s.zero? && filler.positive?
            # Run on every pass of the first scene, with its total read, so the build keeps every
            # addition: a branch never taken is left out, and code that runs only as the game
            # starts is placed after the busy code, in banks of its own (CallClusters). A number
            # of its own each time, not one that counts up, so the additions stay written out:
            # ones alike, or differing only by a count, are made one loop.
            total = var :total, 0
            filler.times { |round| 60.times { |i| total = total + ((((round * 60) + i) * 7919) % 251) } }
            total = 0 if total == 1_000_000_007
          end
          ships = (0...sprites).map do |n|
            # In runs of 64 at most, since the compiler writes a loop out only that far.
            lists = [0, 64].flat_map do |from|
              (from...[from + 64, steps].min).map do |step|
                colors :"fade#{s}_#{n}_#{step}", [:transparent, VBlank::Graphics::Color.rgb(step % 32, (s * sprites) + n, step / 32),
                                                  VBlank::Graphics::Color.rgb(31 - (step % 32), s, n)]
                :"fade#{s}_#{n}_#{step}"
              end
            end
            [sprite(:"ship#{s}_#{n}", at: [16 + (n * 16), 16 + (s * 16)], facing: { ship: :ship }), lists]
          end
          step = var :"step#{s}", 0
          ships.each { |ship, lists| ship.draw_with lists, showing: step }
          if step == steps - 1
            step = 0
            showing = (s + 1) % scenes
          else
            step += 1
          end
        end
      end
      game_loop do
        call scenes.times.to_h { |s| [s, :"fading#{s}"] }, number: showing
      end
    end
  end

  def test_scenes_fading_more_lists_than_a_build_numbers_play_as_the_interpreter_plays_them
    game_player.run(TestGBCSpriteLists.fading_scenes.program(console: :gbc), frames: 110)
  end

  # A sprite's pieces are read from the bank its picture is kept in, put in view for the reading.
  # A scene's own list is copied in from the bank that scene's colours are in, on the sprite's first
  # piece, and the pieces' bank has to be put back after it for the rest. This game is laid out so
  # that the bank put back would otherwise be the code's, not the pieces': the later scenes' code
  # is in the second bank, the ship's pieces in the third.
  def test_scenes_fading_sprites_of_many_pieces_play_as_the_interpreter_plays_them
    rounds_that_split_the_banks = TestGBCSpriteLists.rounds_that_split_the_banks
    assert rounds_that_split_the_banks, "no filler up to #{MOST_FILLER_ROUNDS} rounds splits the banks"
    game = TestGBCSpriteLists.bank_split_game(rounds_that_split_the_banks)
    code = GBC.new.build(game.program(console: :gbc)).built.code
    assert_operator code.fetch("art_lent_scene_1_colors").bank, :positive?
    refute_equal code.fetch("art_pieces_0").bank, code.fetch("routine _scene_fading1").bank,
                 "the filler no longer puts the pieces and the code in different banks: change how much there is"

    game_player.run(game.program(console: :gbc), frames: 110)
  end

  # Each scene's fade steps every sprite to a list it has not worn on every pass, and each
  # pass still fits its frame, every sprite finding one of the eight for its list, through
  # every handover from one scene to the next.
  def test_scenes_fading_more_lists_than_a_build_numbers_fit_each_frame
    rom = TestGBCSpriteLists.fading_scenes.build_rom(console: :gbc, out: StringIO.new, err: StringIO.new, profile: false)
    result = rom.profile(out: StringIO.new, frames: 100, settle: 10)

    assert_equal result.frames, result.passes
    assert_equal 0, result.lists_missed
  end

  # Eight sprites of one scene each fading through 33 lists: 264 lists for the scene alone, more
  # than the 254 a byte numbers. The scene's lists are then numbered in pages, each sprite's in one
  # page, and the picture is the interpreter's after every pass, through every fade and every
  # handover between the two scenes.
  def test_one_scene_wearing_more_lists_than_a_byte_numbers_plays_as_the_interpreter_plays_it
    game_player.run(TestGBCSpriteLists.fading_scenes(scenes: 2, sprites: 8, steps: 33).program(console: :gbc), frames: 110)
  end

  # The worst a scene can ask of the lending: all eight sprites take a list they have not worn on
  # every pass, as the console's own fades write all eight sprite palettes on each of their frames
  # (Pan Docs, "LCD Color Palettes"). The copy of the eight lists' colours is a part of the frame
  # that cannot be less; the lookup that finds each sprite a slot is held to a bound on how long
  # the console is left asleep, which a lookup a few hundred cycles slower for every sprite fails.
  def worst_case_idle_share(steps:)
    rom = TestGBCSpriteLists.fading_scenes(scenes: 2, sprites: 8, steps: steps)
          .build_rom(console: :gbc, out: StringIO.new, err: StringIO.new, profile: false)
    result = rom.profile(out: StringIO.new, frames: 100, settle: 10)
    assert_equal result.frames, result.passes
    assert_equal 0, result.lists_missed
    result.idle_share
  end

  # 241 lists a scene: each scene numbers its own, in a byte.
  def test_a_scene_fading_eight_sprites_leaves_the_console_asleep_for_most_of_each_frame
    assert_operator worst_case_idle_share(steps: 30), :>, 0.63
  end

  # 265 lists a scene: in pages, which costs a little more.
  def test_one_scene_wearing_more_lists_than_a_byte_numbers_fits_each_frame
    assert_operator worst_case_idle_share(steps: 33), :>, 0.60
  end

  # The tries a build made: the plain one, lending the lists, numbering them by scene, and a fourth
  # numbering a scene's in pages. Each scene's sprites wear their steps and the ship's own colours
  # once between them: 11 sprites of 23 steps are 254 lists, and 3 of 85 are 256. A scene at
  # exactly 254 stops at the third try, so it builds as it did before pages.
  def test_a_scene_of_254_lists_is_not_numbered_in_pages
    assert_equal 3, tries_of(TestGBCSpriteLists.fading_scenes(scenes: 2, sprites: 11, steps: 23))
  end

  def test_a_scene_of_256_lists_is_numbered_in_pages
    assert_equal 4, tries_of(TestGBCSpriteLists.fading_scenes(scenes: 2, sprites: 3, steps: 85))
  end

  # A sprite's lists are all in one page, so one wearing more than a page holds is refused, naming
  # the picture it is drawn as. Its 127 steps and the ship's own colours are 128 lists.
  def test_one_sprite_wearing_more_lists_than_a_page_holds_is_refused_naming_it
    error = assert_raises(VBlank::BuildError) do
      TestGBCSpriteLists.fading_scenes(scenes: 2, sprites: 2, steps: 127).program(console: :gbc).then { |p| GBC.new.build(p) }
    end

    assert_match(/the sprite drawn as :ship/, error.message)
    assert_match(/127 lists/, error.message)
  end

  def tries_of(game)
    gbc = GBC.new
    gbc.build(game.program(console: :gbc))
    gbc.tries
  end

  # Eight things in a pool, each drawn in a list of its own, seven standing still and the last
  # walking off the left of the screen and back. Every one of them has its fields read on every
  # pass, so this is what a pool costs when it is doing no more than being looked at.
  def self.walking_things
    VBlank.game("WALKING THINGS", consoles: %i[gbc]) do
      screen :tiled
      image :ship, width: 8, height: 8, data: SHIP, colors: %i[transparent red green]
      names = (0...8).map { |n| :"kind#{n}" }
      names.each_with_index { |name, n| colors name, [:transparent, Color.rgb(21, 10, n), Color.rgb(31 - n, n, 9)] }
      things = pool :thing, x: 0, y: 0, kind: 0, capacity: 8, image: :ship
      7.times { |n| things.spawn x: 20 + (n * 16), y: 40, kind: n }
      things.spawn x: 20, y: 80, kind: 7
      tick = var :tick, 0
      game_loop do
        tick += 1
        things.each do |thing|
          thing.draw_with names, showing: thing.kind
          if thing.kind == 7
            if tick <= 20
              thing.x -= 3
            else
              thing.x += 3
            end
          end
        end
      end
    end
  end

  def test_a_thing_walking_off_the_screen_and_back_keeps_its_colours
    run = game_player.run(TestGBCSpriteLists.walking_things.program(console: :gbc), frames: 40)

    assert_equal Color.rgb(21, 10, 7), run.screen.pixel(21, 81)
  end

  def test_eight_things_in_a_pool_fit_each_frame
    rom = TestGBCSpriteLists.walking_things.build_rom(console: :gbc, out: StringIO.new, err: StringIO.new, profile: false)
    result = rom.profile(out: StringIO.new, frames: 60, settle: 10)

    assert_equal result.frames, result.passes
  end

  private

  # A pool of things each wearing one of +count+ lists, all of them in one set, beside a set of one.
  def one_set_of(count)
    names = (0...count).map { |n| :"set#{n}" }
    ship_art = SHIP
    compiled_program do
      screen :tiled
      image :ship, width: 8, height: 8, data: ship_art, colors: %i[transparent red green]
      names.each_with_index { |name, n| colors name, [:transparent, Color.rgb(n, 31 - n, 5), Color.rgb(31 - n, n, 9)] }
      things = pool :thing, x: 0, y: 0, kind: 0, capacity: 2, image: :ship
      things.spawn x: 40, y: 40, kind: 0
      game_loop do
        colors_in_use [names.first(1), names], showing: 1
        things.each { |thing| thing.draw_with names, showing: thing.kind }
      end
    end
  end
end
