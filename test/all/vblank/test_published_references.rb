# frozen_string_literal: true

require "test_helper"
require "published_comments"
require "author_text_checks"

# The docs site turns a method named in published text into a link, in the forms RDoc reads:
# `Sprite#move`, `Pool.from`, `Builder#sprite` for a verb, and `#move` for a method of the handle
# whose page it is on. A name that links nowhere is a name a reader cannot follow, and a name in
# backticks is code, which is never linked.
class TestPublishedReferences < Minitest::Test
  include DslVerbs
  include AuthorTextChecks
  include PublishedComments

  CHECK_CLASSES = PublishedComments.check_classes

  ANSWER_TABLES = [
    VBlank::Console::Answers::Advance, VBlank::Console::Answers::Color, VBlank::Console::Answers::SNES,
    VBlank::Console::Answers::Genesis, VBlank::Console::Answers::PS1
  ].freeze

  CONSTANT = "[A-Z]\\w*(?:::[A-Z]\\w*)*"
  METHOD_NAME = "(?:[a-z_]\\w*[?!=]?|===?|\\[\\]=?|<=>|<<|>>|[<>]=?|[+\\-*/%])"

  # `#name` with or without a class before it, and `Class.name` or `Class::name`.
  REFERENCE = /(?<![\w#&.:])(?:(#{CONSTANT})?(#)(#{METHOD_NAME})|(#{CONSTANT})(\.|::)([a-z_]\w*[?!]?))/

  CODE_SPAN = /`[^`]*`/

  # A code span that is one method's name and nothing else.
  SPANNED_NAME = /\A#{CONSTANT}##{METHOD_NAME}\z/

  CONSTANT_ALONE = /\A#{CONSTANT}\z/

  # A call of `list` or `pool`, one quoted in a message, or the list a `from:` is given. A game
  # writes an Array for both, and no page of the docs tells of either verb. A sound effect list is
  # neither.
  LIST_OR_POOL_WRITTEN = /(?<![\w.:])(?<!effect )(?:list|pool)[ (]\s*(?::[a-z_<]|\.\.\.)|\bfrom: list\b/

  # `var` as a verb: the word in backticks, or a call of it. A game writes `hp = 10`.
  # `probe.var(:x)` reads a running game, and is another method.
  VAR_WRITTEN = /(?<![\w.:@])var(?=[ (]:|`)/

  def test_nothing_a_game_author_reads_writes_var
    texts = published_texts + example_texts + guide_texts + author_page_texts
    written = texts.flat_map do |where, _, lines|
      lines_on_the_page(lines).grep(VAR_WRITTEN).map { |line| "#{where}): #{line.strip[0, 70]}" }
    end

    assert_empty written, "These write `var`, which a game has no use for. Write plain Ruby instead, " \
                          "as `hp = 10`:\n  #{written.join("\n  ")}"
  end

  def test_no_published_text_writes_list_or_pool
    written = (published_texts + example_texts + guide_texts).flat_map do |where, _, lines|
      lines_on_the_page(lines).grep(LIST_OR_POOL_WRITTEN).map { |line| "#{where}): #{line.strip[0, 70]}" }
    end

    assert_empty written, "These write list or pool, which no page tells of. Write the Array instead:\n  " \
                          "#{written.join("\n  ")}"
  end

  def test_every_method_named_is_one_a_reader_can_follow
    broken = published_texts.flat_map do |where, page, lines|
      unfollowable(page, lines).map { |name| "#{where}): #{name}" }
    end

    assert_empty broken, "These name a method that no page of the docs has. Name a published one, as " \
                         "Sprite#move or Builder#sprite, or say what is meant in words:\n  #{broken.join("\n  ")}"
  end

  def test_no_method_name_is_written_where_it_cannot_link
    in_code = (published_texts + example_texts).flat_map do |where, _, lines|
      names_in_code_spans(lines).map { |name| "#{where}): #{name}" }
    end

    assert_empty in_code, "These are in backticks, so they are not linked. Take the backticks off:\n  #{in_code.join("\n  ")}"
  end

  def test_no_published_comment_shows_the_nodoc_mark
    marked = published_texts.flat_map do |where, _, lines|
      author_lines(lines).map(&:first).grep(/:nodoc:/).map { |line| "#{where}): #{line[0, 70]}" }
    end

    assert_empty marked, "RDoc reads `# :nodoc:` on the `def` line. Anywhere else it is text on the page:\n  " \
                         "#{marked.join("\n  ")}"
  end

  # What the tests above would let through if the reading of a name went wrong.
  def test_each_kind_of_broken_name_is_found
    assert_equal ["Builder#once_for_part"], unfollowable("List", ["Made once (Builder#once_for_part)."])
    assert_equal ["#step_past_pushed"], unfollowable("Pool", ["See #step_past_pushed."])
    assert_equal ["Original::PackCache.default_folder"], unfollowable("Builder", ["(Original::PackCache.default_folder)"])
    assert_equal ["HardwareSprite#move"], unfollowable("Pool", ["As HardwareSprite#move does."])
    assert_equal ["#move"], unfollowable("Pool", ["As #move does."])
    assert_equal ["#move"], unfollowable("VBlank::Builder::Session", ["As #move does."])
    assert_empty unfollowable("VBlank::Builder::Session", ["#building, then #sprite."])
    # Plain Ruby builds into these two verbs, so no page has them.
    assert_equal ["Builder#pool", "Builder#list"], unfollowable("Sprite", ["Builder#pool and Builder#list."])
    assert_equal ["Sprite#move"], names_in_code_spans(["As `Sprite#move` does."])
    assert_empty unfollowable("Sprite", ["#move, Sprite#move_to, Builder#sprite, Array#==, Kernel#rand, Integer#succ."])
    assert_empty unfollowable("Sprite", ["```ruby", "x = Nothing.here", "```", "`Nothing.here`", "--", "Nothing#here", "++"])
  end

  # [where, the page it is on, comment lines] for every comment the docs publish. A verb's, a
  # check's and a console's answer are on the builder's page.
  private def published_texts
    handles = handle_comments.map { |where, lines| [where, where[/\A[\w:]+/], lines] }
    builder = verb_comments + CHECK_CLASSES.map { |klass| check_comment(klass) } + answer_texts
    handles + group_texts + builder.map { |where, lines| [where, "Builder", lines] }
  end

  # The comment of each group of verbs, on the page of the module or class it is written above,
  # by that one's whole name.
  private def group_texts
    PublishedComments::GROUP_FILES.flat_map do |file|
      found = []
      parsed = DslVerbs.parsed_file(file)
      PublishedComments.collect_handle_definitions(parsed, file, parsed.root, [], found)
      # The modules and classes, as PublishedComments has them: not the records made by
      # `Data.define`.
      written_at = DslVerbs.container_comments(file).map { |_, line, _| line }
      found.select { |group| written_at.include?(group.line) }
           .map { |group| ["#{group.name} (#{relative_path(file)}:#{group.line}", group.name, group.comment] }
    end
  end

  private def answer_texts
    ANSWER_TABLES.flat_map do |table|
      plain = [["console answer (#{table.name}::PLAIN", table::PLAIN.lines(chomp: true)]]
      plain + table::ANSWERS.map { |verb, answer| ["console answer (#{table.name} #{verb}", answer.words.lines(chomp: true)] }
    end
  end

  # An example's page shows its comments as they are written.
  private def example_texts
    Dir.glob(VBlank.root.join("examples/**/*.rb").to_s).sort.map do |file|
      lines = File.readlines(file, chomp: true).grep(/\A\s*#/).map { |line| line.sub(/\A\s*# ?/, "") }
      ["example (#{relative_path(file)}", "Builder", lines]
    end
  end

  # The guides a game's author reads, as they are written.
  private def guide_texts
    [VBlank.root.join("PLAIN_RUBY.md").to_s, *Dir.glob(VBlank.root.join("guides/**/*.md").to_s)].map do |file|
      ["guide (#{relative_path(file)}", "Builder", File.readlines(file, chomp: true)]
    end
  end

  # The other pages an author, or an author's AI, reads: each page of the DSL but what it tells
  # under "What plain Ruby builds", the README, and the files `vblank new` writes.
  private def author_page_texts
    files = Dir.glob(VBlank.root.join(".claude/dsl/*.md").to_s) + [VBlank.root.join("README.md").to_s] +
            Dir.glob(VBlank.root.join("lib/vblank/cli/templates/**/*").to_s).select { |path| File.file?(path) }
    files.sort.map do |file|
      text = File.read(file).sub(/^## What plain Ruby builds\n.*?(?=^## |\z)/m, "")
      ["page (#{relative_path(file)}", "Builder", text.lines(chomp: true)]
    end
  end

  # +lines+ without the engineer notes: the text and the code a reader sees.
  private def lines_on_the_page(lines)
    engineer = false
    lines.reject do |line|
      engineer = true if line.match?(ENGINEER_NOTES_START)
      closing = line.match?(ENGINEER_NOTES_END)
      engineer = false if closing
      engineer || closing
    end
  end

  # The author's words of +lines+ as one string: no fenced code and no engineer notes.
  private def prose(lines) = author_lines(lines).map(&:first).join("\n")

  private def names_in_code_spans(lines)
    prose(lines).scan(CODE_SPAN).map { |span| span[1...-1] }.grep(SPANNED_NAME)
  end

  # Each method named in +lines+, on the page of the handle +page+, that no page of the docs has.
  private def unfollowable(page, lines)
    text = prose(lines).gsub(CODE_SPAN, "").gsub(%r{https?://\S+}, "")
    text.scan(REFERENCE).filter_map do |owner, hash, name, dot_owner, dot, dot_name|
      constant = hash ? owner : dot_owner
      method = hash ? name : dot_name
      written = "#{constant}#{hash || dot}#{method}"
      written unless followable?(constant || page, hash || ".", method)
    end
  end

  private def followable?(constant, mark, method)
    published_names.include?("#{constant}#{mark}#{method}") || rubys_own?(constant, mark, method) ||
      (mark == "#" && constant.start_with?("VBlank::") && on_group_page?(constant, method))
  end

  # Is +method+ one that the page of the group +name+ has: a public method of that module or class,
  # not marked `# :nodoc:`, or a verb?
  private def on_group_page?(name, method)
    return true if published_names.include?("Builder##{method}")

    group = Object.const_get(name)
    own = group.public_instance_methods(false).map { |found| [group.instance_method(found), false] } +
          group.singleton_methods(false).map { |found| [group.method(found), true] }
    own.any? do |found, on_class|
      next false unless found.name == method.to_sym

      file, line = found.source_location
      !PublishedComments::UNPUBLISHED.include?(PublishedComments.method_comment(file, found.name, on_class, line))
    end
  end

  # Every "Handle#method", "Handle.method" and "Builder#verb" the docs have a place for, and
  # `VBlank.game`, which a game starts with.
  private def published_names
    @published_names ||= begin
      of_handles = PublishedComments.handles.flat_map do |handle|
        PublishedComments.handle_methods(handle).map { |label, _, _| label[/\A\S+/] }
      end
      (of_handles + published_verbs.map { |verb| "Builder##{verb}" } + ["VBlank.game"]).to_set
    end
  end

  # A method of one of Ruby's own classes, such as Array#== or Kernel#rand: nothing to link.
  private def rubys_own?(constant, mark, method)
    return false unless constant.match?(CONSTANT_ALONE) && Object.const_defined?(constant) && !constant.start_with?("VBlank")

    found = Object.const_get(constant)
    return false unless found.is_a?(Module) && found.name == constant

    mark == "#" ? found.method_defined?(method) || found.private_method_defined?(method) : found.respond_to?(method)
  end
end
