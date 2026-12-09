# frozen_string_literal: true

require "open3"

# The mechanical style checks: what the pre-commit hook enforces on the files being committed,
# what `rake lint:fix` mends, and what `rake lint` counts over the whole tree.
#
#   ruby tools/lint.rb check FILE...   # the hook: exits 1 and names the offenses
#   ruby tools/lint.rb fix [FILE...]   # no files: the Ruby files changed against main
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
    Layout/LineLength
  ].freeze

  # The project's own cops (tools/rubocop/), which the hook has always run on committed files.
  PROJECT_COPS = %w[
    VBlank/ReachAround
    VBlank/NextInsteadOfWrapping
    VBlank/FlagsWrittenAsNumbers
  ].freeze

  # Where the hook and `fix` look: the same folders the project's cops cover.
  CHECKED_FILE = %r{\A(?:lib|test|examples|tools)/.*\.rb\z}

  module_function

  # The root of the checkout, which every command runs from.
  def root
    File.expand_path("..", __dir__)
  end

  def check(files)
    return true if files.empty?

    cops = (MECHANICAL_COPS + PROJECT_COPS).join(",")
    system("bundle", "exec", "rubocop", "--only", cops, "--force-exclusion", "--format", "quiet", *files, chdir: root)
  end

  def fix(files)
    files = changed_files if files.empty?
    if files.empty?
      puts "No Ruby files changed against main."
      return
    end

    system("bundle", "exec", "rubocop", "-a", "--only", MECHANICAL_COPS.join(","), "--force-exclusion",
           "--format", "quiet", *files, chdir: root)
    require_relative "comment_rewrap"
    CommentRewrap.rewrap_files(files.map { |file| File.expand_path(file, root) }).each do |path|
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
  when "check" then exit(Lint.check(files) ? 0 : 1)
  when "fix" then Lint.fix(files)
  when "report" then Lint.report
  else abort "Usage: ruby tools/lint.rb check|fix|report [FILE...]"
  end
end
