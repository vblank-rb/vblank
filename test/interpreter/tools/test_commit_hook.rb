# frozen_string_literal: true

require "test_helper"
require "open3"
require "fileutils"

# .githooks/pre-commit, tried as git runs it: each test commits in a throwaway repository that holds
# this checkout's hook and tools. These are slow beside the other tool tests (every commit starts
# RuboCop), so they sit where one run alone loads them; the quick ones are
# test/all/tools/test_lint.rb.
class TestCommitHook < Minitest::Test
  runs_on_the_main_ractor! # runs git and the hook in child processes

  RUBY = RbConfig.ruby

  OLD_LONG = "# #{(['old'] * 40).join(' ')}"
  NEW_LONG = "# #{(['new'] * 40).join(' ')}"

  # A git repository of its own in a temporary folder.
  class HookedRepository
    COPIED = %w[.githooks/pre-commit .rubocop.yml tools/lint.rb tools/comment_rewrap.rb
                tools/parameter_lists.rb].freeze

    def initialize(dir)
      @dir = dir
    end

    def set_up(files)
      COPIED.each { |path| copy(path) }
      Dir.glob("tools/rubocop/*.rb", base: VBlank.root.to_s).each { |path| copy(path) }
      File.chmod(0o755, File.join(@dir, ".githooks/pre-commit"))
      write("tools/plain_words_scan.rb", "") # reads this library's own source, which is not here
      write(".ruby-version", "#{RUBY_VERSION}\n")
      git("init", "--quiet")
      git("config", "core.hooksPath", ".githooks")
      git("config", "user.name", "Test")
      git("config", "user.email", "test@example.com")
      git("config", "commit.gpgsign", "false")
      files.each { |path, source| write(path, source) }
      stage
      git("commit", "--quiet", "--no-verify", "-m", "Before")
    end

    def write(path, source)
      full = File.join(@dir, path)
      FileUtils.mkdir_p(File.dirname(full))
      File.binwrite(full, source)
    end

    def read(path) = File.binread(File.join(@dir, path))

    def move(from, to) = git("mv", from, to)

    def remove(path) = git("rm", "--quiet", path)

    def committed(path) = git("show", "HEAD:#{path}").b

    def staged(path) = git("show", ":#{path}").b

    def files_in_last_commit = git("show", "--name-only", "--format=", "HEAD").split("\n")

    def stage(*paths) = git("add", *(paths.empty? ? ["--all"] : paths))

    # What the commit printed, and whether it was made. +arguments+ go to `git commit`.
    def commit(*arguments, stage: true, env: {})
      self.stage if stage
      output, status = run("commit", "--quiet", "-m", "After", *arguments, env: env)
      [output, status.success?]
    end

    private

    def copy(path) = write(path, VBlank.root.join(path).binread)

    def git(*arguments)
      output, status = run(*arguments)
      raise "git #{arguments.join(" ")} failed: #{output}" unless status.success?

      output
    end

    def run(*arguments, env: {})
      # Must clear git's own settings: a run started by a hook would otherwise act on that checkout.
      clean = { "GIT_DIR" => nil, "GIT_WORK_TREE" => nil, "GIT_INDEX_FILE" => nil,
                "BUNDLE_GEMFILE" => VBlank.root.join("Gemfile").to_s }
      Open3.capture2e(clean.merge(env), "git", *arguments, chdir: @dir)
    end
  end

  def test_refuses_a_parameter_list_of_four_that_the_commit_adds_or_changes
    before = { "tools/old.rb" => "def spread(first,\n           second, third)\nend\n",
               "tools/moved_from.rb" => "A = 1\nB = 2\nC = 3\nD = 4\n" }
    with_hooked_repository(before) do |repo|
      repo.write("tools/old.rb", "def spread(first,\n           second, third,\n           fourth)\nend\n")
      repo.move("tools/moved_from.rb", "tools/moved_to.rb")
      repo.write("tools/moved_to.rb", "#{repo.read("tools/moved_to.rb")}def stamp(a, b, c, d) = a\n")
      repo.write("tools/new.rb", <<~RUBY)
        def draw(a, b, c, d)
        end

        def answer(builder, settings, receiver, name, arguments, place, in_library: false)
        end
      RUBY

      output, committed = repo.commit

      refute committed, output
      assert_includes output, "tools/old.rb:1:11: Metrics/ParameterLists"
      assert_includes output, "tools/new.rb:1:9: Metrics/ParameterLists"
      assert_includes output, "tools/new.rb:4:11: Metrics/ParameterLists"
      assert_includes output, "tools/moved_to.rb:5:10: Metrics/ParameterLists"
      assert_includes output, "keywords"
      assert_includes output, "POSITIONAL_METHODS in tools/lint.rb"
    end
  end

  def test_passes_old_lists_and_what_it_does_not_count
    old = <<~RUBY
      module Old
        def self.untouched(a, b, c, d)
        end

        def self.body_changes(a, b, c, d)
          a + b
        end

        def self.one_line(a, b, c, d) = a + b

        def self.gains_a_comment(a, b,
                                 c, d)
        end
      end
    RUBY
    verbs = "module Drawing\nend\n"
    files = { "tools/old.rb" => old, "lib/vblank/builder/drawing.rb" => verbs,
              "lib/vblank/dsl/background.rb" => verbs }
    with_hooked_repository(files) do |repo|
      repo.write("tools/old.rb", old.sub("    a + b\n", "    c + d\n").sub("= a + b", "= c + d")
                                    .sub("a, b,\n", "a, b, # the corner\n"))
      repo.write("lib/vblank/builder/drawing.rb", "module Drawing\n  def fill_rect(x, y, w, h, c)\n  end\nend\n")
      repo.write("lib/vblank/dsl/background.rb",
                 "module Drawing\n  def show_only_inside(x, y, width, height)\n  end\nend\n")
      repo.write("lib/vblank/ir/backends/runtime_features/mix/row.rb", "def mix_row(a, b, c, d)\nend\n")
      repo.write("tools/new.rb", <<~RUBY)
        def gather(a, b, c, *rest, key: 1, **options, &block)
        end

        each_pair { |a, b, c, d| a }
        SUM = ->(a, b, c, d) { a }

        Row = Data.define(:a, :b, :c, :d) do
          def initialize(a, b, c, d)
            super(a:, b:, c:, d:)
          end

          def total = a + b
        end
      RUBY

      output, committed = repo.commit

      assert committed, output
    end
  end

  def test_passes_an_old_list_moved_unchanged_to_another_file_of_the_commit
    kept = "def stays(a)\nend\n"
    moved = "def moves(a, b, c, d)\nend\n"
    with_hooked_repository("tools/from.rb" => "#{kept}\n#{moved}", "tools/gone.rb" => "def also(a, b, c, d) = a\n") do |repo|
      repo.write("tools/from.rb", kept)
      repo.remove("tools/gone.rb")
      repo.write("tools/to.rb", "module To\n  def moves(a, b, c, d)\n  end\n\n  def also(a, b, c, d) = a\nend\n")

      output, committed = repo.commit

      assert committed, output
    end
  end

  def test_rewraps_a_long_comment_the_commit_adds_and_leaves_an_old_one
    with_hooked_repository("tools/code.rb" => "#{OLD_LONG}\nX = 1\n") do |repo|
      # Mending the two blank lines moves the new comment up a line.
      repo.write("tools/code.rb", "#{OLD_LONG}\nX = 1\n\n\n#{NEW_LONG}\nY = 2\n")

      output, committed = repo.commit

      assert committed, output
      lines = repo.committed("tools/code.rb").lines(chomp: true)
      assert_equal OLD_LONG, lines.first
      assert(lines.drop(1).all? { |line| line.length <= 100 }, lines.inspect)
      assert_equal ["X = 1", "", "Y = 2"], lines.drop(1).grep_v(/\A#/)
      assert_equal 40, lines.join(" ").scan("new").length
      assert_equal repo.committed("tools/code.rb"), repo.read("tools/code.rb")
      assert_equal repo.committed("tools/code.rb"), repo.staged("tools/code.rb")
    end
  end

  def test_mends_a_commit_of_all_changes_and_leaves_index_file_and_commit_alike
    with_hooked_repository("tools/code.rb" => "X = 1\n") do |repo|
      repo.write("tools/code.rb", "X = 1\n#{NEW_LONG} \n")

      output, committed = repo.commit("-a", stage: false)

      assert committed, output
      assert(repo.committed("tools/code.rb").lines(chomp: true).all? { |line| line.length <= 100 })
      assert_equal repo.committed("tools/code.rb"), repo.read("tools/code.rb")
      assert_equal repo.committed("tools/code.rb"), repo.staged("tools/code.rb")
    end
  end

  # `git commit <path>` gives the hook a temporary index, so a mend staged there would leave the
  # repository's own index holding the old text, for the next commit to take.
  def test_only_checks_a_commit_of_named_paths
    with_hooked_repository("tools/z.rb" => "Z = 1\n", "tools/theirs.rb" => "T = 1\n") do |repo|
      { "Layout/LineLength" => "Z = 1\n#{NEW_LONG}\n", "Layout/TrailingWhitespace" => "Z = 2 \n" }.each do |cop, mine|
        repo.write("tools/z.rb", mine)

        output, committed = repo.commit("tools/z.rb", stage: false)

        refute committed, output
        assert_includes output, cop
        assert_equal mine, repo.read("tools/z.rb")
        assert_equal "Z = 1\n", repo.staged("tools/z.rb")
      end
      repo.write("tools/theirs.rb", "T = 2\n")
      repo.stage("tools/theirs.rb")

      output, committed = repo.commit(stage: false)

      assert committed, output
      assert_equal ["tools/theirs.rb"], repo.files_in_last_commit
    end
  end

  def test_only_checks_a_file_with_unstaged_changes
    with_hooked_repository("tools/code.rb" => "X = 1\n") do |repo|
      repo.write("tools/code.rb", "X = 1\n#{NEW_LONG}\n")
      repo.stage
      repo.write("tools/code.rb", "X = 1\n#{NEW_LONG}\nY = 2\n")

      output, committed = repo.commit(stage: false)

      refute committed, output
      assert_includes output, "tools/code.rb:2:101: Layout/LineLength"
      assert_equal "X = 1\n#{NEW_LONG}\nY = 2\n", repo.read("tools/code.rb")
    end
  end

  def test_refuses_what_is_staged_though_the_file_no_longer_holds_it
    with_hooked_repository("tools/code.rb" => "X = 1\n") do |repo|
      repo.write("tools/code.rb", "X = 1\ndef draw(a, b, c, d)\nend\n")
      repo.stage
      repo.write("tools/code.rb", "X = 1\n")

      output, committed = repo.commit(stage: false)

      refute committed, output
      assert_includes output, "tools/code.rb:2:9: Metrics/ParameterLists"
    end
  end

  def test_passes_what_is_staged_though_the_file_now_holds_more
    with_hooked_repository("tools/code.rb" => "X = 1\n") do |repo|
      repo.write("tools/code.rb", "X = 1\nY = 2\n")
      repo.stage
      theirs = "X = 1\ndef draw(a, b, c, d) \nend\n#{NEW_LONG}\n"
      repo.write("tools/code.rb", theirs)

      output, committed = repo.commit(stage: false)

      assert committed, output
      assert_equal "X = 1\nY = 2\n", repo.committed("tools/code.rb")
      assert_equal theirs, repo.read("tools/code.rb")
    end
  end

  def test_takes_a_name_with_a_space_and_text_beyond_ascii_in_the_c_locale
    with_hooked_repository("tools/code.rb" => "X = 1\n") do |repo|
      path = "games/my game/caf\u00e9.rb"
      repo.write(path, "# #{(["caf\u00e9"] * 40).join(" ")}\nX = 1\n")

      output, committed = repo.commit(env: { "LC_ALL" => "C", "LANG" => "C" })

      assert committed, output
      lines = repo.committed(path).force_encoding(Encoding::UTF_8).lines(chomp: true)
      assert(lines.all? { |line| line.length <= 100 }, lines.inspect)
      assert_equal 40, lines.join(" ").scan("caf\u00e9").length
    end
  end

  # The hook's first check reads every file of lib/, comments in any language and all.
  def test_the_plain_words_scan_reads_the_library_whatever_the_locale
    Dir.mktmpdir do |lib|
      File.binwrite(File.join(lib, "cafe.rb"), "TEXT = <<~SAY\n  caf\u00e9\nSAY\n")
      script = "require ARGV[0]; PlainWordsScan.literals(ARGV[1]).each { |one| puts one.line }"
      out, status = Open3.capture2e({ "LC_ALL" => "C", "LANG" => "C" }, RUBY, "-e", script,
                                    VBlank.root.join("tools/plain_words_scan.rb").to_s, lib)

      assert status.success?, out
      assert_equal "2\n", out
    end
  end

  def test_looks_at_games_emulator_gems_rakefiles_and_commands
    with_hooked_repository("tools/code.rb" => "X = 1\n") do |repo|
      paths = %w[games/some/play.rb ruby-gba-emulator/lib/probe.rb ruby-gba-emulator/Rakefile bin/vblank Gemfile
                 vblank.gemspec]
      # RuboCop knows a command with no extension by its first line.
      paths.each { |path| repo.write(path, "#!/usr/bin/env ruby\ndef draw(a, b, c, d)\nend\n") }

      output, committed = repo.commit

      refute committed, output
      paths.each { |path| assert_includes output, "#{path}:2:9: Metrics/ParameterLists" }
    end
  end

  private

  def with_hooked_repository(files)
    Dir.mktmpdir do |dir|
      repository = HookedRepository.new(dir)
      repository.set_up(files)
      yield repository
    end
  end
end
