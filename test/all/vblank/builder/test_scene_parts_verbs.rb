# frozen_string_literal: true

require "test_helper"
require "dsl_verbs"
require "ruby_answers"

# What a scene class's `initialize` can do: every verb a game can write is on one of the two lists here, and is called in an `initialize`. A
# new verb goes on one: where a scene's `initialize` cannot use it and it records no statement to be refused by, it asks
# SceneParts#refuse_verb_in_scene_setup! first.
#
# The `var` lines in this file stay: the table tries each verb, `var` among them.
class TestScenePartsVerbs < Minitest::Test
  include DslVerbs
  include RubyAnswers

  MAP = "##"

  # A scene whose `initialize` runs the lines it is given, as the scene's own.
  class VerbsScene < VBlank::Scene
    def initialize(lines) = @result = instance_exec(&lines)

    def update = nil
  end

  # Blocks the verbs below are given, made by methods, since a constant's block is shared between Ractors.
  def self.tune = proc { tempo 120; voice(:lead) { note :C4, :quarter } }
  def self.room
    proc do
      face point(-1.0, 1.0, 2.0), point(1.0, 1.0, 2.0), point(1.0, -1.0, 2.0), point(-1.0, -1.0, 2.0),
           picture: :block, on_picture: [[0, 0], [8, 0], [8, 8], [0, 8]]
    end
  end

  # The two operators of an AdLib voice, made by a method since a constant's hashes are shared between Ractors.
  def self.adlib_voice
    { modulator: { character: 0x21, level: 0x3f, attack: 0xf0, sustain: 0x0f, wave: 0 },
      carrier: { character: 0x21, level: 0, attack: 0xf0, sustain: 0x0f, wave: 0 } }
  end

  def self.score
    score = VBlank::Audio::Score
    score.new(tempo: 120, length: 96, parts: [score::Part.new(plays: :noise, notes: [score::Note.new(at: 0, key: :C4)])])
  end

  # A verb that declares, or is known while building, or sets how something starts.
  # A method, since a constant's blocks are shared between Ractors and no test's game code.
  def self.allowed = {
    adlib_effect: -> { enable_sound; adlib_effect :ping, ticks_per_second: 140, block: 4, pitches: [0x41, 0x44, 0], instrument: TestScenePartsVerbs.adlib_voice },
    adlib_song: -> { enable_sound; adlib_song :tune, ticks_per_second: 700, writes: [[0x20, 0x21, 0], [0xb0, 0x32, 700]] },
    background: -> { background :hills, tiles: :set, map: MAP },
    built_for?: -> { built_for?(:gba) },
    change_picture: -> { place(:room, pictures: %i[block inked], &TestScenePartsVerbs.room); change_picture :room, slot: 0, to: :inked },
    feature?: -> { feature?(:bat) },
    legacy_sound: -> { legacy_sound },
    max_players: -> { max_players },
    place: -> { place(:room, &TestScenePartsVerbs.room) },
    redraw_on_change: -> { redraw_on_change(:panel) { wait_vblank } },
    repeat: -> { trail = list(:trail, capacity: 4); repeat(3) { |at| trail.push at } },
    shading: -> { shading :lit, colors: %i[red blue], levels: [[0, 1], [1, 1]] },
    song: -> { song(:tune, &TestScenePartsVerbs.tune) },
    songs: -> { enable_sound; songs :music, { tune: TestScenePartsVerbs.score } },
    sound_driver: -> { sound_driver },
    sound_effects: -> { enable_sound; sound_effects :blips, { blip: TestScenePartsVerbs.score } },
    table_groups: -> { table :near, [1, 2]; table :far, [3, 4]; table_groups :areas, { 0 => [:near], 1 => [:far] } },
    tile_pictures: -> { tile_pictures :flows, tiles: { "#" => %i[inked inked_too] }, colors: :ink },
    viewer: -> { viewer :eye, at: [0, 0, 0] },
    box: -> { box(0, 0, 8, 8) },
    built_for_computer?: -> { built_for_computer? },
    canvas: -> { canvas :paper, width: 16, height: 16, colors: :ink },
    # A test left over above the loop is refused, so this one is dropped.
    chance: -> { var(:lucky, 0); chance(50).discard! },
    clock: -> { clock },
    color: -> { color(:red) },
    color_walk: -> { color_walk :ink, from: :black },
    colors: -> { colors :more, %i[transparent blue] },
    colors_in_use: -> { colors_in_use [:others] },
    colors_name_of: -> { colors_name_of :inked },
    console: -> { console.list_colors },
    define_sound: -> { define_sound :ping, frequency: 440 },
    draw_in_order: -> { draw_in_order sprite(:block, at: [0, 0]), sprite(:inked, at: [8, 0]) },
    draw_number: -> { draw_number 7, 8, 8, :white, digits: 2 },
    draw_text: -> { draw_text "GO", 8, 8, :white },
    each_pass: -> { each_pass {} },
    enable_sound: -> { enable_sound },
    font: -> { font(:small) { glyph "A", "#" } },
    frames_since_power_on: -> { frames_since_power_on },
    func: -> { func(:other_helper) {} },
    grid: -> { grid :cells, cols: 2, rows: 2, cell: 8, over: :blue },
    image: -> { image(:star, "#" => :yellow) { "########\n" * 8 } },
    instrument: -> { instrument :horn, pcm: "\x00" * 64, rate: 8192 },
    layer: -> { layer(:front) { sprite :block, at: [0, 0] } },
    list: -> { list :trail, capacity: 4 },
    mark: -> { mark over: sprite(:block, at: [0, 0]), with: :inked },
    mirror: -> { mirror :block },
    music_volume: -> { music_volume },
    part: -> { part(:kept) { var :kept, 0 } },
    picture_groups: -> { picture_groups :rooms, { 0 => [:block], 1 => [:inked] } },
    players_connected: -> { players_connected },
    pool: -> { pool(:spark, x: 0, y: 0, capacity: 2).spawn(x: 4) },
    rand: -> { rand(1..6) },
    random_numbers: -> { random_numbers },
    randomize: -> { randomize },
    recolor: -> { recolor :ink, :pale },
    rgb: -> { rgb(1, 2, 3) },
    rgb8: -> { rgb8(8, 16, 24) },
    roll: -> { var(:die, 0); roll(:die, 1..6) },
    sample: -> { sample :bang, pcm: "\x00" * 64, rate: 8192 },
    save_var: -> { save_var :best, 0 },
    # In a scene class's `initialize` a bare `srand` is Ruby's own: the builder's refusal is for
    # code the game file writes, which the setup trace stops (test_stand_ins.rb).
    srand: -> { srand(5) },
    screen: -> { screen :tiled },
    screen_height: -> { screen_height },
    screen_width: -> { screen_width },
    seed: -> { seed 7 },
    setting: -> { setting(:floor, 1) },
    sprite: -> { sprite :block, at: [0, 0] },
    sprite_tiles: -> { sprite_tiles :loaded, count: 4, colors: :ink },
    status_bar: -> { status_bar :bar, tiles: :set, map: MAP, top: 120 },
    text_height: -> { text_height },
    text_width: -> { text_width("GO") },
    tiles: -> { tiles :more_tiles, "#" => :block },
    upside_down: -> { upside_down :block },
    var: -> { var :score, 0 },
  }

  # A verb that draws, plays, waits or has code that runs each frame, or is the whole game's.
  def self.refused = {
    fade_level: -> { fade_level },
    fade_music_in: -> { fade_music_in },
    fade_music_out: -> { fade_music_out },
    hold_music: -> { hold_music },
    iris_shut?: -> { iris_shut? },
    menu: -> { menu(:choice, at: [0, 0]) { |m| m.item("GO") { nil } } },
    noise: -> { enable_sound; noise :hit },
    pixelate_size: -> { pixelate_size },
    play_song: -> { enable_sound; song(:tune, &TestScenePartsVerbs.tune); play_song :tune },
    pulse: -> { pulse sprite(:block, at: [0, 0]), to: 1.5 },
    release_music: -> { release_music },
    screen_spot: -> { screen_spot place(:room, &TestScenePartsVerbs.room) && :room, 0, seen_by: viewer(:eye, at: [0, 0, 0]) },
    sound_driver_clock: -> { sound_driver interrupts_per_second: 4096 / 68r; sound_driver_clock :timer },
    stop_wave: -> { enable_sound; stop_wave },
    wave: -> { enable_sound; wave :sine, :C4 },
    draw_place: -> { screen :bitmap, tear_free: true; place(:room, &TestScenePartsVerbs.room); draw_place :room, seen_by: viewer(:eye, at: [0, 0, 0]) },
    after: -> { after(60) { var :a, 0 } },
    beep: -> { enable_sound; beep :hit },
    blit: -> { blit :block, 0, 0 },
    border: -> { border },
    call: -> { call :helper },
    camera: -> { camera 8, 8 },
    camera_follows: -> { camera_follows sprite(:block, at: [0, 0]), across: background(:ground, tiles: :set, map: MAP) },
    clear_screen: -> { clear_screen :blue },
    computer_gamepad: -> { computer_gamepad a: :west },
    computer_keys: -> { computer_keys a: :d },
    data_pack: -> { data_pack(from: nil) },
    draw_column_at: -> { draw_column_at :block, slice: 0, x: 0, top: 0, height: 8 },
    draw_rect_at: -> { draw_rect_at 0, 0, 8, 8, :red },
    drawing_for_local_player: -> { drawing_for_local_player { |_me| nil } },
    debug_halt: -> { debug_halt },
    dump_func: -> { dump_func :helper },
    entry: -> { entry { nop } },
    every: -> { every(30) { var :a, 0 } },
    fade: -> { fade :black, 50 },
    fade_in: -> { fade_in },
    fade_out: -> { fade_out },
    fill_rect: -> { fill_rect 0, 0, 8, 8, :red },
    flash_screen: -> { flash_screen },
    game_loop: -> { game_loop {} },
    halt: -> { halt },
    held: -> { held(:a) },
    hide_sprites: -> { hide_sprites },
    inside: -> { inside(0, 0, 8, 8) { sprite :block, at: [0, 0] } },
    iris_in: -> { iris_in },
    iris_out: -> { iris_out at: [8, 8] },
    layers: -> { layers :one, :two },
    once_a_frame: -> { once_a_frame {} },
    pixel: -> { pixel 0, 0, :red },
    pixelate: -> { pixelate 4 },
    pixelate_in: -> { pixelate_in frames: 8 },
    pixelate_out: -> { pixelate_out frames: 8 },
    pressed: -> { pressed(:a) },
    pulled: -> { pulled(:a) },
    rumble: -> { rumble frames: 4 },
    save_data: -> { save_data(:slot) {} },
    save_list: -> { save_list },
    saves_keep_everything: -> { saves_keep_everything },
    scene: -> { scene(:inner) {} },
    shake_screen: -> { shake_screen },
    shell_screen: -> { shell_screen {} },
    spotlight: -> { spotlight at: [8, 8], radius: 8 },
    start_over: -> { start_over :play },
    stop_music: -> { stop_music },
    timer: -> { timer :clock, per_second: 4 },
    tint: -> { tint :red, 50 },
    uses: -> { uses Module.new },
    wait_vblank: -> { wait_vblank },
    hold_frame: -> { hold_frame }
  }

  # What a refusal says: the scene setup's own words, or, for a verb whose block the compiler cannot build, the compiler's.
  SETUP_WORDS = /`initialize` runs one time, while the game is built.*To fix this, put the line/m
  OWN_WORDS = { menu: /A block given to `menu` cannot run on the console yet/ }.freeze

  def test_every_verb_is_on_one_list
    known = self.class.allowed.keys + self.class.refused.keys

    assert_empty (dsl_verbs - known).sort, "say in allowed or refused what each does in a scene class's initialize"
    assert_empty self.class.allowed.keys & self.class.refused.keys
  end

  allowed.each_key do |verb|
    define_method(:"test_#{verb.to_s.delete('?')}_can_be_used") { in_an_initialize(&self.class.allowed.fetch(verb)) }
  end

  refused.each_key do |verb|
    define_method(:"test_#{verb.to_s.delete('?')}_is_refused") do
      error = assert_raises(StandardError) { in_an_initialize(&self.class.refused.fetch(verb)) }
      assert_match(OWN_WORDS.fetch(verb, SETUP_WORDS), error.message)
    end
  end

  private def in_an_initialize(&use)
    VBlank.game("VERBS", consoles: %i[gba], players: 2, features: { bat: [] }) do
      screen :tiled
      layers :back, :front
      colors :ink, %i[transparent red]
      colors :pale, %i[transparent white]
      colors :others, %i[transparent green]
      image(:block, "#" => :red) { "########\n" * 8 }
      image(:inked, colors: :ink, "#" => :red) { "########\n" * 8 }
      image(:inked_too, colors: :ink, "#" => :red) { "########\n" * 8 }
      tiles :set, "#" => :block
      func(:helper) {}
      sprite :inked, at: [100, 100], draw_with: :ink
      sprite :inked_too, at: [120, 100], draw_with: :others
      holder = scene TestScenePartsVerbs::VerbsScene, use
      game_loop { holder.update }
    end.program
  end
end
