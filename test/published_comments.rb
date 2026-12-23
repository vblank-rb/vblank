# frozen_string_literal: true

require "dsl_verbs"

# The comments the website publishes, found where a build finds what they describe: each verb's doc
# comment, the comment on each group of verbs, and each check's class comment. Each comes as
# ["Name (file:line", comment lines], the label a failing test prints.
#
# `include PublishedComments` beside `include DslVerbs` in a test of doc comments.
module PublishedComments
  # Every check a build can run: every class in Guardrails::Checks (the always-on ones, the build
  # checks run after lowering, and those the builder or a backend runs itself) and every check an
  # effect pack brings.
  def self.check_classes
    checks = VBlank::IR::Guardrails::Checks
    in_module = checks.constants.map { |name| checks.const_get(name) }
                      .select { |value| value.is_a?(Class) && value.method_defined?(:detect) }
    from_packs = VBlank::Effects::DEFAULT_PACKS.flat_map { |pack| pack.respond_to?(:checks) ? Array(pack.checks) : [] }
    (in_module + (VBlank::IR::Guardrails.default_checks + from_packs).map(&:class)).uniq.sort_by(&:name)
  end

  # The files whose class and module comments introduce a group of verbs.
  GROUP_FILES = Ractor.make_shareable(
    (Dir.glob(VBlank.root.join("lib/vblank/builder/*.rb").to_s) + [VBlank.root.join("lib/vblank/builder.rb").to_s] +
     Dir.glob(VBlank.root.join("lib/vblank/effects/packs/*.rb").to_s)).sort
  )

  # The class comment of +klass+, empty when it has none.
  private def check_comment(klass)
    file, line = Object.const_source_location(klass.name)
    found = DslVerbs.container_comments(file).find { |_, at, _| at == line }
    ["#{klass.name.split('::').last} (#{relative_path(file)}:#{line}", found ? found.last : []]
  end

  private def verb_comments
    dsl_verb_definitions.filter_map do |verb, definition|
      ["#{verb} (#{relative_path(definition.file)}", definition.comment] if definition
    end
  end

  private def group_comments
    GROUP_FILES.flat_map do |file|
      DslVerbs.container_comments(file).map { |name, line, lines| ["#{name} (#{relative_path(file)}:#{line}", lines] }
    end
  end

  # The files whose classes are the handles a game holds: what a verb hands back, and what those
  # are made of.
  HANDLE_FILES = Ractor.make_shareable(Dir.glob(VBlank.root.join("lib/vblank/dsl/*.rb").to_s).sort)

  # One class, module or `Data.define` constant written in a handle file: its whole name, where it
  # is written, the comment above it and whether its line carries `# :nodoc:`.
  HandleDefinition = Data.define(:name, :file, :line, :comment, :nodoc)

  # A handle: a class or module in lib/vblank/dsl that RDoc publishes, so not marked `# :nodoc:`
  # and not inside something that is. One written in several places (reopened, or a `Data.define`
  # given methods by a `class` below it) is one handle, its page the first comment found.
  #
  # +classes+ are the names whose methods the page lists: the handle itself, then any it stands for
  # (ONE_PAGE).
  Handle = Data.define(:name, :file, :line, :comment, :classes)

  UNPUBLISHED = %i[nodoc alias].freeze # What #method_comment finds for a method with no entry

  # Classes a game meets as one thing, so they have one page: the page's handle => the other classes
  # whose methods are on it. `sprite` hands back either of these, by the screen it is drawn on, and
  # a game never chooses. The page's text is the first one's, and the others have no page.
  ONE_PAGE = Ractor.make_shareable({ "VBlank::DSL::Sprite" => ["VBlank::DSL::HardwareSprite"] })

  # Pages for what game code calls on something that has no class of its own to document: an Array
  # of Structs drawn as sprites, and one thing in it. The build answers each word from a method of
  # the pool it makes, so each page takes those methods, and only those, from the pool's classes,
  # which have no page of their own. page => { class => names }. A game that writes each of these
  # is played by test/all/vblank/dsl/test_array_of_things.rb.
  WORDS_OF = Ractor.make_shareable(
    {
      "VBlank::DSL::ArrayOfThings" => { "VBlank::DSL::Pool" => %i[blocked_by put_in_layer] },
      "VBlank::DSL::Thing" => { "VBlank::DSL::Pool::Instance" =>
        %i[draw_with face move can_move? clamp_to_screen left top right bottom] },
    }
  )

  # Every handle, by name.
  def self.handles
    Ractor.current[:published_comments_handles] ||= parsed_handles
  end

  def self.parsed_handles
    definitions = HANDLE_FILES.flat_map { |file| handle_definitions(file) }
    hidden = definitions.select(&:nodoc).map(&:name)
    shown = definitions.reject { |found| hidden.any? { |name| found.name == name || found.name.start_with?("#{name}::") } }
    merged = ONE_PAGE.values.flatten
    shown.group_by(&:name).except(*merged).map do |name, places|
      page = places.find { |place| !place.comment.empty? } || places.first
      Handle.new(name: name, file: page.file, line: page.line, comment: page.comment,
                 classes: [name, *ONE_PAGE.fetch(name, [])])
    end.sort_by(&:name)
  end

  # The classes, modules and `Data.define` constants written in +file+, inside VBlank::DSL.
  def self.handle_definitions(file)
    parsed = DslVerbs.parsed_file(file)
    found = []
    collect_handle_definitions(parsed, file, parsed.root, [], found)
    found.select { |definition| definition.name.start_with?("VBlank::DSL::") }
  end

  def self.collect_handle_definitions(parsed, file, node, nesting, found)
    name = handle_name(node)
    if name
      full = (nesting + [name]).join("::")
      found << HandleDefinition.new(name: full, file: file, line: node.location.start_line,
                                    comment: DslVerbs.comment_above(parsed, node), nodoc: line_nodoc?(parsed, node))
      nesting += [name] unless node.is_a?(Prism::ConstantWriteNode)
    end
    node.compact_child_nodes.each { |child| collect_handle_definitions(parsed, file, child, nesting, found) }
  end

  # The name a `class`, a `module` or a `Name = Data.define(...)` gives, or nil for any other node.
  def self.handle_name(node)
    case node
    when Prism::ClassNode, Prism::ModuleNode then node.constant_path.slice
    when Prism::ConstantWriteNode then node.name.to_s if data_define?(node.value)
    end
  end

  def self.data_define?(node)
    node.is_a?(Prism::CallNode) && node.name == :define && node.receiver.is_a?(Prism::ConstantReadNode) &&
      node.receiver.name == :Data
  end

  # Whether the first line of +node+ (its `class` or `def` line) carries RDoc's `# :nodoc:`.
  def self.line_nodoc?(parsed, node)
    parsed.comments.any? do |comment|
      comment.location.start_line == node.location.start_line && comment.slice.match?(/\A#\s*:nodoc:/)
    end
  end

  # The methods the page of +handle+ publishes, as [label, comment lines, method], one for each
  # name: the public methods a game can call on its classes, their own and those of a module they
  # include that has no page of its own (#unpaged_modules), written with `def` (or `def self.`),
  # or by `attr_reader` and its siblings, and not marked `# :nodoc:`. The method is the Method or
  # UnboundMethod as written in lib/vblank/dsl, whose owner is the class or module that has it,
  # so the docs need not look it up on a class. A method with no `def` to carry a comment (made by
  # `define_method`) comes with nil for its comment, so a test can say so. The docs' export calls
  # this for each of #handles.
  def self.handle_methods(handle)
    documented_methods(handle).uniq { |label, _, _| label[/\A\S+/] }.sort_by(&:first)
  end

  # #handle_methods, with one entry for each class that has the method, so a test can see two
  # classes documenting one name apart.
  def self.documented_methods(handle)
    methods_on_page(handle).flat_map do |methods|
      methods.filter_map do |name, method, on_class|
        method = written_in_dsl(method)
        next unless method

        file, near_line = method.source_location
        found = method_comment(file, name, on_class, near_line)
        next if UNPUBLISHED.include?(found)

        label = "#{handle.name.delete_prefix('VBlank::DSL::')}#{on_class ? '.' : '#'}#{name}"
        ["#{label} (#{file.delete_prefix("#{VBlank.root}/")}:#{near_line}", found, method]
      end
    end
  end

  # The public methods the page of +handle+ lists, one list for each class they come from: those of
  # its own classes, and the ones WORDS_OF takes from a class with no page.
  def self.methods_on_page(handle)
    own = handle.classes.map { |class_name| public_methods_of(class_name) }
    lent = WORDS_OF.fetch(handle.name, {}).map do |class_name, names|
      public_methods_of(class_name).select { |name, _, _| names.include?(name) }
    end
    own + lent
  end

  # The names of the methods of the class named +class_name+ that are published, each to be found
  # on its handle's page: all public ones but those marked `# :nodoc:` and aliases.
  def self.published_method_names(class_name)
    public_methods_of(class_name).filter_map do |name, method, on_class|
      method = written_in_dsl(method)
      next unless method

      file, near_line = method.source_location
      name unless UNPUBLISHED.include?(method_comment(file, name, on_class, near_line))
    end
  end

  # The public methods of +handle+ that have a line of source and none in lib/vblank/dsl, by name:
  # the ones #handle_methods cannot read. A method Ruby makes itself has no source and is no
  # comment's business.
  def self.untraced_methods(handle)
    handle.classes.flat_map do |class_name|
      public_methods_of(class_name).filter_map do |name, method, on_class|
        next if method.source_location.nil? || written_in_dsl(method)

        "#{class_name.delete_prefix('VBlank::DSL::')}#{on_class ? '.' : '#'}#{name}"
      end
    end.sort
  end

  # [name, method, whether it is on the class itself] for each public method of the class or module
  # named +class_name+.
  def self.public_methods_of(class_name)
    klass = Object.const_get(class_name)
    instance = klass.public_instance_methods(false).map { |name| [name, klass.instance_method(name), false] }
    singleton = klass.singleton_methods(false).map { |name| [name, klass.method(name), true] }
    instance + singleton + methods_from_unpaged_modules(klass, instance.map(&:first))
  end

  # [name, method, false] for each public method +klass+ gets from a module with no page, leaving
  # out +own+ names and those a module with a page already publishes.
  def self.methods_from_unpaged_modules(klass, own)
    paged = handles.map(&:name).to_set
    published, unpaged = klass.included_modules.select { |mod| mod.name&.start_with?("VBlank::DSL::") }
                              .partition { |mod| paged.include?(mod.name) }
    taken = own.to_set | published.flat_map { |mod| mod.public_instance_methods(false) }
    unpaged.flat_map { |mod| mod.public_instance_methods(false).reject { |name| taken.include?(name) }.map { |name| [name, mod.instance_method(name), false] } }
  end

  # +method+, or the nearest method it stands over, as written in lib/vblank/dsl; nil where none is.
  # The compiler puts wrappers in front of a handle's methods (RubyCompiler::SetupHandles), and Ruby
  # names the wrapper's file for them.
  def self.written_in_dsl(method)
    folder = VBlank.root.join("lib/vblank/dsl/").to_s
    method = method.super_method while method && !method.source_location&.first&.start_with?(folder)
    method
  end

  # The comment lines above the method +name+ in +file+, :nodoc: where it is marked, or nil where
  # no `def` or `attr_*` line writes it.
  def self.method_comment(file, name, on_class, near_line)
    parsed = DslVerbs.parsed_file(file)
    directed = DslVerbs.comment_with_method_directive(parsed, name)
    return directed.last if directed

    # A module's method made with `module_function` is written as a plain `def`.
    candidates = method_nodes(parsed, on_class).select { |candidate| writes_method?(candidate, name) }
    candidates = method_nodes(parsed, false).select { |candidate| writes_method?(candidate, name) } if candidates.empty? && on_class
    node = candidates.min_by { |candidate| (candidate.location.start_line - near_line).abs }
    # RDoc publishes an `alias` as the method it names, so the comment to read is that one's.
    return :alias if !node && alias_written?(parsed.root, name)
    return nil unless node
    return :nodoc if node.is_a?(Prism::DefNode) ? DslVerbs.nodoc_marked?(parsed, node) : line_nodoc?(parsed, node)

    DslVerbs.comment_above(parsed, node)
  end

  ATTRIBUTE_CALLS = %i[attr_reader attr_accessor attr_writer].freeze

  # The `def` nodes (on the class itself when +on_class+) and `attr_*` calls in +parsed+.
  def self.method_nodes(parsed, on_class)
    cache = (Ractor.current[:published_comments_method_nodes] ||= {})
    cache[[parsed.root.object_id, on_class]] ||= begin
      found = []
      collect_method_nodes(parsed.root, on_class, found)
      found
    end
  end

  def self.collect_method_nodes(node, on_class, found)
    case node
    when Prism::DefNode
      found << node if node.receiver.is_a?(Prism::SelfNode) == on_class
    when Prism::CallNode
      found << node if !on_class && node.receiver.nil? && ATTRIBUTE_CALLS.include?(node.name)
    end
    node.compact_child_nodes.each { |child| collect_method_nodes(child, on_class, found) }
  end

  def self.alias_written?(node, name)
    return true if node.is_a?(Prism::AliasMethodNode) && node.new_name.slice.delete_prefix(":").to_sym == name

    node.compact_child_nodes.any? { |child| alias_written?(child, name) }
  end

  def self.writes_method?(node, name)
    return node.name == name if node.is_a?(Prism::DefNode)

    attribute = name.to_s.delete_suffix("=").to_sym
    Array(node.arguments&.arguments).any? { |argument| argument.is_a?(Prism::SymbolNode) && argument.unescaped.to_sym == attribute }
  end

  # Each handle's page and each of its methods, as [label, comment lines], for the checks every
  # published comment is held to. A method with no comment to read is left out here.
  private def handle_comments
    PublishedComments.handles.flat_map do |handle|
      page = ["#{handle.name.delete_prefix('VBlank::DSL::')} (#{relative_path(handle.file)}:#{handle.line}", handle.comment]
      methods = PublishedComments.handle_methods(handle).filter_map { |label, comment, _| [label, comment] if comment }
      [page] + methods
    end
  end

  private def relative_path(file) = file.delete_prefix("#{VBlank.root}/")
end
