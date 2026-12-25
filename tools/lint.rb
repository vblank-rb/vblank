# frozen_string_literal: true

require "json"
require "open3"
require "set"

# The mechanical style checks: what the pre-commit hook enforces on the files being committed,
# what `rake lint:fix` mends, and what `rake lint` counts over the whole tree.
#
#   ruby tools/lint.rb check FILE...   # the hook: exits 1 and names the offenses; a long comment
#                                      # line counts only where the staged diff adds it
#   ruby tools/lint.rb mend FILE...    # the whitespace cops' autocorrect only; the hook runs it
#   ruby tools/lint.rb fix [FILE...]   # no files: the changed lines of the files changed against main
#   ruby tools/lint.rb report          # offense counts per cop, whole tree
#
# The cops are each enabled in .rubocop.yml with the reason. `fix` runs RuboCop's safe autocorrect
# (-a, never -A) and then tools/comment_rewrap.rb for long comment lines. Nothing here rewrites a
# file unless `fix` was asked to.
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

  # Where the hook and `fix` look: the same folders the project's cops cover.
  CHECKED_FILE = %r{\A(?:lib|test|examples|tools|ruby-[^/]+-emulator/test)/.*\.rb\z}

  module_function

  # The root of the checkout, which every command runs from.
  def root
    File.expand_path("..", __dir__)
  end

  # Runs the cops over `files` and prints the offenses. A Layout/LineLength offense counts only on
  # a line in `added_lines` (a Hash of file name to Set of line numbers, as `staged_added_lines`
  # gives): an old long comment is not the commit's to rewrap. Every other cop, and every cop when
  # `added_lines` is nil, is checked over the whole file. Returns true when nothing is left.
  def check(files, added_lines: nil, out: $stdout)
    return true if files.empty?

    cops = (MECHANICAL_COPS + MISTAKE_COPS + PROJECT_COPS).join(",")
    json, = Open3.capture2("bundle", "exec", "rubocop", "--only", cops, "--force-exclusion", "--format", "json",
                           *files, chdir: root)
    offenses = JSON.parse(json).fetch("files").flat_map do |file|
      file.fetch("offenses").map { |offense| [file.fetch("path"), offense] }
    end
    offenses.select! { |path, offense| counts?(path, offense, added_lines) }
    offenses.each do |path, offense|
      location = offense.fetch("location")
      out.puts "#{path}:#{location.fetch("line")}:#{location.fetch("column")}: #{offense.fetch("cop_name")}: " \
               "#{offense.fetch("message")}"
    end
    offenses.empty?
  end

  def counts?(path, offense, added_lines)
    return true if added_lines.nil? || offense.fetch("cop_name") != "Layout/LineLength"

    added_lines.fetch(path, Set.new).include?(offense.fetch("location").fetch("line"))
  end

  # Lines the staged diff adds or changes, by file name.
  def staged_added_lines
    diff, = Open3.capture2("git", "diff", "--cached", "-U0", "--diff-filter=ACM", chdir: root)
    parse_added_lines(diff)
  end

  # Lines the working tree adds or changes against main, by file name; a file git does not track
  # yet is all added.
  def added_lines_against_main(files)
    diff, = Open3.capture2("git", "diff", "-U0", "--diff-filter=ACM", "main", "--", *files, chdir: root)
    lines = parse_added_lines(diff)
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
    diff.each_line do |line|
      if line.start_with?("+++ ")
        name = line.chomp.delete_prefix("+++ ")
        current = name == "/dev/null" ? nil : lines[name.delete_prefix("b/")] = Set.new
      elsif current && (hunk = line.match(/\A@@ -\S+ \+(\d+)(?:,(\d+))? @@/))
        start = hunk[1].to_i
        count = hunk[2] ? hunk[2].to_i : 1
        current.merge(start...(start + count))
      end
    end
    lines
  end

  # Autocorrects `files` with the whitespace cops alone (never a long comment line, which needs
  # `fix`'s rewrap). The hook calls this on staged files that have no unstaged changes.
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
    require_relative "comment_rewrap"
    only_lines = named ? {} : added_lines_against_main(files).transform_keys { |file| File.expand_path(file, root) }
    CommentRewrap.rewrap_files(files.map { |file| File.expand_path(file, root) }, only_lines: only_lines).each do |path|
      puts "Rewrapped #{path.delete_prefix("#{root}/")}"
    end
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
    changed, = Open3.capture2("git", "diff", "--name-only", "--diff-filter=ACM", "main", chdir: root)
    untracked, = Open3.capture2("git", "ls-files", "--others", "--exclude-standard", chdir: root)
    (changed.lines + untracked.lines).map(&:chomp).grep(CHECKED_FILE).uniq.select { |file| File.file?(File.join(root, file)) }
  end
end

if $PROGRAM_NAME == __FILE__
  command, *files = ARGV
  case command
  when "check" then exit(Lint.check(files, added_lines: Lint.staged_added_lines) ? 0 : 1)
  when "mend" then Lint.mend_whitespace(files)
  when "fix" then Lint.fix(files)
  when "report" then Lint.report
  else abort "Usage: ruby tools/lint.rb check|mend|fix|report [FILE...]"
  end
end
