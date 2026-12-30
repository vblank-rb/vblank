# frozen_string_literal: true

require "test_helper"
require "prism"

# Ruby takes a test the game works out for true, so a verb that takes any value as true does the
# same whatever the game found. Each option of a verb that wants true or false refuses such a
# test, or takes it and asks it as the game plays. The options are found in the code, so a new
# one fails here until it is in one of the two lists.
class TestTrueOrFalseOptions < Minitest::Test
  TUNE = VBlank::Audio::Score.new(plays_once: true,
                                  parts: [VBlank::Audio::Score::Part.new(notes: [VBlank::Audio::Score::Note.new(at: 0, key: :A5)])])

  # Each option that refuses a test, with a line that hands it one.
  REFUSING = {
    "Builder::Canvases#canvas fast" => ->(b, on) { b.canvas :pad, width: 8, height: 8, colors: [:black, :red], fast: on },
    "Builder::ColorLists#color_walk hold" => lambda do |b, on|
      b.colors :sky, [:red, :blue]
      b.color_walk :sky, toward: :black, hold: on
    end,
    "Builder::DrawOrder#draw_in_order take_turns" => ->(b, on) { b.draw_in_order(take_turns: on) },
    "Builder::Drawing#screen tear_free" => ->(b, on) { b.screen :bitmap, tear_free: on },
    "Builder::Drawing#screen allow_crowded_rows" => ->(b, on) { b.screen :tiled, allow_crowded_rows: on },
    "Builder::Drawing#pixelate sprites" => ->(b, on) { b.pixelate 4, sprites: on },
    "Builder::Drawing#pixelate status_bar" => ->(b, on) { b.pixelate 4, status_bar: on },
    "Builder::Layers#layer subtract" => ->(b, on) { b.layer(:front, subtract: on) { nil } },
    "Builder::Music#play_song now" => lambda do |b, on|
      b.song(:tune) { note :C4, :quarter }
      b.play_song :tune, now: on
    end,
    "Builder::Places#draw_place both_sides" => ->(b, on) { b.draw_place :room, seen_by: nil, both_sides: on },
    "Builder::Places#draw_place fog" => ->(b, on) { b.draw_place :room, seen_by: nil, fog: on },
    "Builder::Places#draw_place lit" => ->(b, on) { b.draw_place :room, seen_by: nil, lit: on },
    "Builder::Places#draw_place sorted" => ->(b, on) { b.draw_place :room, seen_by: nil, sorted: on },
    "Builder::SaveData#save_data fast" => ->(b, on) { b.save_data :file, fast: on },
    "Builder::Scenes#func fast" => ->(b, on) { b.func(:work, fast: on) { nil } },
    "Builder::Scenes#func on_chip" => ->(b, on) { b.func(:work, on_chip: on) { nil } },
    "Builder::Scenes#scene fast" => ->(b, on) { b.scene(:play, fast: on) { nil } },
    "Builder::Scenes#scene loads_first" => ->(b, on) { b.scene(:play, loads_first: on) { nil } },
    "Builder::DataPacks#data_pack cache" => ->(b, on) { b.data_pack from: nil, cache: on },
    "Builder#table signed" => ->(b, on) { b.table :nums, [1, 2], signed: on },
    "DSL::Place#box lit" => ->(b, on) { b.place(:room) { box size: 1, color: :red, lit: on } },
    "DSL::Place#disc lit" => ->(b, on) { b.place(:room) { disc radius: 1, height: 1, color: :red, lit: on } },
    "DSL::Place#ball lit" => ->(b, on) { b.place(:room) { ball radius: 1, color: :red, lit: on } },
    "DSL::PackSlots#numbers signed" => lambda do |_b, on|
      VBlank::DSL::PackSlots.new(platform: :gba).numbers :speeds, count: 1, width: :byte, signed: on
    end,
    "DSL::Pool#each newest_first" => ->(b, on) { b.pool(:things, capacity: 2, x: 0).each(newest_first: on) { nil } },
    "DSL::Pool#each reach_pushed" => ->(b, on) { b.pool(:things, capacity: 2, x: 0).each(reach_pushed: on) { nil } },
    "Builder::Sound#noise metallic" => lambda do |b, on|
      b.noise metallic: on
    end,
    "Builder::Sprites#sprite in_front" => ->(b, on) { b.sprite :dot, at: [0, 0], in_front: on },
    "Builder::Sprites#sprite fixed" => ->(b, on) { b.sprite :dot, at: [0, 0], fixed: on },
    "Builder::Text#draw_number leading_zeros" => ->(b, on) { b.draw_number 7, 0, 0, :white, digits: 2, leading_zeros: on },
    "Builder::TilePictures#tile_pictures fast" => ->(b, on) { b.tile_pictures :bits, tiles: [], fast: on },
    "Builder::Tiled#background alone" => ->(b, on) { b.background :room, tiles: :wall, alone: on },
    "Builder::Tiled#background held" => ->(b, on) { b.background :room, tiles: :wall, held: on },
    "Builder::Tiled#background cells_in_front" => ->(b, on) { b.background :room, tiles: :wall, cells_in_front: on },
    "Builder::Tiled#background first_color_solid" => ->(b, on) { b.background :room, tiles: :wall, first_color_solid: on },
    "DSL::Sample#play loop" => lambda do |b, on|
      b.sample(:blip, rate: 8192, pcm: [0, 10, 20, 10] * 8).play loop: on
    end,
    "DSL::SongList#play now" => lambda do |b, on|
      b.songs(:music, [TUNE]).play 0, now: on
    end,
    "DSL::SoundEffectList#play now" => lambda do |b, on|
      b.sound_effects(:sfx, [TUNE]).play 0, now: on
    end,
    "DSL::Canvas#changed now" => ->(b, on) { b.canvas(:pad, width: 8, height: 8, colors: [:black, :red]).changed now: on },
    "DSL::TileRun#changed now" => ->(b, on) { b.canvas(:pad, width: 8, height: 8, colors: [:black, :red]).changed now: on },
    "DSL::StatusBar#covers_sprites= covers" => lambda do |b, on|
      b.screen :tiled
      b.status_bar(:hud, tiles: :wall, map: ["#"], top: 152).covers_sprites = on
    end,
    "Effects::Packs::ScreenFade#fade_out by_channel" => ->(b, on) { b.fade_out :black, by_channel: on },
    "Effects::Packs::ScreenFade#fade_in by_channel" => ->(b, on) { b.fade_in :black, by_channel: on },
    "Effects::Packs::ScreenFade#flash_screen by_channel" => ->(b, on) { b.flash_screen :red, by_channel: on },
    "Effects::Packs::ScreenPixelate#pixelate_out sprites" => ->(b, on) { b.pixelate_out sprites: on },
    "Effects::Packs::ScreenPixelate#pixelate_out status_bar" => ->(b, on) { b.pixelate_out status_bar: on },
  }.freeze

  # Each option that takes a test and asks it as the game plays, as its own tests hold.
  ASKING = [
    "DSL::Background#set_tile now",
    "DSL::Background#set_cell now",
    "DSL::StatusBar#set_tile now",
    "Effects::Packs::Menus::Items#item enabled",
  ].freeze

  # One method of the library: where it is, its parameters, its comment and its body.
  Verb = Data.define(:owner, :name, :parameters, :comment, :body)

  def test_each_option_that_wants_true_or_false_is_listed
    assert_equal [], options_in_the_code - REFUSING.keys - ASKING, "give each a refusal of a game's test, and list it here"
    assert_equal [], (REFUSING.keys + ASKING) - options_in_the_code, "listed here, and no longer in the code"
  end

  def test_each_option_refuses_a_test_the_game_works_out
    taken = REFUSING.reject do |_option, line|
      builder = VBlank::Builder.new(options: VBlank::Cartridge::Options.new(console: :gba))
      builder.image :dot, width: 8, height: 8, data: [:white] * 64
      builder.tiles :wall, "#" => :dot
      line.call(builder, builder.var(:n, 0) > 3)
      false
    rescue ArgumentError => e
      e.message.include?("true or false")
    end

    assert_equal [], taken.keys, "each took a test the game works out, or refused it in other words"
  end

  # The ways a comment or a signature can show an option takes true or false, so that one worded
  # any of them is found and must be listed.
  def test_an_option_is_found_however_it_is_worded
    source = <<~RUBY
      # * `quiet:` - whether the sound is left off.
      # * `big:` - give `true` for the large one.
      # * `far:` - for the distant one, give `false`.
      # * `plain:` - `true` or `false`.
      # * `name` - what to play.
      def play(name, looped = false, quiet: nil, big: nil, far: nil, plain: nil, speed: nil) = nil
    RUBY
    verb = verbs_in(source).first

    assert_equal %w[big far looped plain quiet], flag_names(verb).sort
    assert_includes option_names(verb, []), "looped"
  end

  private

  # "Owner#method option" for each option of a public verb that takes true or false: one whose
  # value is true or false where the line leaves it out, or that is named as such an option is.
  def options_in_the_code
    flags = flag_operands
    library_verbs.flat_map do |verb|
      next [] unless public_verb?(verb)

      option_names(verb, flags).map { |name| "#{verb.owner}##{verb.name} #{name}" }
    end.uniq
  end

  # Each option or argument of +verb+ that takes true or false: a keyword, an argument that may be
  # left off, and the one a setter takes. +flags+ are the program's true or false operands.
  def option_names(verb, flags)
    names = verb.parameters.keywords.map(&:name) + verb.parameters.optionals.map(&:name)
    names += arguments(verb) if verb.name.end_with?("=")
    shown = flag_names(verb)
    names.map(&:to_s).select { |name| flags.map(&:to_s).include?(name) || shown.include?(name) }
  end

  # The names of the program's true or false operands (`now:`, `metallic:`), which an option of
  # the same name hands on.
  def flag_operands
    VBlank::IR::Nodes.constants.filter_map { |name| VBlank::IR::Nodes.const_get(name) }
                     .grep(Class).select { |node| node.respond_to?(:tags) }
                     .flat_map { |node| node.tags.select { |_, tag| tag == :flag }.keys }
  end

  # What a comment's line about an option says where it takes true or false.
  TRUE_OR_FALSE_WORDING = /\A(for [^,\n]*, )?`(true|false)`|\Awhether\b|\b(give|pass) `(true|false)`/i

  # The options and arguments of +verb+ that its own code shows take true or false.
  def flag_names(verb)
    defaults = (verb.parameters.keywords + verb.parameters.optionals).filter_map do |each|
      each.name if each.respond_to?(:value) && (each.value.is_a?(Prism::TrueNode) || each.value.is_a?(Prism::FalseNode))
    end
    named = verb.parameters.keywords.map(&:name) + verb.parameters.optionals.map(&:name) + arguments(verb)
    checked = named.select { |name| verb.body.match?(/\[true, false(, nil)?\]\.include\?\(#{name}\)/) }
    written = named.select do |name|
      verb.comment.match?(/`#{name}: (true|false)`/) ||
        verb.comment.scan(/`#{name}:?` - (.*)/).any? { |line, _| line.match?(TRUE_OR_FALSE_WORDING) }
    end
    (defaults | checked | written).map(&:to_s)
  end

  def arguments(verb) = verb.parameters.requireds.grep(Prism::RequiredParameterNode).map(&:name)

  # Is +verb+ one a game calls: public, documented, and on the builder or on a thing a verb gave?
  def public_verb?(verb)
    owner = verb.owner.split("::").reduce(VBlank) { |scope, part| scope.const_get(part) }
    return false if verb.comment.include?(":nodoc:") || !owner.method_defined?(verb.name)

    VBlank::RubyCompiler::Calls::VERB_MODULES.include?(owner) || verb.owner.start_with?("DSL::", "Effects::")
  end

  def library_verbs
    files = %w[builder.rb builder/**/*.rb dsl/**/*.rb effects/**/*.rb]
    files.flat_map { |pattern| Dir[VBlank.root.join("lib/vblank", pattern).to_s] }.flat_map { |file| verbs_of(file) }
  end

  def verbs_of(file) = verbs_in(File.read(file))

  def verbs_in(source)
    lines = source.lines
    found = []
    each_method(Prism.parse(source).value, []) do |node, scopes|
      next if node.receiver || !node.parameters

      above = lines[0...node.location.start_line - 1].reverse.take_while { |line| line.strip.start_with?("#") }
      comment = [*above.reverse, lines[node.location.start_line - 1]].join
      owner = scopes.join("::").delete_prefix("VBlank::")
      found << Verb.new(owner: owner, name: node.name.to_s, parameters: node.parameters, comment: comment,
                        body: node.body&.slice.to_s)
    end
    found
  end

  def each_method(node, scopes, &block)
    return block.call(node, scopes) if node.is_a?(Prism::DefNode)

    scopes += [node.constant_path.slice] if node.is_a?(Prism::ClassNode) || node.is_a?(Prism::ModuleNode)
    node.compact_child_nodes.each { |child| each_method(child, scopes, &block) }
  end
end
