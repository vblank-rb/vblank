# frozen_string_literal: true

require "test_helper"

# A scene whose sprites wear more than 254 lists of colours keeps them in pages, and counts what
# its sprites did to know which of the eight palettes can be taken
# (Runtime::Picture#emit_lend_exact). These games hold that count to the rule: one of the eight is
# free when every sprite placed in it on the last pass has asked again and nothing was placed in it
# on this pass.
class TestGBCPagedSpriteLists < Minitest::Test
  GBC = VBlank::IR::Backends::GBC
  Picture = GBC::Runtime::Picture

  SHIP = Array.new(64) { :red }.freeze
  SHOWN = 8

  # A scene of +count+ sprites, past 254 lists. The first eight show a list each and the rest are
  # shown only for the first two passes, in the first sprite's list. Every sprite wears fillers it
  # never shows. +stepper+ goes to and from a list of its own on every pass, so the list it needs
  # is never held, all eight have been placed in, and the one it leaves is free only by the count.
  def self.stepping(count:, stepper: 0)
    VBlank.game("PAGED STEP", consoles: %i[gbc]) do
      screen :tiled
      image :ship, width: 8, height: 8, data: SHIP, colors: %i[transparent red]
      scene :field do
        (SHOWN + 1).times { |n| colors :"shown#{n}", [:transparent, VBlank::Graphics::Color.rgb(31 - (n * 3), 6 + (n * 3), 2)] }
        fillers = (254 / count) + 1
        sprites = (0...count).map do |i|
          own = (0...fillers).map do |n|
            colors :"own#{i}_#{n}", [:transparent, VBlank::Graphics::Color.rgb(n % 32, i % 32, 16 + ((n / 32) * 2) + (i / 32))]
            :"own#{i}_#{n}"
          end
          lists = [:"shown#{i < SHOWN ? i : 0}", *(i == stepper ? [:"shown#{SHOWN}"] : []), *own]
          [sprite(:"ship#{i}", at: [8 + ((i % 10) * 14), 20 + ((i / 10) * 20)], facing: { ship: :ship }), lists]
        end
        # `var`: declared inside a scene's body, and set once at power-on.
        tick = var :tick, 0
        # `var`: declared inside a scene's body, and set once at power-on.
        step = var :step, 0
        tick += 1
        step = 1 - step if tick > 3 # once those to be hidden have been gone a pass, no longer waited on
        sprites.each_with_index do |(place, lists), i|
          place.hide if i >= SHOWN && tick > 2
          place.draw_with lists, showing: (i == stepper ? step : 0)
        end
      end
      scene_number = 0
      game_loop do
        scene_number += 1 if pressed(:a) # a write, so that scene_number is a number the game keeps
        call({ 0 => :field }, number: scene_number)
      end
    end
  end

  # Two scenes, the second up from pass 10 to pass 20, and a sprite in no scene that shows while
  # the first is up. The first scene's seven lists and that sprite's one are the eight. The second
  # scene shows eight of its own, so on its first pass the last of them needs the palette the
  # sprite in no scene has left. That palette is free only if leaving the scene cleared what every
  # sprite was placed in, since the sprite is not placed again.
  def self.left_and_come_back_to
    VBlank.game("PAGED RETURN", consoles: %i[gbc]) do
      screen :tiled
      image :ship, width: 8, height: 8, data: SHIP, colors: %i[transparent red]
      colors :outside, [:transparent, VBlank::Graphics::Color.rgb(31, 31, 31)]
      guard = sprite(:guard, at: [8, 100], facing: { ship: :ship })
      [7, 8].each_with_index do |count, s|
        scene :"field#{s}" do
          sprites = (0...count).map do |i|
            own = (0...37).map do |n|
              colors :"own#{s}_#{i}_#{n}", [:transparent, VBlank::Graphics::Color.rgb(n % 32, i, 8 + (s * 8) + (n / 32))]
              :"own#{s}_#{i}_#{n}"
            end
            [sprite(:"ship#{s}_#{i}", at: [8 + (i * 16), 40], facing: { ship: :ship }), own]
          end
          sprites.each { |place, lists| place.draw_with lists, showing: 0 }
        end
      end
      scene_number = 0
      passes = 0
      game_loop do
        passes += 1
        scene_number = 1 if passes == 10
        scene_number = 0 if passes == 20
        guard.draw_with [:outside], showing: 0
        guard.hide
        guard.show if scene_number == 0
        call({ 0 => :field0, 1 => :field1 }, number: scene_number)
      end
    end
  end

  # Sprites 7 and 8 show one list, sprites 0 to 6 seven others: eight worn. On pass +at+ sprite 8
  # leaves for a new one as sprite 0 leaves its own for sprite 1's, so eight are still worn. The
  # sprite declared last is placed first, so sprite 8 asks before the rest have: every palette is
  # waited on, its own by sprite 7, and the new list is missed, once. A count that forgets a sprite
  # yet to ask takes a palette from under it and misses nothing.
  def self.leaving_for_another(at:)
    VBlank.game("PAGED LEAVE", consoles: %i[gbc]) do
      screen :tiled
      image :ship, width: 8, height: 8, data: SHIP, colors: %i[transparent red]
      scene :field do
        (SHOWN + 1).times { |n| colors :"shown#{n}", [:transparent, VBlank::Graphics::Color.rgb(31 - (n * 3), 6 + (n * 3), 2)] }
        shows = [7, 1, 2, 3, 4, 5, 6, 0, 0]
        sprites = shows.each_with_index.map do |first, i|
          own = (0...30).map do |n|
            colors :"own#{i}_#{n}", [:transparent, VBlank::Graphics::Color.rgb(n % 32, i, 16)]
            :"own#{i}_#{n}"
          end
          second = { 8 => SHOWN, 0 => 1 }.fetch(i, first)
          [sprite(:"ship#{i}", at: [8 + (i * 16), 40], facing: { ship: :ship }), [:"shown#{first}", :"shown#{second}", *own]]
        end
        # `var`: declared inside a scene's body, and set once at power-on.
        tick = var :tick, 0
        # `var`: declared inside a scene's body, and set once at power-on.
        step = var :step, 0
        tick += 1
        step = 1 if tick == at
        sprites.each { |place, lists| place.draw_with lists, showing: step }
      end
      scene_number = 0
      game_loop do
        scene_number += 1 if pressed(:a) # a write, so that scene_number is a number the game keeps
        call({ 0 => :field }, number: scene_number)
      end
    end
  end

  # The sprites not shown after the first two passes keep their records while their pass's number
  # comes round again, more than once. Thirty-one sprites is the first count that needs two records
  # aged on each pass, and forty is the most a game numbers.
  def test_sprites_hidden_past_every_pass_number_are_not_waited_on
    frames = 3 * Picture::LENT_PASS_NUMBERS

    [31, 40].each do |count|
      game_player.run(TestGBCPagedSpriteLists.stepping(count: count).program(console: :gbc), frames: frames)
    end
  end

  # Scene :big is past 254 lists and is never played, so the game numbers its lists in pages.
  # Scene :play shows four sprites under one of four messages of sixteen letters, one at a time: it
  # declares 68 sprites and shows 20. Each sprite a screen declares has a number and a record of its
  # own, so there are more records than the console has places for sprites.
  def self.messages_one_at_a_time
    VBlank.game("PAGED MESSAGES", consoles: %i[gbc]) do
      screen :tiled
      image :ship, width: 8, height: 8, data: SHIP, colors: %i[transparent red]
      scene :play do
        (0...4).each do |i|
          colors :"still#{i}", [:transparent, VBlank::Graphics::Color.rgb(31 - (i * 7), i * 9, 2)]
          sprite(:"ship#{i}", at: [8 + (i * 20), 20], facing: { ship: :ship }).draw_with [:"still#{i}"], showing: 0
        end
        # `var`: declared inside a scene's body, and set once at power-on.
        tick = var :tick, 0
        # `var`: declared inside a scene's body, and set once at power-on.
        which = var :which, 1
        tick += 1
        which = (tick / 4 % 4) + 1
        draw_text "AAAAAAAAAAAAAAAA", 0, 128, :white if which == 1
        draw_text "BBBBBBBBBBBBBBBB", 0, 128, :white if which == 2
        draw_text "CCCCCCCCCCCCCCCC", 0, 128, :white if which == 3
        draw_text "DDDDDDDDDDDDDDDD", 0, 128, :white if which == 4
      end
      scene :big do
        # `var`: declared inside a scene's body, and set once at power-on.
        step = var :step, 0
        11.times do |i|
          lists = (0...24).map do |n|
            colors :"list#{i}_#{n}", [:transparent, VBlank::Graphics::Color.rgb(n % 32, i, n / 32)]
            :"list#{i}_#{n}"
          end
          sprite(:"big#{i}", at: [8 + (i * 12), 100], facing: { ship: :ship }).draw_with lists, showing: step
        end
        step += 1
      end
      at = 0
      game_loop do
        at += 1 if pressed(:a) # a write, so that at is a number the game keeps
        call({ 0 => :play, 1 => :big }, number: at)
      end
    end
  end

  def test_sprites_that_never_show_together_each_keep_a_record
    program = TestGBCPagedSpriteLists.messages_one_at_a_time.program(console: :gbc)
    places = GBC.new.build(program).built.runtime
    at = places.fetch(Picture::LENT_COUNTS)
    following = places.values.select { |place| place > at }.min

    assert_operator following - at, :>=, Picture::LENT_PLACED_BY + 68
    game_player.run(program, frames: 40)
  end

  # ### The rule, played beside the cartridge

  SHARED_LISTS = 11
  HIDDEN = -1

  # For each of +passes+, what each of +count+ sprites shows: the number of a list, or HIDDEN.
  # Most are one of the first +worn+ shared lists, some one of the sprite's own two.
  def self.churn(count:, seed:, worn:, passes:)
    random = Random.new(seed)
    now = Array.new(count) { random.rand(worn) }
    up = Array.new(count, true)
    Array.new(passes) do
      count.times do |i|
        if random.rand < 0.1
          now[i] = random.rand(6).zero? ? SHARED_LISTS + random.rand(2) : random.rand(worn)
        end
        up[i] = !up[i] if random.rand < 0.1
      end
      Array.new(count) { |i| up[i] ? now[i] : HIDDEN }
    end
  end

  # The palette the rule gives each shown sprite on each pass of +table+ (#churn): the one that
  # holds its list, or else a free one, or else nought, a list missed. The sprite declared last is
  # placed first.
  def self.palettes_by_rule(table)
    holds = Array.new(8)
    placed = []
    records = {}
    table.map do |row|
      last_placed = placed
      placed = []
      waiting = records
      records = {}
      shown = {}
      (row.length - 1).downto(0) do |i|
        next if row[i] == HIDDEN

        list = row[i] < SHARED_LISTS ? row[i] : [i, row[i]]
        slot = holds.index(list)
        if !slot && placed.uniq.length < 8
          slot = (0...8).find { |s| !placed.include?(s) && !last_placed.include?(s) }
          unless slot
            waiting.delete(i)
            slot = (0...8).find { |s| !placed.include?(s) && !waiting.value?(s) }
          end
          holds[slot] = list if slot
        end
        shown[i] = slot || 0
        next unless slot

        waiting.delete(i)
        placed << slot
        records[i] = slot
      end
      shown
    end
  end

  # +count+ sprites, each showing on pass n what row n of +table+ says.
  def self.churning(table, count:)
    flat = table.flatten
    owned = (254 / count) + 3
    VBlank.game("PAGED RULE", consoles: %i[gbc]) do
      screen :tiled
      image :ship, width: 8, height: 8, data: SHIP, colors: %i[transparent red]
      scene :field do
        SHARED_LISTS.times { |n| colors :"shared#{n}", [:transparent, VBlank::Graphics::Color.rgb(31 - n, n, 1)] }
        sprites = (0...count).map do |i|
          own = (0...owned).map do |n|
            colors :"own#{i}_#{n}", [:transparent, VBlank::Graphics::Color.rgb(n % 32, i % 32, 16 + ((n / 32) * 2) + (i / 32))]
            :"own#{i}_#{n}"
          end
          place = sprite(:"ship#{i}", at: [8 + ((i % 10) * 14), 20 + ((i / 10) * 20)], facing: { ship: :ship })
          [place, [*(0...SHARED_LISTS).map { |n| :"shared#{n}" }, *own]]
        end
        # `var`: declared inside a scene's body, and set once at power-on.
        tick = var :tick, 0
        sprites.each_with_index do |(place, lists), i|
          shows = flat[(tick * count) + i]
          place.hide
          place.show if shows >= 0
          place.draw_with lists, showing: shows.clamp(0, SHARED_LISTS + 1)
        end
        tick += 1 if tick < table.length - 1
      end
      scene_number = 0
      game_loop do
        scene_number += 1 if pressed(:a) # a write, so that scene_number is a number the game keeps
        call({ 0 => :field }, number: scene_number)
      end
    end
  end

  # The table of sprites is sent in the blank after a pass, so it holds row 0 of a game's table
  # once the game counts two passes: the first pass counted shows nothing yet.
  PASSES_BEFORE_SHOWN = 2

  # The palette of each shown sprite, read from the console's table of sprites: a sprite is told by
  # its place on the screen, which the table keeps 8 right and 16 down.
  private def palettes_on_screen(reader, shown)
    entries = reader.sprite_table.bytes.each_slice(4).to_h { |y, x, _tile, flags| [[x - 8, y - 16], flags & 7] }
    shown.to_h { |i| [i, entries[[8 + ((i % 10) * 14), 20 + ((i / 10) * 20)]]] }
  end

  # A palette taken from under a sprite, or left waited on for one that has moved off it, shows as a
  # sprite in another palette than the rule's. Twenty sprites on seven of the shared lists, with a
  # list of their own now and then, wear more than eight on many passes.
  def test_each_sprite_is_in_the_palette_the_rule_gives_it_on_every_pass
    table = TestGBCPagedSpriteLists.churn(count: 20, seed: 4, worn: 7, passes: 120)
    rom = TestGBCPagedSpriteLists.churning(table, count: 20)
          .build_rom(console: :gbc, out: StringIO.new, err: StringIO.new, profile: false)
    by_rule = TestGBCPagedSpriteLists.palettes_by_rule(table)
    reader = VBlank::Diagnostics::Verifier.new(rom, frames: 0, count_passes: true)
    read = 0
    400.times do
      reader.step
      pass = reader.passes
      next if pass == read || pass < PASSES_BEFORE_SHOWN || pass - PASSES_BEFORE_SHOWN >= table.length

      read = pass
      want = by_rule[pass - PASSES_BEFORE_SHOWN]
      assert_equal want, palettes_on_screen(reader, want.keys), "pass #{pass}"
    end
    assert_operator read, :>, 100
  ensure
    reader&.close
  end

  def test_the_palette_a_sprite_leaves_is_free_on_that_pass
    game_player.run(TestGBCPagedSpriteLists.stepping(count: 8, stepper: 4).program(console: :gbc), frames: 40)
  end

  def test_a_scene_left_and_come_back_to_waits_on_no_sprite_of_the_scene_left
    game_player.run(TestGBCPagedSpriteLists.left_and_come_back_to.program(console: :gbc), frames: 30)
  end

  def test_a_palette_is_not_taken_from_under_a_sprite_that_has_yet_to_ask
    rom = TestGBCPagedSpriteLists.leaving_for_another(at: 40)
          .build_rom(console: :gbc, out: StringIO.new, err: StringIO.new, profile: false)

    assert_equal 1, rom.profile(out: StringIO.new, frames: 60, settle: 10).lists_missed
  end

  # ### What a scene past 254 lists costs a scene that is not

  # Scene :big wears +steps+ lists in each of eleven sprites and is never played; scene :play shows
  # +shown+ still sprites in one list and keeps +hidden+ more hidden. At 23 steps no scene is past
  # 254 lists, at 24 one is, and the game numbers its lists in pages.
  def self.beside_a_big_scene(steps:, shown:, hidden:)
    VBlank.game("PAGED BESIDE", consoles: %i[gbc]) do
      screen :tiled
      image :ship, width: 8, height: 8, data: SHIP, colors: %i[transparent red]
      scene :play do
        (0...(shown + hidden)).map do |i|
          sprite(:"still#{i}", at: [8 + ((i % 10) * 14), 20 + ((i / 10) * 20)], facing: { ship: :ship }, shown: i < shown)
        end
      end
      scene :big do
        # `var`: declared inside a scene's body, and set once at power-on.
        step = var :step, 0
        11.times do |i|
          lists = (0...steps).map do |n|
            colors :"list#{i}_#{n}", [:transparent, VBlank::Graphics::Color.rgb(n % 32, i, n / 32)]
            :"list#{i}_#{n}"
          end
          sprite(:"big#{i}", at: [8 + (i * 12), 100], facing: { ship: :ship }).draw_with lists, showing: step
        end
        step += 1
      end
      at = 0
      game_loop do
        at += 1 if pressed(:a) # a write, so that at is a number the game keeps
        call({ 0 => :play, 1 => :big }, number: at)
      end
    end
  end

  # The console runs at double speed, where a line is 228 of its cycles.
  CYCLES_A_LINE = 228

  # +count+ still sprites, all shown, on eight lists, with +stepper+ going to and from a ninth on
  # every pass, so every pass counts. The sprite declared last asks first: with it as the stepper
  # the count is made before any other has asked, and with the first declared, after all have.
  def self.counting(count:, stepper:)
    VBlank.game("PAGED COUNT", consoles: %i[gbc]) do
      screen :tiled
      image :ship, width: 8, height: 8, data: SHIP, colors: %i[transparent red]
      scene :field do
        (SHOWN + 1).times { |n| colors :"shown#{n}", [:transparent, VBlank::Graphics::Color.rgb(31 - (n * 3), 6 + (n * 3), 2)] }
        sprites = (0...count).map do |i|
          own = (0...((254 / count) + 2)).map do |n|
            colors :"own#{i}_#{n}", [:transparent, VBlank::Graphics::Color.rgb(n % 32, i % 32, 16 + ((n / 32) * 2) + (i / 32))]
            :"own#{i}_#{n}"
          end
          lists = [:"shown#{i == stepper ? SHOWN - 1 : i % (SHOWN - 1)}", :"shown#{SHOWN}", *own]
          [sprite(:"ship#{i}", at: [8 + ((i % 10) * 14), 20 + ((i / 10) * 20)], facing: { ship: :ship }), lists]
        end
        # `var`: declared inside a scene's body, and set once at power-on.
        step = var :step, 0
        step = 1 - step
        sprites.each_with_index { |(place, lists), i| place.draw_with lists, showing: (i == stepper ? step : 0) }
      end
      scene_number = 0
      game_loop do
        scene_number += 1 if pressed(:a) # a write, so that scene_number is a number the game keeps
        call({ 0 => :field }, number: scene_number)
      end
    end
  end

  # +count+ sprites on seven lists, each going to the next list and back on every pass, so each is
  # in another palette than on the pass before. The sprite declared last is placed first and goes
  # between a list of its own and the eighth, neither held by then, so every pass counts before any
  # other sprite is placed.
  def self.all_moving(count:)
    VBlank.game("PAGED ALL MOVE", consoles: %i[gbc]) do
      screen :tiled
      image :ship, width: 8, height: 8, data: SHIP, colors: %i[transparent red]
      scene :field do
        (SHOWN + 1).times { |n| colors :"shown#{n}", [:transparent, VBlank::Graphics::Color.rgb(31 - (n * 3), 6 + (n * 3), 2)] }
        sprites = (0...count).map do |i|
          own = (0...((254 / count) + 2)).map do |n|
            colors :"own#{i}_#{n}", [:transparent, VBlank::Graphics::Color.rgb(n % 32, i % 32, 16 + ((n / 32) * 2) + (i / 32))]
            :"own#{i}_#{n}"
          end
          moving = [:"shown#{i % (SHOWN - 1)}", :"shown#{(i + 1) % (SHOWN - 1)}"]
          moving = [:"shown#{SHOWN - 1}", :"shown#{SHOWN}"] if i == count - 1
          [sprite(:"ship#{i}", at: [8 + ((i % 10) * 14), 20 + ((i / 10) * 20)], facing: { ship: :ship }), [*moving, *own]]
        end
        # `var`: declared inside a scene's body, and set once at power-on.
        step = var :step, 0
        step = 1 - step
        sprites.each { |place, lists| place.draw_with lists, showing: step }
      end
      scene_number = 0
      game_loop do
        scene_number += 1 if pressed(:a) # a write, so that scene_number is a number the game keeps
        call({ 0 => :field }, number: scene_number)
      end
    end
  end

  # Thirty-seven is at the edge of the frame: a pass of this game fits one only while a sprite that
  # changes palette after the count takes itself off with a few instructions.
  def test_a_pass_that_counts_and_moves_every_sprite_fits_the_frame
    rom = TestGBCPagedSpriteLists.all_moving(count: 37)
          .build_rom(console: :gbc, out: StringIO.new, err: StringIO.new, profile: false)

    result = rom.profile(out: StringIO.new, frames: 100, settle: 10)

    assert_equal 0, result.lists_missed
    assert_equal result.frames, result.passes
  end

  # What a sprite placed after the count pays over one placed before it, when it is in the same
  # palette as on the last pass: the jump taken (1), the last pass's number and its palette
  # compared (ld a,[nn]; or e; xor [hl]; jr: 10), and this pass's number written (ld a,[nn]; dec a;
  # or e; ld [hl],a; ret: 12), less what the plain way does after its jump (or e; ld l,[hl];
  # ld [hl],a; ret: 9) with ld l,[hl] (2) here too.
  CYCLES_A_COUNTED_SPRITE = 1 + 2 + 10 + 12 - 9

  def test_a_sprite_placed_after_the_count_pays_little_for_it
    early, late = [29, 0].map do |stepper|
      rom = TestGBCPagedSpriteLists.counting(count: 30, stepper: stepper)
            .build_rom(console: :gbc, out: StringIO.new, err: StringIO.new, profile: false)
      result = rom.profile(out: StringIO.new, frames: 100, settle: 10)
      assert_equal 0, result.lists_missed
      (1 - result.idle_share) * 154 * CYCLES_A_LINE
    end

    assert_operator ((early - late) / 29).round, :<=, CYCLES_A_COUNTED_SPRITE
  end

  # The cycles a frame that the game past the limit spends awake over the one under it.
  private def cycles_more_past_the_limit(shown:, hidden:)
    under, past = [23, 24].map do |steps|
      rom = TestGBCPagedSpriteLists.beside_a_big_scene(steps: steps, shown: shown, hidden: hidden)
            .build_rom(console: :gbc, out: StringIO.new, err: StringIO.new, profile: false)
      result = rom.profile(out: StringIO.new, frames: 100, settle: 10)
      assert_equal result.frames, result.passes
      (1 - result.idle_share) * 154 * CYCLES_A_LINE
    end
    past - under
  end

  # A sprite this game hides writes nothing for the lending. Writing its number alone is two
  # instructions of six cycles, so a hidden sprite that costs less than that writes nothing.
  def test_a_hidden_sprite_costs_no_more_for_a_scene_past_the_limit
    per_hidden = (cycles_more_past_the_limit(shown: 4, hidden: 18) - cycles_more_past_the_limit(shown: 4, hidden: 0)) / 18

    assert_operator per_hidden, :<, 6
  end

  # What a shown sprite still pays, for the count the other scene needs: its number written
  # (ld a; ld [nn],a: 6), the page it is asked in worked out (ld a,c; cp; sbc; ld b,a; ld a,[nn];
  # and b; ld b,a: 11), its palette's page compared (ld a,[nn]; cp b; jp z: 9) and its record
  # written (ld hl; ld a,[hld]; bit; jr; or e; ld l,[hl]; ld [hl],a: 14).
  CYCLES_A_SHOWN_SPRITE = 6 + 11 + 9 + 14

  def test_a_shown_sprite_pays_no_more_than_its_own_record
    per_shown = (cycles_more_past_the_limit(shown: 22, hidden: 0) - cycles_more_past_the_limit(shown: 4, hidden: 0)) / 18

    assert_operator per_shown.round, :<=, CYCLES_A_SHOWN_SPRITE
  end
end
