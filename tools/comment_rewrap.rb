# frozen_string_literal: true

require "ripper"

# Rewraps long comment lines to a width (the commit hook and `rake lint:fix` run it).
#
#   ruby tools/comment_rewrap.rb FILE...
#
# RuboCop's Layout/LineLength finds a long comment line but cannot fix it. This does, in one of two
# ways, and only comment text moves:
#
# * A paragraph of filled prose is wrapped again whole. Its lines, but for the last and the long
#   ones, run close to the width, none starts a row of its own (`@param`, `label:`, `word -`) and
#   none reads as code.
# * In any other block only the long line itself is broken, what carries over indented two columns
#   under it, which RDoc reads as the same item. Its neighbors are left alone.
#
# A line is left long where neither is safe: indented lines, lists, tables and headings (none of
# which RuboCop refuses), commented-out code, a sample under `call-seq:` or in a fence, magic and
# tool comments, columns (a tab or two spaces together), an unpaired backtick, a link with spaces
# in its text, a word too long for one line, and a line right after one that is not prose, which
# it may continue. `#` inside a string or a heredoc is not a comment to Ruby's lexer.
module CommentRewrap
  DEFAULT_WIDTH = 100
  # Columns a line of filled prose can stop short of the width by, the next word not fitting.
  FILL_SLACK = 16

  # Hash character, one space, then a word that starts prose. `+name+` and `#name` are RDoc's words
  # for code, not a list or a heading.
  PROSE_LINE = /\A(?<indent> *)# (?<text>(?:[+#][^\s+#]|[^\s#\-*|=+>\[])\S*(?: \S+)*)\z/
  LIST_ITEM = /\A\d+[.)] /
  LONE_LINK = %r{\Ahttps?://\S+\z}
  CODE_FENCE = /\A *# *(?:```|~~~)/
  # A line that ends the paragraph before it and starts a new one: blank, or a heading.
  PARAGRAPH_BREAK = /\A *#(?: *| (?:#+|=+) .*)\z/
  # A word that would make a line that starts with it read as a list, table, quote or heading.
  MARKER_WORD = /\A(?:[-*+|>]|#+|=+|\d+[.)])\z/
  LINK_WITH_SPACES = /\[[^\]]*\s[^\]]*\](?:\(|\[)|\{[^}]*\s[^}]*\}\[/
  # A line that starts a row of its own: a tag, a label and a colon (one word, or a name of two or
  # three capitalized words), or a word and a dash.
  ROW_START = /\A(?:@|(?:[^\s:]+|[A-Z][^\s:]*(?: [A-Z][^\s:]*){1,2})::?(?: |\z)|\S+ [-\u2013\u2014](?: |\z))/
  # The end of a sentence, or of a line that introduces rows.
  SENTENCE_END = /[.:;!?][)"'`]*\z/
  CALL_SEQUENCE = /\A *# *:?call-seq:/
  # How commented-out code starts and a sentence does not: a name with its parenthesis, index or
  # method call, an assignment, a Symbol or keyword argument, a command with a text or a number, a
  # definition or a test.
  CODE_START = Regexp.union(
    /\A[@$]?\w+(?:::\w+)*[?!]?(?:\(|\[|\.[a-z_]| (?:\|\||&&|[-+*\/<>])?= | :[a-z_]|,? \w+: | \{)/,
    /\A[a-z_]\w*[?!]? (?:["']|-?\d)/,
    /\A(?:def|class|module) \S/,
    /\A(?:if|unless|while|until) .*(?:==|!=|<=|>=)/,
    /\Arequire(?:_relative)? ["']/,
  )
  # A line that ends by opening a block.
  BLOCK_OPENER = /(?: do(?: \|[^|]*\|)?| \{)\z/
  # A run of characters and whole backtick spans, which no line break may cut.
  WORD = /(?:`[^`]*`|[^\s`])+/
  TOOL_COMMENT = /\A(?:frozen_string_literal|encoding|coding|rubocop|typed|warn_indent|shareable_constant_value|-\*-|vim:|:[\w-]+:)/

  module_function

  # Returns `source` with its long prose comment paragraphs rewrapped to `width` columns. Given
  # `only_lines` (a Set of one-based line numbers), only a paragraph with a line in it is rewrapped.
  def rewrap(source, width: DEFAULT_WIDTH, only_lines: nil)
    return source unless source.valid_encoding?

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
      before = File.read(path, encoding: Encoding::UTF_8)
      after = rewrap(before, width: width, only_lines: only_lines[path])
      next false if after == before

      File.binwrite(path, after)
      true
    end
  end

  # Zero-based numbers of the lines that hold nothing but a comment, as Ruby's lexer sees them.
  def whole_line_comment_numbers(source)
    numbers = Set.new
    lines = source.lines
    Ripper.lex(source).each do |(line, column), type, token|
      next unless type == :on_comment

      text_before = lines[line - 1].byteslice(0, column)
      numbers << (line - 1) if text_before.strip.empty? && token.start_with?("#")
    end
    numbers
  end

  def same_indent?(line, other)
    line[/\A */] == other[/\A */]
  end

  # One run is rewrapped paragraph by paragraph: PARAGRAPH_BREAK lines, fenced code and the sample
  # under `call-seq:` separate them.
  def rewrap_run(run, width, first_index, only_lines)
    out = []
    paragraph = []
    numbers = [] # one-based line numbers of the paragraph's lines
    after_prose_boundary = true # the run start counts as one
    fenced = false
    sample = false
    flush = lambda do
      out.concat(rewrap_paragraph(paragraph, numbers, width: width, only_lines: only_lines,
                                                      after_prose_boundary: after_prose_boundary))
      paragraph = []
      numbers = []
    end
    run.each_with_index do |line, offset|
      fence = CODE_FENCE.match?(line)
      fenced = !fenced if fence
      sample = false if line.strip == "#"
      if !fence && !fenced && !sample && prose_line?(line)
        paragraph << line
        numbers << first_index + offset + 1
      else
        flush.call
        out << line
        # A closing fence ends its block, and prose can start right after it.
        after_prose_boundary = fence ? !fenced : !fenced && PARAGRAPH_BREAK.match?(line)
      end
      sample = true if CALL_SEQUENCE.match?(line)
    end
    flush.call
    out
  end

  def prose_line?(line)
    match = PROSE_LINE.match(line.rstrip)
    return false unless match

    text = match[:text]
    ![LIST_ITEM, LONE_LINK, TOOL_COMMENT].any? { |pattern| text.match?(pattern) } &&
      !line.include?("\t") && !text.include?("  ")
  end

  # A paragraph's lines, its long ones mended: the whole of it wrapped again where it is filled
  # prose, and otherwise each long line broken by itself. `only_lines` picks the lines that count.
  def rewrap_paragraph(paragraph, numbers, width:, only_lines:, after_prose_boundary:)
    wanted = numbers.map { |number| only_lines.nil? || only_lines.include?(number) }
    long = paragraph.map { |line| line.rstrip.length > width }
    return paragraph unless after_prose_boundary && wanted.any? && long.any?

    whole = filled_prose?(paragraph, width) && wrap_whole(paragraph, width)
    return whole if whole

    paragraph.each_with_index.flat_map { |line, at| wanted[at] && long[at] ? break_line(line, width) : line }
  end

  def filled_prose?(paragraph, width)
    texts = paragraph.map { |line| comment_text(line) }
    return false if rows?(texts) || texts.any? { |text| code?(text) }

    paragraph.zip(texts).each_cons(2).all? do |(line, _), (_, following)|
      line.length > width || line.rstrip.length + 1 + following[WORD].to_s.length > width - FILL_SLACK
    end
  end

  # Does a line of the paragraph start a row of its own? A sentence can carry over a line and put
  # a word and its colon first on the next, so one such line alone is prose where the line before
  # it ends inside a sentence.
  def rows?(texts)
    starts = texts.each_index.select { |at| ROW_START.match?(texts[at]) }
    return starts.any? unless starts.one? && starts.first.positive? && !texts[starts.first].start_with?("@")

    SENTENCE_END.match?(texts[starts.first - 1])
  end

  def comment_text(line) = line.sub(/\A *# /, "").rstrip

  # Commented-out code, or close enough to it that a break would spoil it.
  def code?(text)
    return true if BLOCK_OPENER.match?(text)
    return false unless CODE_START.match?(text)

    require "prism"
    Prism.parse(text).success?
  end

  # The paragraph filled again, or nil where a word of it cannot be kept whole.
  def wrap_whole(paragraph, width)
    indent = paragraph.first[/\A */]
    words = breakable_words(paragraph.map { |line| comment_text(line) }.join(" "), indent.length + 2, width)
    words && fill(words, first: "#{indent}# ", rest: "#{indent}# ", width: width)
  end

  # One long line as several, or the line itself where it cannot safely be broken.
  def break_line(line, width)
    indent = line[/\A */]
    text = comment_text(line)
    words = !code?(text) && breakable_words(text, indent.length + 4, width)
    words ? fill(words, first: "#{indent}# ", rest: "#{indent}#   ", width: width) : line
  end

  # The words `text` can break between, or nil where one cannot be kept whole or fit after `taken`
  # columns.
  def breakable_words(text, taken, width)
    return if cuts_span?(text)

    words = unbreakable_words(text)
    words unless words.any? { |word| taken + word.length > width } # a URL or path
  end

  # The words a paragraph can break between. A backtick span stays whole, spaces and all, and a list
  # mark written in prose (a dash, say) stays with the word before it, so it cannot start a line.
  def unbreakable_words(text)
    text.scan(WORD).each_with_object([]) do |word, words|
      if MARKER_WORD.match?(word) && !words.empty?
        words[-1] = "#{words.last} #{word}"
      else
        words << word
      end
    end
  end

  # True where the text holds a backtick or a link that this tool cannot keep whole, so it stays.
  def cuts_span?(text)
    text.count("`").odd? || text.gsub(/`[^`]*`/, "`code`").match?(LINK_WITH_SPACES)
  end

  def fill(words, first:, rest:, width:)
    filled = []
    current = first.dup
    empty = true
    words.each do |word|
      if empty
        current << word
      elsif current.length + 1 + word.length <= width
        current << " " << word
      else
        filled << current
        current = +"#{rest}#{word}"
      end
      empty = false
    end
    filled << current
  end

  # The command line: rewraps each file named.
  def run(paths)
    rewrap_files(paths).each { |path| puts "Rewrapped #{path}" }
  end
end

CommentRewrap.run(ARGV) if $PROGRAM_NAME == __FILE__
