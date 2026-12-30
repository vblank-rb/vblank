# frozen_string_literal: true

require "json"
require "open3"
require "set"
require "stringio"

# The mechanical style checks: what the pre-commit hook enforces on the files being committed,
# what `rake lint:fix` mends, and what `rake lint` counts over the whole tree.
#
#   ruby tools/lint.rb check FILE...   # the hook: exits 1 and names the offenses in the staged
#                                      # text; a long comment line or parameter list counts only
#                                      # where the commit adds or changes it
#   ruby tools/lint.rb mend FILE...    # the hook: mends the long comment lines the staged diff adds,
#                                      # then whitespace; the hook stages the files
#   ruby tools/lint.rb fix [FILE...]   # no files: the changed lines of the files changed against main
#   ruby tools/lint.rb report          # offense counts per cop, whole tree
#
# The cops are each enabled in .rubocop.yml with the reason. `fix` runs RuboCop's safe autocorrect
# (-a, never -A) and then tools/comment_rewrap.rb for long comment lines. Only `mend` and `fix`
# rewrite a file, and neither changes code beyond its whitespace.
module Lint
  # Layout cops whose autocorrect changes only whitespace and newlines.
  MECHANICAL_COPS = %w[
    Layout/TrailingWhitespace
    Layout/TrailingEmptyLines
    Layout/LeadingEmptyLines
    Layout/EmptyLines
    Layout/EmptyLinesAroundClassBody
    Layout/EmptyLinesAroundModuleBody
    Layout/EmptyLinesAroundMethodBody
    Layout/EmptyLinesAroundBlockBody
    Layout/EndOfLine
    Layout/IndentationStyle
    Layout/IndentationWidth
    Layout/IndentationConsistency
    Layout/DefEndAlignment
    Layout/EndAlignment
    Layout/ElseAlignment
    Layout/LineLength
  ].freeze

  # Mistakes Ruby says nothing of: a method defined twice, which RuboCop's own cop finds, and a test
  # that minitest never runs, being private (tools/rubocop/non_public_test.rb).
  MISTAKE_COPS = %w[Lint/DuplicateMethods VBlank/NonPublicTest].freeze

  # The project's own cops (tools/rubocop/), which the hook has always run on committed files.
  PROJECT_COPS = %w[
    VBlank/ReachAround
    VBlank/NextInsteadOfWrapping
    VBlank/FlagsWrittenAsNumbers
  ].freeze

  # A method's positional arguments, which keywords replace past this many (Max in .rubocop.yml).
  PARAMETER_LIST_COPS = %w[Metrics/ParameterLists].freeze
  MAX_POSITIONAL_PARAMETERS = 3

  # The longest comment line (Layout/LineLength's Max in .rubocop.yml).
  MAX_COMMENT_LENGTH = 100

  # Methods that take more positional arguments on purpose, by file. This is the one place to exempt
  # a method by name, with its reason: a verb that an author calls by position, or a method run so
  # often (for every pixel or row) that the cost of keywords tells. Whole directories of such code
  # are under the cop's Exclude in .rubocop.yml.
  POSITIONAL_METHODS = {
    # Verbs an author calls by position: a rectangle, a place, or a block of cells.
    "lib/vblank/builder/drawing.rb" => %w[fill_rect draw_rect_at inside],
    "lib/vblank/builder/collision.rb" => %w[box],
    "lib/vblank/builder/text.rb" => %w[draw_text draw_number],
    "lib/vblank/dsl/canvas.rb" => %w[fill_rect draw_text draw_number],
    "lib/vblank/dsl/background_cell_blocks.rb" => %w[fill_tiles fill_cells restore_cells],
    "lib/vblank/dsl/background.rb" => %w[show_only_inside],
    # The interpreter runs this for every pixel of a background that it draws.
    "lib/vblank/ir/backends/reference.rb" => %w[background_pixel],
  }.freeze

  # The names of the Ruby files the hook and `fix` look at, wherever they are. The same as the
  # pattern in .githooks/pre-commit.
  CHECKED_FILE = %r{(?:\.(?:rb|rake|gemspec)|(?:\A|/)(?:Rakefile|Gemfile)|\Abin/vblank)\z}

  module_function

  # The root of the checkout, which every command runs from.
  def root
    File.expand_path("..", __dir__)
  end

  # Runs the cops over `files` and prints the offenses. With a `commit` (a StagedCommit), it reads
  # the staged text, and a long comment line or a long parameter list counts only where the commit
  # adds or changes it: an old one is not the commit's to mend. Every other cop, and every cop
  # without a commit, is checked over the whole file. Returns true when nothing is left.
  def check(files, added_lines: nil, commit: nil, out: $stdout)
    return true if files.empty?

    added_lines ||= commit&.added_lines
    offenses = rubocop_reports(files, commit ? commit.texts_unlike_disk(files) : {}).flat_map do |file|
      path = file.fetch("path")
      lists, others = file.fetch("offenses").partition { |each| PARAMETER_LIST_COPS.include?(each.fetch("cop_name")) }
      others.select! { |offense| counts?(path, offense, added_lines) }
      others += counted_parameter_lists(path, lists, added_lines: added_lines, commit: commit)
      others.map { |offense| [path, offense] }
    end
    offenses.each do |path, offense|
      location = offense.fetch("location")
      out.puts "#{path}:#{location.fetch("line")}:#{location.fetch("column")}: #{offense.fetch("cop_name")}: " \
               "#{offense.fetch("message")}"
    end
    offenses.empty?
  end

  # RuboCop's report on each file: on disk, but for those in `staged_texts`, whose staged text is
  # handed to it instead.
  def rubocop_reports(files, staged_texts)
    cops = (MECHANICAL_COPS + MISTAKE_COPS + PROJECT_COPS + PARAMETER_LIST_COPS).join(",")
    command = ["bundle", "exec", "rubocop", "--only", cops, "--force-exclusion", "--format", "json"]
    on_disk = files - staged_texts.keys
    runs = staged_texts.map { |path, text| [["--stdin", path], text] }
    runs.unshift([on_disk, nil]) unless on_disk.empty?
    runs.flat_map do |arguments, text|
      json, = Open3.capture2(*command, *arguments, chdir: root, stdin_data: text.to_s)
      JSON.parse(json).fetch("files")
    end
  end

  # A long comment line counts only where the commit adds it; any other offense counts anywhere.
  def counts?(path, offense, added_lines)
    return true if added_lines.nil? || offense.fetch("cop_name") != "Layout/LineLength"

    added_lines.fetch(path, Set.new).include?(offense.fetch("location").fetch("line"))
  end

  # RuboCop's offenses on parameter lists, down to the methods that take too many positional
  # arguments, are not exempt, and (with `added_lines`) whose list the commit adds or changes.
  def counted_parameter_lists(path, offenses, added_lines:, commit:)
    return [] if offenses.empty?

    lists = parameter_lists(commit&.text(path) || File.read(File.expand_path(path, root), encoding: Encoding::UTF_8))
    offenses.filter_map do |offense|
      location = offense.fetch("location")
      # A block's list, and RuboCop's second offense for optional parameters, begin where no
      # method's list does.
      list = lists.find do |each|
        each.line == location.fetch("start_line") && each.column == location.fetch("start_column")
      end
      next unless list && too_many_positional?(path, list)

      if added_lines
        lines = location.fetch("start_line")..location.fetch("last_line")
        next unless lines.any? { |line| added_lines.fetch(path, Set.new).include?(line) }
        next if commit && !commit.gained_signatures.include?(list.signature)
      end
      offense.merge("message" => parameter_list_message(list))
    end
  end

  def parameter_lists(source)
    require_relative "parameter_lists"
    ParameterLists.in_source(source)
  end

  def too_many_positional?(path, list)
    list.positional_count > MAX_POSITIONAL_PARAMETERS && !list.data_initialize &&
      !POSITIONAL_METHODS.fetch(path, []).include?(list.method_name)
  end

  def parameter_list_message(list)
    "`#{list.method_name}` takes #{list.positional_count} positional arguments, and " \
      "#{MAX_POSITIONAL_PARAMETERS} is the most. Keep the first arguments, and pass what comes after " \
      "them as keywords. For a verb that a game author calls by position, add it to " \
      "POSITIONAL_METHODS in tools/lint.rb."
  end

  # What the commit being made holds, read from git's index (which GIT_INDEX_FILE names, inside a
  # hook) and from HEAD.
  class StagedCommit
    def added_lines = @added_lines ||= Lint.staged_added_lines

    # The staged text of each of `files` that the disk no longer holds, read for the check in place
    # of the file: what is on disk is not what is being committed.
    def texts_unlike_disk(files)
      unlike = Lint.git_names("diff", "--name-only", "--", *files)
      @texts = unlike.zip(Lint.blob_texts(unlike.map { |path| ":#{path}" })).to_h.compact
    end

    # The staged text of a file the check read from the index, and nil for one it read from disk.
    def text(path) = @texts&.fetch(path, nil)

    # The signatures that the commit's files, taken together, hold more of than before it. So a
    # method moved unchanged from one file to another is not new, nor is a list that only gained a
    # comment.
    def gained_signatures
      @gained_signatures ||= begin
        files = Lint.git_names("diff", "--cached", "--name-only", "--no-renames").grep(CHECKED_FILE)
        before, after = ["HEAD:", ":"].map do |from|
          texts = Lint.blob_texts(files.map { |file| "#{from}#{file}" }).compact
          texts.flat_map { |text| Lint.parameter_lists(text).map(&:signature) }.tally
        end
        after.filter_map { |signature, count| signature if count > before.fetch(signature, 0) }.to_set
      end
    end
  end

  # The file names a git command prints, none quoted.
  def git_names(*arguments)
    out, = Open3.capture2("git", arguments.first, "-z", *arguments.drop(1), chdir: root)
    out.force_encoding(Encoding::UTF_8).split("\0")
  end

  # The text of each git object named (`HEAD:path`, or `:path` in the index), nil for a missing one.
  def blob_texts(names)
    return [] if names.empty?

    out, = Open3.capture2("git", "cat-file", "--batch", chdir: root, binmode: true,
                                                        stdin_data: names.map { |name| "#{name}\n" }.join)
    reader = StringIO.new(out)
    names.map do
      header = reader.gets
      next if header.end_with?(" missing\n")

      text = reader.read(Integer(header.split.last))
      reader.read(1) # the line end after it
      text.force_encoding(Encoding::UTF_8)
    end
  end

  # Lines the staged diff adds or changes, by file name.
  def staged_added_lines
    added_lines_of("--cached", "--find-renames", "--diff-filter=ACMR")
  end

  def added_lines_of(*arguments)
    diff, = Open3.capture2("git", "-c", "core.quotePath=false", "diff", "-U0", "--src-prefix=a/", "--dst-prefix=b/",
                           *arguments, chdir: root)
    parse_added_lines(diff)
  end

  # Lines the working tree adds or changes against main, by file name; a file git does not track
  # yet is all added.
  def added_lines_against_main(files)
    lines = added_lines_of("--diff-filter=ACM", "main", "--", *files)
    files.each do |file|
      next if lines.key?(file)

      lines[file] = (1..File.foreach(File.join(root, file)).count).to_set
    end
    lines
  end

  # Reads a `git diff -U0` into the new-side line numbers of each file's hunks.
  def parse_added_lines(diff)
    lines = {}
    current = nil
    # A diff holds the files' own bytes, which need not be text in any encoding.
    diff.dup.force_encoding(Encoding::UTF_8).scrub.each_line do |line|
      if line.start_with?("+++ ")
        # Git ends a name that holds a space with a tab.
        name = line.chomp.delete_prefix("+++ ").delete_suffix("\t")
        current = name == "/dev/null" ? nil : lines[name.delete_prefix("b/")] = Set.new
      elsif current && (hunk = line.match(/\A@@ -\S+ \+(\d+)(?:,(\d+))? @@/))
        start = hunk[1].to_i
        count = hunk[2] ? hunk[2].to_i : 1
        current.merge(start...(start + count))
      end
    end
    lines
  end

  # What the hook mends, in staged files that have no unstaged changes: the long comment lines the
  # commit adds, then whitespace. Must mend the comments first, while the staged diff's line numbers
  # are still the file's. The hook stages the files afterwards.
  def mend(files)
    rewrap_added_comments(files)
    mend_whitespace(files)
  end

  # Mends each long comment line the staged diff adds (CommentRewrap). An old long comment is left
  # as it is.
  def rewrap_added_comments(files)
    long = files.to_h do |file|
      lines = File.foreach(File.expand_path(file, root), chomp: true, encoding: Encoding::UTF_8).with_index(1)
      [file, lines.filter_map { |line, number| number if line.length > MAX_COMMENT_LENGTH }]
    end
    long.reject! { |_, numbers| numbers.empty? }
    return if long.empty?

    added = staged_added_lines
    wanted = long.to_h { |file, numbers| [File.expand_path(file, root), added.fetch(file, Set.new) & numbers] }
    wanted.reject! { |_, numbers| numbers.empty? }
    rewrap_comments(wanted.keys, only_lines: wanted)
  end

  def rewrap_comments(paths, only_lines:)
    require_relative "comment_rewrap"
    CommentRewrap.rewrap_files(paths, only_lines: only_lines).each do |path|
      puts "Rewrapped #{path.delete_prefix("#{root}/")}"
    end
  end

  # Autocorrects `files` with the whitespace cops alone (never a long comment line, which takes
  # CommentRewrap).
  def mend_whitespace(files)
    return if files.empty?

    cops = (MECHANICAL_COPS - ["Layout/LineLength"]).join(",")
    with_line_feeds_restored(files) do
      system("bundle", "exec", "rubocop", "-a", "--only", cops, "--force-exclusion", "--format", "quiet", *files,
             chdir: root)
    end
  end

  # RuboCop writes a file it corrects in text mode, so on Windows its lines then end with CR LF,
  # which Layout/EndOfLine refuses. Each file rewritten in the block gets its line feeds back.
  def with_line_feeds_restored(files)
    before = files.map { |file| File.expand_path(file, root) }.to_h { |path| [path, File.binread(path)] }
    yield
    before.each do |path, old|
      new = File.binread(path)
      File.binwrite(path, new.gsub("\r\n", "\n")) unless new == old
    end
  end

  # With no files named, only the comment paragraphs on lines changed against main are rewrapped,
  # which is what the hook checks. Naming files mends them whole.
  def fix(files)
    named = !files.empty?
    files = changed_files unless named
    if files.empty?
      puts "No Ruby files changed against main."
      return
    end

    with_line_feeds_restored(files) do
      system("bundle", "exec", "rubocop", "-a", "--only", MECHANICAL_COPS.join(","), "--force-exclusion",
             "--format", "quiet", *files, chdir: root)
    end
    only_lines = named ? {} : added_lines_against_main(files).transform_keys { |file| File.expand_path(file, root) }
    rewrap_comments(files.map { |file| File.expand_path(file, root) }, only_lines: only_lines)
    puts "Checked #{files.length} file#{"s" unless files.length == 1}. Run the commit again."
  end

  def report
    out, = Open3.capture2("bundle", "exec", "rubocop", "--only", MECHANICAL_COPS.join(","), "--force-exclusion",
                          "--format", "offenses", chdir: root)
    puts out
  end

  # Ruby files changed against main, in the working tree or the index, and new ones git does not
  # track yet.
  def changed_files
    changed = git_names("diff", "--name-only", "--diff-filter=ACMR", "main")
    untracked = git_names("ls-files", "--others", "--exclude-standard")
    (changed + untracked).grep(CHECKED_FILE).uniq.select { |file| File.file?(File.join(root, file)) }
  end
end

if $PROGRAM_NAME == __FILE__
  # Source files, their names and git's output are UTF-8 whatever the locale says.
  Encoding.default_external = Encoding::UTF_8
  command, *files = ARGV.map { |argument| argument.dup.force_encoding(Encoding::UTF_8) }
  case command
  when "check" then exit(Lint.check(files, commit: Lint::StagedCommit.new) ? 0 : 1)
  when "mend" then Lint.mend(files)
  when "fix" then Lint.fix(files)
  when "report" then Lint.report
  else abort "Usage: ruby tools/lint.rb check|mend|fix|report [FILE...]"
  end
end
