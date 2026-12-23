# frozen_string_literal: true

require "test_helper"

require "open3"
require "rbconfig"
require "tmpdir"

# `vblank new NAME`: the folder of a whole project it writes, its options, what it refuses and
# what it prints. Run as a person runs it, in a process of its own. That each project builds and
# passes its own test is test/interpreter/vblank/cli/test_new_project_builds.rb.
class TestNewProject < Minitest::Test
  RUBY = RbConfig.ruby.freeze
  BIN = VBlank.root.join("bin/vblank").to_s

  PROJECT_FILES = %w[.gitignore AGENTS.md CLAUDE.md Gemfile README.md Rakefile checkers.rb play.rb
                     test/test_checkers.rb].freeze

  private def cli(*args, dir:) = Open3.capture2e(RUBY, BIN, "new", *args, chdir: dir)

  private def files_in(folder)
    Dir.glob("**/*", File::FNM_DOTMATCH, base: folder).select { |path| File.file?(File.join(folder, path)) }.sort
  end

  # The project `vblank new` writes for +args+, as its folder, after checking that it was written.
  private def project(*args, folder: "checkers")
    Dir.mktmpdir do |dir|
      out, status = cli(*args, dir: dir)
      assert status.success?, out
      yield File.join(dir, folder), out, dir
    end
  end

  private def game_of(folder, name = "checkers") = File.read(File.join(folder, "#{name}.rb"))

  def test_new_writes_a_whole_project
    project("checkers") do |folder, _out, _dir|
      assert_equal PROJECT_FILES, files_in(folder)
      assert_equal "@AGENTS.md\n", File.read(File.join(folder, "CLAUDE.md"))
      assert_match(/consoles: %i\[gba gbc\]/, game_of(folder), "the default is the Advance and the Color")
    end
  end

  # A stranger's project knows nothing of how this repository keeps its work, and `new` never
  # runs git.
  def test_the_project_names_no_tracker_and_starts_no_repository
    project("checkers") do |folder, _out, _dir|
      refute_path_exists File.join(folder, ".git")
      files_in(folder).each do |file|
        refute_match(/beads|\bbd\b|tracker|claude\.ai/i, File.read(File.join(folder, file), encoding: "UTF-8"), file)
      end
    end
  end

  def test_it_ends_with_the_next_commands
    project("checkers") do |_folder, out, _dir|
      assert_match(/cd checkers\n +bundle install\n +bundle exec vblank run checkers\.rb/, out)
    end
  end

  def test_in_names_the_folder
    project("checkers", "--in", "vblank-checkers", folder: "vblank-checkers") do |folder, out, dir|
      assert_equal PROJECT_FILES, files_in(folder)
      assert_match(/cd vblank-checkers/, out)
      refute_path_exists File.join(dir, "checkers")
    end
  end

  def test_a_name_with_a_folder_writes_the_project_there
    project("games/checkers", folder: "games/checkers") do |folder, _out, _dir|
      assert_equal PROJECT_FILES, files_in(folder)
    end
  end

  def test_consoles_names_the_consoles_of_the_game
    project("checkers", "--consoles", "snes,genesis") do |folder, _out, _dir|
      assert_match(/consoles: %i\[snes genesis\]/, game_of(folder))
    end
  end

  def test_consoles_all_names_every_console_a_game_can_be_for
    project("checkers", "--consoles", "all") do |folder, _out, _dir|
      assert_match(/consoles: %i\[#{VBlank::Console.kits.map(&:name).join(' ')}\]/, game_of(folder))
    end
  end

  def test_a_console_there_is_not_is_refused_naming_the_ones_there_are
    Dir.mktmpdir do |dir|
      out, status = cli("checkers", "--consoles", "gba,nes", dir: dir)

      refute status.success?
      assert_match(/no console named "nes"/, out)
      assert_match(/gba, gbc, snes, genesis, ps1, dos/, out)
      assert_empty Dir.children(dir), "nothing is written"
    end
  end

  def test_a_name_no_file_can_take_is_refused
    Dir.mktmpdir do |dir|
      out, status = cli("my game", dir: dir)

      refute status.success?
      assert_match(/letters, digits/, out)
      assert_empty Dir.children(dir)
    end
  end

  # `Set = VBlank.game` would take the place of Ruby's own Set.
  def test_a_name_ruby_already_uses_is_given_a_constant_of_the_games_own
    project("set", folder: "set") do |folder, _out, _dir|
      assert_match(/^SetGame = VBlank\.game/, game_of(folder, "set"))
    end
  end

  # play.rb holds the buttons to film the game with, so a game named play keeps them in another.
  def test_a_game_named_play_keeps_its_buttons_in_another_file
    project("play", folder: "play") do |folder, _out, _dir|
      assert_includes files_in(folder), "script.rb"
      assert_match(/VBlank\.game/, game_of(folder, "play"))
      assert_match(/--script script\.rb/, File.read(File.join(folder, "README.md")))
    end
  end

  # A cartridge holds 12 characters of title, so a long name is cut at a word, not in one.
  def test_a_long_name_gives_a_title_of_whole_words
    project("sample-project", folder: "sample-project") do |folder, _out, _dir|
      game = game_of(folder, "sample-project")

      assert_match(/VBlank\.game "SAMPLE"/, game)
      assert_match(/draw_text "SAMPLE"/, game)
    end
  end

  # vblank film reads a .rb in a folder named films as a film file, so a game there is not filmed.
  def test_a_folder_named_films_is_refused
    Dir.mktmpdir do |dir|
      [%w[films], %w[door --single-file --in films]].each do |args|
        out, status = cli(*args, dir: dir)

        refute status.success?, out
        assert_match(/film files.*--in/, out)
      end
      assert_empty Dir.children(dir), "nothing is written"
    end
  end

  def test_a_folder_where_a_file_goes_is_refused_even_with_force
    Dir.mktmpdir do |dir|
      FileUtils.mkdir_p(File.join(dir, "checkers/README.md"))
      out, status = cli("checkers", "--force", dir: dir)

      refute status.success?
      assert_match(%r{checkers/README\.md is a folder}, out)
      assert_empty files_in(File.join(dir, "checkers")), "nothing is written"
    end
  end

  # compare asks which console of a game for two, though it is the first one.
  def test_the_commands_name_a_console_where_a_game_has_two
    project("checkers") do |folder, _out, _dir|
      assert_match(/vblank compare old\.gba checkers\.rb --script play\.rb --console gba/,
                   File.read(File.join(folder, "README.md")))
    end
  end

  def test_the_readme_lines_up_the_comments_beside_its_commands
    project("sample-game", folder: "sample-game") do |folder, _out, _dir|
      lines = File.read(File.join(folder, "README.md")).lines.grep(/^    bundle [^#]*# /)

      assert_equal 3, lines.size
      assert_equal 1, lines.map { |line| line.index("#") }.uniq.size, lines.join
    end
  end

  def test_a_dos_game_is_given_no_command_its_console_lacks
    project("checkers", "--consoles", "dos") do |folder, _out, _dir|
      notes = %w[README.md AGENTS.md].map { |file| File.read(File.join(folder, file)) }.join

      refute_match(/vblank (memory|compare)/, notes)
      assert_match(/vblank film/, notes)
    end
  end

  def test_no_agents_leaves_out_the_notes_for_an_ai
    project("checkers", "--no-agents") do |folder, _out, _dir|
      assert_equal PROJECT_FILES - %w[AGENTS.md CLAUDE.md], files_in(folder)
    end
  end

  def test_single_file_writes_the_game_alone
    project("checkers", "--single-file", folder: ".") do |folder, out, _dir|
      assert_equal %w[checkers.rb], files_in(folder)
      assert_match(/vblank run checkers\.rb/, out)
      refute_match(/bundle/, out + game_of(folder), "with no Gemfile there is no bundle to run")
    end
  end

  def test_a_file_that_is_there_is_not_written_over
    Dir.mktmpdir do |dir|
      Dir.mkdir(File.join(dir, "checkers"))
      File.write(File.join(dir, "checkers/README.md"), "mine\n")
      out, status = cli("checkers", dir: dir)

      refute status.success?
      assert_match(%r{checkers/README\.md is there already}, out)
      assert_match(/--force/, out)
      assert_equal %w[README.md], files_in(File.join(dir, "checkers")), "nothing else is written"
      assert_equal "mine\n", File.read(File.join(dir, "checkers/README.md"))
    end
  end

  def test_force_writes_over_its_own_files_and_leaves_the_rest
    Dir.mktmpdir do |dir|
      folder = File.join(dir, "checkers")
      FileUtils.mkdir_p(File.join(folder, "test"))
      File.write(File.join(folder, "README.md"), "old\n")
      File.write(File.join(folder, "notes.txt"), "a stranger's\n")
      File.write(File.join(folder, "test/test_mine.rb"), "# mine\n")
      out, status = cli("checkers", "--force", dir: dir)

      assert status.success?, out
      assert_equal (PROJECT_FILES + %w[notes.txt test/test_mine.rb]).sort, files_in(folder)
      refute_equal "old\n", File.read(File.join(folder, "README.md"))
      assert_equal "a stranger's\n", File.read(File.join(folder, "notes.txt"))
      assert_equal "# mine\n", File.read(File.join(folder, "test/test_mine.rb"))
    end
  end

  # The notes send a reader to pages inside the installed gem, so the gem must hold each one.
  def test_the_pages_the_ai_is_sent_to_are_there
    project("checkers", "--consoles", "all") do |folder, _out, _dir|
      pages = File.read(File.join(folder, "AGENTS.md")).scan(%r{[\w./-]*(?:\.claude/[\w./-]+\.md|PLAIN_RUBY\.md)}).uniq
      assert_operator pages.size, :>, VBlank::Console.kits.size, "the map, the guide and a page for each console"
      pages.each { |page| assert_path_exists VBlank.root.join(page).to_s }
    end
  end

  # The name does not choose the game. Each file that a person or their AI reads first says, near
  # its top, that the game there is an example to replace.
  def test_the_project_says_its_game_is_an_example_to_replace
    project("checkers") do |folder, _out, _dir|
      %w[README.md AGENTS.md checkers.rb].each do |file|
        top = File.read(File.join(folder, file)).lines.first(14).join

        assert_match(/example/i, top, file)
        assert_match(/replace/i, top, file)
      end
    end
  end

  def test_the_help_and_the_command_list_say_the_game_is_an_example
    help, = Open3.capture2e(RUBY, BIN, "new", "--help")
    list, = Open3.capture2e(RUBY, BIN, "help")

    assert_match(/NAME sets only the names of the files and the title/, help.split("\n\n")[1].tr("\n", " "))
    assert_match(/Start a new project, with a small example\s+game to replace with your own\./, list)
  end

  def test_the_help_says_why_the_default_is_two_consoles
    out, status = Open3.capture2e(RUBY, BIN, "new", "--help")

    assert status.success?, out
    assert_match(/Default: gba,gbc/, out)
    assert_match(/one more to\s+build/, out)
    %w[--consoles --single-file --no-agents --in --force].each { |option| assert_includes out, option }
  end
end
