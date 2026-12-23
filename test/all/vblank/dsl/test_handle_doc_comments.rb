# frozen_string_literal: true

require "test_helper"
require "published_comments"
require "author_text_checks"

# The handles a game holds (a Value, a Sprite, a Pool, what each verb hands back) are published on
# the website as pages of their own, generated from their doc comments with RDoc. Each class comment
# is that page, its first line the title; each public method's comment is the method's entry. Both
# open with text for a game author, and notes for VBlank's engineers go between `#--` and `#++`,
# which RDoc leaves out.
#
# Every class, module and `Data.define` constant in lib/vblank/dsl is a handle unless its line
# carries RDoc's `# :nodoc:`, which leaves it, and everything inside it, off the website. A public
# method is held to the same rule: one that exists only for the library to call is marked `# :nodoc:`
# on its `def` line.
class TestHandleDocComments < Minitest::Test
  include DslVerbs
  include AuthorTextChecks
  include PublishedComments

  HANDLES = PublishedComments.handles

  # The longest a page title reads well in the website's sidebar.
  TITLE_LENGTH_LIMIT = 60

  def test_handles_are_found
    names = HANDLES.map(&:name)

    %w[VBlank::DSL::Value VBlank::DSL::Sprite VBlank::DSL::ArrayOfThings VBlank::DSL::Thing].each do |name|
      assert_includes names, name
    end
  end

  # A method is read from the file that writes it. One the check cannot trace to lib/vblank/dsl is
  # left off without a word, so each is named here. The only ones allowed are those Ruby makes
  # itself, such as a `Data.define` member, which have no line of source.
  def test_no_handle_method_is_dropped_without_a_name
    dropped = HANDLES.flat_map { |handle| PublishedComments.untraced_methods(handle) }

    assert_empty dropped, <<~MSG
      The doc comment check cannot find where these methods are written, so it does not read them:
        #{dropped.join("\n  ")}
    MSG
  end

  def test_a_method_the_compiler_wraps_is_still_read
    read = methods_read("VBlank::DSL::Sprite")

    assert_includes read, "Sprite#move_to"
    assert_includes methods_read("VBlank::DSL::Background"), "Background#set_tile"
  end

  # A game writes Arrays, and plain Ruby builds lists and pools from them, so neither has a page.
  # What an Array of Structs answers that is VBlank's own has pages, with those words only.
  def test_an_array_of_structs_has_pages_of_its_own_words_and_lists_and_pools_have_none
    names = HANDLES.map(&:name)

    %w[VBlank::DSL::List VBlank::DSL::Pool VBlank::DSL::Pool::Instance VBlank::DSL::FieldRef].each do |hidden|
      refute_includes names, hidden
    end
    assert_equal %w[ArrayOfThings#blocked_by ArrayOfThings#put_in_layer], methods_read("VBlank::DSL::ArrayOfThings")
    assert_includes methods_read("VBlank::DSL::Thing"), "Thing#move"
    refute_includes methods_read("VBlank::DSL::Thing"), "Thing#remove"
  end

  def test_a_background_page_has_its_cell_blocks
    read = methods_read("VBlank::DSL::Background")

    %w[Background#fill_tiles Background#fill_cells Background#restore_cells].each { |method| assert_includes read, method }
    refute_includes HANDLES.map(&:name), "VBlank::DSL::BackgroundCellBlocks"
  end

  # A module with a page keeps its methods there, and a module that only changes how one of them
  # answers adds nothing.
  def test_a_shared_modules_methods_stay_on_its_own_page
    assert_includes methods_read("VBlank::DSL::Bounds"), "Bounds#overlaps?"
    refute_includes methods_read("VBlank::DSL::Sprite"), "Sprite#overlaps?"
  end

  # `sprite` hands back one of two classes, by the screen, and an author never chooses one, so
  # they are one page.
  def test_a_sprite_is_one_page
    names = HANDLES.map(&:name)

    assert_includes names, "VBlank::DSL::Sprite"
    refute_includes names, "VBlank::DSL::HardwareSprite"
    refute_includes names, "VBlank::DSL::SpriteHandle"
  end

  SPRITE_CLASSES = [VBlank::DSL::Sprite, VBlank::DSL::HardwareSprite].freeze

  def test_the_sprite_page_lists_every_method_of_both_classes_once
    entries = PublishedComments.handle_methods(sprite_handle)
    names = entries.map { |label, _, _| label[/\A\S+/].delete_prefix("Sprite#") }

    assert_equal names.uniq, names, "a method is listed twice"
    refute_includes names, "method_missing", "what answers a typo is no method of a game's"
    SPRITE_CLASSES.each do |klass|
      published = PublishedComments.published_method_names(klass.name)
      assert_empty published - names.map(&:to_sym), "#{klass} has methods the Sprite page lacks"
    end
    %w[move face hide x angle angle= blocked_by can_move? scale= draw_with put_in_layer turn].each do |name|
      assert_includes names, name
    end
  end

  def test_no_entry_of_the_sprite_page_only_refuses
    refusing = PublishedComments.handle_methods(sprite_handle).select do |_, comment, _|
      comment.first.to_s.strip.start_with?("Refused")
    end

    assert_empty refusing.map(&:first)
  end

  def test_each_entry_comes_with_a_method_its_owner_has
    entries = HANDLES.flat_map { |handle| PublishedComments.handle_methods(handle) }

    entries.each do |label, _, method|
      assert_includes [Method, UnboundMethod], method.class, label
      owner = method.owner
      assert owner.method_defined?(method.name) || owner.singleton_class.method_defined?(method.name), label
      assert_equal method.name.to_s, label[/\A\S+/].split(/[#.]/, 2).last
    end
  end

  # One copy of the text: two classes documenting a method of one name apart would drift, and
  # the page would show one of them alone.
  def test_a_method_both_sprite_classes_have_is_documented_once
    written = PublishedComments.documented_methods(sprite_handle).group_by { |label, _, _| label[/\A\S+/] }
    twice = written.select { |_, found| found.map { |_, _, method| method.source_location }.uniq.size > 1 }

    assert_empty twice.keys
  end

  private def sprite_handle = HANDLES.find { |found| found.name == "VBlank::DSL::Sprite" }

  # The library calls these; no game does.
  def test_the_librarys_own_methods_are_not_published
    read = HANDLES.flat_map { |handle| methods_read(handle.name) }

    %w[Sprite.refuse_unplain_place! Condition.library_game_verb FieldRef#write_value FieldRef#write_increase
       FieldRef#write_decrease].each { |method| refute_includes read, method }
  end

  private def methods_read(handle_name)
    handle = HANDLES.find { |found| found.name == handle_name }
    return [] unless handle

    PublishedComments.handle_methods(handle).map { |where, _, _| where[/\A\S+/] }
  end

  def test_every_handle_has_a_page_for_a_game_author
    missing = HANDLES.reject { |handle| author_text?(handle.comment) }
                     .map { |handle| "#{handle.name} (#{relative_path(handle.file)}:#{handle.line})" }

    assert_empty missing, <<~MSG
      These handles have no class comment written for a game author. Write one above the `class`:
      a title on the first line, then what a game does with it. If a game never holds one, mark the
      `class` line `# :nodoc:`.
        #{missing.join("\n  ")}
    MSG
  end

  def test_every_handle_page_opens_with_a_title
    untitled = HANDLES.select { |handle| author_text?(handle.comment) }.filter_map do |handle|
      title = handle.comment.first.to_s.strip
      next if title.length <= TITLE_LENGTH_LIMIT && !title.end_with?(".") && handle.comment[1].to_s.strip.empty?

      "#{handle.name} (#{relative_path(handle.file)}:#{handle.line}): #{title[0, 60]}"
    end

    assert_empty untitled, <<~MSG
      These handle pages do not open with a title. Make the first line a short name with no full
      stop (Sprites the console draws, not a sentence), then a blank comment line.
        #{untitled.join("\n  ")}
    MSG
  end

  def test_every_public_handle_method_has_text_for_a_game_author
    missing = HANDLES.flat_map do |handle|
      PublishedComments.handle_methods(handle).filter_map do |where, comment, _|
        next "#{where}): not written with `def`, so it has no comment to read" if comment.nil?
        next "#{where}): no doc comment" if comment.empty?

        "#{where}): no text for the author before `#--`" unless author_text?(comment)
      end
    end

    assert_empty missing, <<~MSG
      These public handle methods have no doc comment written for a game author. Write one above the
      `def`: what it does, in plain words, its options as a list and an example. If only the library
      calls it, mark its `def` line `# :nodoc:`.
        #{missing.join("\n  ")}
    MSG
  end

  def test_no_handle_paragraph_opens_in_capitals
    shouted = handle_comments.flat_map { |where, lines| shouting_paragraphs(where, lines) }

    assert_empty shouted, <<~MSG
      These paragraphs of handle text open with words in capitals. Make a lead-in to several
      paragraphs a `###` subheading, a lead-in to one paragraph its plain first sentence, or move
      the paragraph behind `#--`.
        #{shouted.join("\n  ")}
    MSG
  end

  def test_no_handle_paragraph_opens_with_an_ellipsis
    fragments = handle_comments.flat_map { |where, lines| fragment_paragraphs(where, lines) }

    assert_empty fragments, "These paragraphs of handle text open with an ellipsis. Write the sentence whole:\n  " \
                            "#{fragments.join("\n  ")}"
  end

  def test_no_handle_line_is_a_heading_above_the_third_level
    headings = handle_comments.flat_map { |where, lines| big_heading_lines(where, lines) }

    assert_empty headings, <<~MSG
      These lines of handle text render as a first- or second-level heading. Fence an example in
      ```ruby so its comments stay code, and write a heading as ### or lower.
        #{headings.join("\n  ")}
    MSG
  end

  private def author_text?(comment)
    comment.take_while { |line| !line.match?(ENGINEER_NOTES_START) }.any? { |line| !line.strip.empty? }
  end
end
