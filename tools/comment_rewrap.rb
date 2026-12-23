# frozen_string_literal: true

require "ripper"

# Rewraps long comment paragraphs to a width (`rake lint:fix` runs it on the files it fixes).
#
#   ruby tools/comment_rewrap.rb FILE...
#
# RuboCop's Layout/LineLength finds a long comment line but cannot fix it. This does, for plain
# prose only. A paragraph is a run of whole-line comments with the same indent, between blank
# comment lines or other code. It is rewrapped only when one of its lines is over the width, and
# only when every line is plain prose. These are left alone, because the tool cannot be sure
# what they mean:
#
# * lists (`-`, `*`, `1.`), tables (`|`), headings (`#`), indented lines (code or a continued
#   list item), `#--` and `#++` markers, magic and tool comments (`frozen_string_literal`,
#   `rubocop:`, `:nodoc:`), a shebang, and a line holding a tab or a run of two spaces (aligned
#   columns)
# * a paragraph that follows a non-prose comment line with no blank line between, since it may
#   continue a list item
# * a paragraph with a backtick span or a link that would break across lines
# * `#` inside strings, heredocs and `=begin` blocks, which Ruby's lexer does not call comments
module CommentRewrap
  DEFAULT_WIDTH = 100

  # Hash character, one space, then a word character that starts prose.
  PROSE_LINE = /\A(?<indent> *)# (?<text>[^\s#\-*|=+>\[]\S*(?: \S+)*)\z/
  LIST_ITEM = /\A\d+[.)] /
  TOOL_COMMENT = /\A(?:frozen_string_literal|encoding|coding|rubocop|typed|warn_indent|shareable_constant_value|-\*-|vim:|:\w+:)/

  module_function

  # Returns `source` with its long prose comment paragraphs rewrapped to `width` columns. Given
  # `only_lines` (a Set of one-based line numbers), only a paragraph with a line in it is rewrapped.
  def rewrap(source, width: DEFAULT_WIDTH, only_lines: nil)
    lines = source.lines(chomp: true)
    comment_lines = whole_line_comment_numbers(source)
    out = []
    index = 0
    while index < lines.length
      unless comment_lines.include?(index)
        out << lines[index]
        index += 1
        next
      end
      run_end = index
      run_end += 1 while comment_lines.include?(run_end + 1) && same_indent?(lines[run_end + 1], lines[index])
      out.concat(rewrap_run(lines[index..run_end], width, index, only_lines))
      index = run_end + 1
    end
    result = out.join("\n")
    source.end_with?("\n") ? "#{result}\n" : result
  end

  # Rewrites each file given, in place, and returns the names of the files that changed.
  # `only_lines` maps a path to the Set of lines to limit it to; others are rewrapped whole.
  def rewrap_files(paths, width: DEFAULT_WIDTH, only_lines: {})
    paths.select do |path|
      before = File.read(path)
      after = rewrap(before, width: width, only_lines: only_lines[path])
      next false if after == before

      File.binwrite(path, after)
      true
    end
  end

  # Zero-based numbers of the lines that hold nothing but a comment, as Ruby's lexer sees them.
  def whole_line_comment_numbers(source)
    numbers = Set.new
    Ripper.lex(source).each do |(line, column), type, token|
      next unless type == :on_comment

      text_before = source.lines[line - 1][0, column]
      numbers << (line - 1) if text_before.strip.empty? && token.start_with?("#")
    end
    numbers
  end

  def same_indent?(line, other)
    line[/\A */] == other[/\A */]
  end

  # One run is rewrapped paragraph by paragraph: blank comment lines (`#`) separate paragraphs.
  def rewrap_run(run, width, first_index, only_lines)
    out = []
    paragraph = []
    numbers = [] # one-based line numbers of the paragraph's lines
    after_prose_boundary = true # the run start counts as one
    flush = lambda do
      touched = only_lines.nil? || numbers.any? { |number| only_lines.include?(number) }
      out.concat(touched ? rewrap_paragraph(paragraph, width, after_prose_boundary) : paragraph)
      paragraph = []
      numbers = []
    end
    run.each_with_index do |line, offset|
      if line.strip == "#"
        flush.call
        out << line
        after_prose_boundary = true
      elsif prose_line?(line)
        paragraph << line
        numbers << first_index + offset + 1
      else
        flush.call
        out << line
        after_prose_boundary = false
      end
    end
    flush.call
    out
  end

  def prose_line?(line)
    match = PROSE_LINE.match(line)
    return false unless match

    text = match[:text]
    !text.match?(LIST_ITEM) && !text.match?(TOOL_COMMENT) && !line.include?("\t") && !text.include?("  ")
  end

  def rewrap_paragraph(paragraph, width, after_prose_boundary)
    return paragraph if paragraph.empty? || !after_prose_boundary
    return paragraph if paragraph.none? { |line| line.length > width }

    indent = paragraph.first[/\A */]
    text = paragraph.map { |line| line.sub(/\A *# /, "") }.join(" ")
    return paragraph if cuts_span?(text)

    # A backtick span stays whole on one line, spaces and all.
    words = text.scan(/\S*`[^`]*`\S*|\S+/)
    return paragraph if words.any? { |word| indent.length + 2 + word.length > width } # a URL or path

    fill(words, indent, width)
  end

  # True where the text holds a backtick or a link that this tool cannot keep whole, so it stays.
  def cuts_span?(text)
    text.count("`").odd? || text.match?(/\[[^\]]*\s[^\]]*\]/)
  end

  def fill(words, indent, width)
    prefix = "#{indent}# ".freeze
    filled = []
    current = prefix.dup
    words.each do |word|
      if current == prefix
        current << word
      elsif current.length + 1 + word.length <= width
        current << " " << word
      else
        filled << current
        current = +"#{prefix}#{word}"
      end
    end
    filled << current
  end

  # The command line: rewraps each file named.
  def run(paths)
    rewrap_files(paths).each { |path| puts "Rewrapped #{path}" }
  end
end

CommentRewrap.run(ARGV) if $PROGRAM_NAME == __FILE__
