# frozen_string_literal: true

# How big the code and the tests are, as an ASCII table (`rake stats`).
#
#   ruby tools/code_stats.rb
#
# It counts the files git tracks, so build products and vendored emulator cores that .gitignore
# leaves out do not count, and it skips .claude/. A line is blank, a comment or code. Ruby comments
# start with # or sit between =begin and =end; C and JavaScript comments start with // or sit
# between /* and */. Classes, modules and methods are found by their keywords at the start of a
# line, which is close enough for a size table and runs in a second or two.
module CodeStats
  Counts = Data.define(:files, :lines, :code, :classes, :methods) do
    def self.none = new(files: 0, lines: 0, code: 0, classes: 0, methods: 0)

    def plus(other)
      with(files: files + other.files, lines: lines + other.lines, code: code + other.code,
           classes: classes + other.classes, methods: methods + other.methods)
    end
  end

  # One line of the table. `section` is :lib, :test, :gems, :other or :runtime.
  Row = Data.define(:section, :label, :language, :counts)

  # Where a tracked file is counted: the section, the row's label and the language it is written in.
  Placement = Data.define(:section, :label, :language)

  # Counts one file's text.
  module Counter
    CLASS_PATTERN = /\A\s*(class|module)\s+(?!<<)/
    METHOD_PATTERN = /\A\s*def\s/

    module_function

    def count(text, language)
      lines = text.lines
      code = language == :ruby ? ruby_code_lines(lines) : brace_code_lines(lines)
      ruby = language == :ruby
      Counts.new(files: 1, lines: lines.size, code: code,
                 classes: ruby ? lines.count { |line| CLASS_PATTERN.match?(line) } : 0,
                 methods: ruby ? lines.count { |line| METHOD_PATTERN.match?(line) } : 0)
    end

    def ruby_code_lines(lines)
      inside_block = false
      lines.count do |line|
        stripped = line.strip
        if inside_block
          inside_block = false if stripped.start_with?("=end")
          false
        elsif line.start_with?("=begin")
          inside_block = true
          false
        else
          !stripped.empty? && !stripped.start_with?("#")
        end
      end
    end

    # C and JavaScript. A line that closes a /* */ comment and then carries code counts as code.
    def brace_code_lines(lines)
      inside_comment = false
      lines.count do |line|
        rest = line.strip
        if inside_comment
          close = rest.index("*/")
          next false unless close

          inside_comment = false
          rest = rest[(close + 2)..].strip
        end
        rest = strip_inline_comments(rest)
        inside_comment = true if rest.start_with?("/*") && !rest.include?("*/")
        !rest.empty? && !rest.start_with?("//", "/*") || code_after_comment?(rest)
      end
    end

    def strip_inline_comments(text) = text

    def code_after_comment?(text)
      return false unless text.start_with?("/*") && text.include?("*/")

      !text.split("*/", 2).last.strip.empty?
    end
  end

  # Decides which row a tracked path belongs to. It is given every tracked path first, to learn
  # which directories exist: a front door such as lib/vblank/audio.rb counts with its directory.
  class Placer
    LANGUAGES = { ".rb" => :ruby, ".c" => :c, ".h" => :c, ".js" => :javascript }.freeze
    LANGUAGE_NAMES = { c: "C and headers", javascript: "JavaScript" }.freeze
    GEM_NAMES = %w[ruby-gba-emulator ruby-snes-emulator ruby-genesis-emulator ruby-ps1-emulator ruby-dos-emulator].freeze

    def initialize(all_paths)
      split = all_paths.map { |path| path.split("/") }
      @module_names = split.select { |parts| parts.size >= 4 && parts[0] == "lib" && parts[1] == "vblank" }
                           .to_set { |parts| parts[2] }
      @backend_names = split.select { |parts| parts.size >= 6 && parts[0, 4] == %w[lib vblank ir backends] }
                            .to_set { |parts| parts[4] }
    end

    # Returns a Placement, or nil for a file that is not counted.
    def place(path)
      return nil if path.start_with?(".claude/")

      language = LANGUAGES[File.extname(path)]
      return nil unless language

      parts = path.split("/")
      case parts.first
      when "lib" then place_lib(parts, language)
      when "test" then place_test(parts, language)
      when "examples" then ruby_only(:other, "examples", language)
      when "tools" then ruby_only(:other, "tools", language)
      else place_gem(parts, language)
      end
    end

    private

    def ruby_only(section, label, language)
      language == :ruby ? Placement.new(section, label, language) : nil
    end

    def place_lib(parts, language)
      return Placement.new(:runtime, "lib #{LANGUAGE_NAMES.fetch(language)}", language) unless language == :ruby

      Placement.new(:lib, lib_label(parts), :ruby)
    end

    def lib_label(parts)
      return "lib top level" if parts.size <= 2
      return "lib top level" if parts.size == 3 && !@module_names.include?(parts[2].delete_suffix(".rb"))

      module_name = parts[2].delete_suffix(".rb")
      module_name == "ir" ? ir_label(parts) : module_name
    end

    # ir/ is the core plus one row for each lowering under ir/backends/.
    def ir_label(parts)
      return "ir core" unless parts[3] == "backends" && parts.size > 4

      name = parts[4].delete_suffix(".rb")
      @backend_names.include?(name) ? "ir/backends/#{name}" : "ir/backends shared"
    end

    def place_test(parts, language)
      return nil unless language == :ruby

      label =
        if parts.size >= 4 && %w[console lowering].include?(parts[1])
          "test/#{parts[1]}/#{parts[2]}"
        elsif parts.size >= 3 && %w[all interpreter].include?(parts[1])
          "test/#{parts[1]}"
        else
          "test helpers"
        end
      Placement.new(:test, label, :ruby)
    end

    # Emulator gems: their Ruby, their own C in ext/ (never core/, a vendored emulator), their tests.
    def place_gem(parts, language)
      gem_name = parts.first
      return nil unless GEM_NAMES.include?(gem_name)

      area = parts[1]
      if language == :ruby
        return Placement.new(:gems, "#{gem_name} tests", :ruby) if area == "test"
        return Placement.new(:gems, "#{gem_name} ruby", :ruby) if %w[lib ext].include?(area)
      elsif area == "ext"
        return Placement.new(:gems, "#{gem_name} C", language)
      end
      nil
    end
  end

  Report = Data.define(:rows, :test_methods) do
    def section_total(section) = rows.select { |row| row.section == section }.map(&:counts).reduce(Counts.none, :plus)
  end

  SECTION_ORDER = %i[lib test gems other runtime].freeze

  module_function

  # `files` are paths relative to `root`. Returns a Report.
  def report(root:, files:)
    totals = Hash.new { |hash, key| hash[key] = Counts.none }
    test_methods = 0
    placer = Placer.new(files)
    files.each do |path|
      placement = placer.place(path)
      next unless placement

      text = File.read(File.join(root, path), encoding: "UTF-8", invalid: :replace, undef: :replace)
      counts = Counter.count(text, placement.language)
      totals[placement] = totals[placement].plus(counts)
      test_methods += text.lines.count { |line| line.match?(/\A\s*def test_/) } if %i[test gems].include?(placement.section)
    end
    rows = totals.map { |placement, counts| Row.new(placement.section, placement.label, placement.language, counts) }
    Report.new(rows: sort_rows(rows), test_methods: test_methods)
  end

  def sort_rows(rows)
    rows.sort_by { |row| [SECTION_ORDER.index(row.section), row.label] }
  end

  def tracked_files(root)
    IO.popen(["git", "-C", root.to_s, "ls-files", "-z"], &:read).split("\0")
  end

  HEADERS = ["Name", "Files", "Lines", "Code", "Classes", "Methods", "M/C", "LOC/M"].freeze

  def ratio(numerator, denominator)
    denominator.zero? ? "-" : (numerator.to_f / denominator).round(1).to_s
  end

  def table_line(label, counts)
    [label, counts.files, counts.lines, counts.code, counts.classes, counts.methods,
     ratio(counts.methods, counts.classes), ratio(counts.code, counts.methods)].map(&:to_s)
  end

  # The whole report as text.
  def format(report)
    body = []
    SECTION_ORDER.each do |section|
      section_rows = report.rows.select { |row| row.section == section }
      next if section_rows.empty?

      section_rows.each { |row| body << table_line(row.label, row.counts) }
      subtotal = SUBTOTAL_NAMES[section]
      body << table_line(subtotal, report.section_total(section)) if subtotal
      body << :rule
    end
    render(body) + footer(report)
  end

  SUBTOTAL_NAMES = { lib: "Lib total (Ruby)", test: "Test total", gems: "Emulator gems total" }.freeze

  def render(body)
    widths = HEADERS.each_index.map do |column|
      ([HEADERS[column]] + body.reject { |line| line == :rule }.map { |line| line[column] }).map(&:length).max
    end
    rule = "+" + widths.map { |width| "-" * (width + 2) }.join("+") + "+"
    lines = [rule, cells(HEADERS, widths), rule]
    body.each { |line| lines << (line == :rule ? rule : cells(line, widths)) }
    "#{lines.join("\n")}\n"
  end

  def cells(values, widths)
    cells = values.each_with_index.map do |value, column|
      column.zero? ? value.ljust(widths[column]) : value.rjust(widths[column])
    end
    "| #{cells.join(' | ')} |"
  end

  def footer(report)
    lib_code = report.section_total(:lib).code
    test_code = report.section_total(:test).code
    all_code = SECTION_ORDER.sum { |section| report.section_total(section).code }
    ratio_text = lib_code.zero? ? "-" : "1:#{(test_code.to_f / lib_code).round(1)}"
    <<~TEXT
      Total code lines: #{all_code}
      Code to test ratio: #{ratio_text} (lib #{lib_code} : test #{test_code})
      Test methods: #{report.test_methods}
    TEXT
  end

  def run(root: File.expand_path("..", __dir__), output: $stdout)
    output.puts format(report(root: root, files: tracked_files(root)))
  end
end

CodeStats.run if $PROGRAM_NAME == __FILE__
