# frozen_string_literal: true

require "test_helper"
require "closed_to_writes"

require "open3"
require "rbconfig"
require "tmpdir"

# `vblank new NAME`: the folder of a whole project it writes, its options, what it refuses and
# what it prints. Run as a person runs it, in a process of its own. That each project builds and
# passes its own test is test/interpreter/vblank/cli/test_new_project_builds.rb.
class TestNewProject < Minitest::Test
  include ClosedToWrites

  RUBY = RbConfig.ruby.freeze
  BIN = VBlank.root.join("bin/vblank").to_s

  PROJECT_FILES = %w[.gitignore AGENTS.md CLAUDE.md Gemfile README.md Rakefile checkers.rb play.rb
                     test/test_checkers.rb].freeze

  # The two files a reader takes their commands from.
  COMMAND_PAGES = %w[README.md AGENTS.md].freeze

  # A line of a Ruby backtrace, which no refusal shows.
  BACKTRACE = /^\s+from |\.rb:\d+:in /

  # Far longer than the command takes. It only stops one that would never end.
  SECONDS_TO_REFUSE = 60

  private def cli(*args, dir:) = Open3.capture2e(RUBY, BIN, "new", *args, chdir: dir)

  # What `vblank new` says when it refuses +args+, after checking that it did and in plain words.
  private def refused(*args, dir:)
    out, status = cli(*args, dir: dir)
    refute status.success?, out
    refute_match BACKTRACE, out
    out
  end

  # A link at +path+ to +target+, or a skip on a machine that does not let this user make one.
  private def link(target, path)
    File.symlink(target, path)
  rescue NotImplementedError, Errno::EACCES, Errno::EPERM => e
    skip_for_machine "this user cannot make a link: #{e.message}"
  end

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

  # A project is the same bytes on every system. Windows writes a text file with line endings of
  # its own unless told not to, and a project made there would then differ from one made elsewhere.
  def test_the_files_end_their_lines_alike_on_every_system
    project("checkers") do |folder, _out, _dir|
      files_in(folder).each { |file| refute_includes File.binread(File.join(folder, file)), "\r", file }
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

  # The project's test plays the game with `play`, whose own constants come before the game's.
  def test_a_name_the_test_tools_use_is_given_a_constant_of_the_games_own
    project("running-game", folder: "running-game") do |folder, _out, _dir|
      assert_match(/^RunningGameGame = VBlank\.game/, game_of(folder, "running-game"))
    end
  end

  def test_the_test_written_plays_the_game_and_checks_what_a_player_gets
    project("checkers") do |folder, _out, _dir|
      test = File.read(File.join(folder, "test", "test_checkers.rb"))

      assert_match(/include VBlank::Testing::Play$/, test)
      assert_match(/^    play Checkers do$/, test)
      %w[assert_text assert_shown assert_played].each { |check| assert_includes test, check }
      refute_match(/game_player|frames: 1\)/, test)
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

  # A Mac takes PLAY.rb and play.rb for one file, so the script would be written over the game.
  def test_no_two_files_of_a_project_differ_only_in_case
    %w[Play PLAY Script].each do |name|
      project(name, folder: name) do |folder, _out, _dir|
        assert_match(/VBlank\.game/, game_of(folder, name), name)
        assert_equal PROJECT_FILES.size, files_in(folder).uniq(&:downcase).size, name
      end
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

  # Windows answers for nul and con as if they were files, and they are not ones a person made.
  def test_a_file_where_the_folder_goes_is_said_not_to_be_a_folder
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "checkers"), "")
      assert_match(/checkers is not a folder/, refused("checkers", dir: dir))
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
      assert_match(/vblank compare build\/old\.gba checkers\.rb --script play\.rb --console gba/,
                   File.read(File.join(folder, "README.md")))
    end
  end

  # What a build writes can be made again, but not a save an emulator left, and not the copy of an
  # earlier build that the README says to keep there.
  def test_the_readme_says_what_cannot_be_made_again
    project("checkers") do |folder, _out, _dir|
      said = File.read(File.join(folder, "README.md")).split("\n\n").grep(/\AVBlank writes what it makes in `build\/`/)

      assert_equal 1, said.size
      assert_match(/save.*build\/old\.gba/m, said.first)
    end
  end

  # A plain `rake test` plays the Game Boy Advance, the first console a new game names, which
  # counts no sprites on a row.
  def test_the_notes_say_the_consoles_check_finds_sprites_not_drawn
    project("checkers") do |folder, _out, _dir|
      assert_match(/finds sprites that a\s+console cannot draw/, File.read(File.join(folder, "AGENTS.md")))
    end
  end

  def test_the_readme_lines_up_the_comments_beside_its_commands
    project("sample-game", folder: "sample-game") do |folder, _out, _dir|
      lines = File.read(File.join(folder, "README.md")).lines.grep(/^    bundle [^#]*# /)

      assert_equal 4, lines.size
      assert_equal 1, lines.map { |line| line.index("#") }.uniq.size, lines.join
    end
  end

  # libmgba is the emulator of the Game Boy, so a project with no game for one does not ask for it.
  def test_the_readme_names_the_windows_packages_and_libmgba_where_it_is_needed
    { "gba" => true, "genesis" => false }.each do |console, needs_mgba|
      project("checkers", "--consoles", console) do |folder, _out, _dir|
        readme = File.read(File.join(folder, "README.md"))

        assert_includes readme, "`mingw-w64-ucrt-x86_64-sdl3`", console
        assert_equal needs_mgba, readme.include?("`mingw-w64-ucrt-x86_64-mgba`"), console
      end
    end
  end

  def test_a_dos_game_is_given_no_command_its_console_lacks
    project("checkers", "--consoles", "dos") do |folder, _out, _dir|
      notes = %w[README.md AGENTS.md].map { |file| File.read(File.join(folder, file)) }.join

      refute_match(/vblank (memory|compare)/, notes)
      assert_match(/vblank film/, notes)
    end
  end

  def test_a_folder_that_cannot_be_written_is_refused_naming_it
    Dir.mktmpdir do |dir|
      locked = File.join(dir, "locked")
      Dir.mkdir(locked)

      closed_to_writes(locked) do
        [%w[checkers --in locked], %w[checkers --in locked/games]].each do |args|
          assert_match(/cannot write.*locked/, refused(*args, dir: dir))
          assert_match(/locked against you/, refused(*args, dir: dir))
        end
      end
      assert_empty Dir.children(locked)
    end
  end

  def test_a_file_closed_by_its_permissions_stops_force_before_any_file_is_written
    Dir.mktmpdir do |dir|
      folder = File.join(dir, "checkers")
      Dir.mkdir(folder)
      readme = File.join(folder, "README.md")
      File.write(readme, "mine\n")

      closed_to_writes(readme) do
        assert_match(%r{cannot write checkers/README\.md, because .*locked against you},
                     refused("checkers", "--force", dir: dir))
      end
      assert_equal %w[README.md], Dir.children(folder)
      assert_equal "mine\n", File.read(readme)
    end
  end

  def test_a_file_that_cannot_be_written_stops_force_before_any_file_is_written
    Dir.mktmpdir do |dir|
      folder = File.join(dir, "checkers")
      Dir.mkdir(folder)
      readme = File.join(folder, "README.md")
      File.write(readme, "mine\n")
      File.chmod(0o444, readme)
      skip_for_machine "this user writes a read-only file" if File.writable?(readme)

      assert_match(%r{cannot write checkers/README\.md}, refused("checkers", "--force", dir: dir))
      assert_equal %w[README.md], Dir.children(folder)
    end
  end

  # Writing through a link would change the file it leads to, or make one somewhere else.
  def test_a_link_where_a_file_goes_is_refused
    Dir.mktmpdir do |dir|
      folder = File.join(dir, "checkers")
      Dir.mkdir(folder)
      File.write(File.join(folder, "AGENTS.md"), "mine\n")
      link("AGENTS.md", File.join(folder, "CLAUDE.md"))
      link("../elsewhere.md", File.join(folder, "README.md"))

      [["checkers"], ["checkers", "--force"]].each do |args|
        assert_match(%r{checkers/(CLAUDE|README)\.md is a link}, refused(*args, dir: dir))
      end
      assert_equal %w[AGENTS.md CLAUDE.md README.md], Dir.children(folder).sort
      assert_equal "mine\n", File.read(File.join(folder, "AGENTS.md"))
      refute_path_exists File.join(dir, "elsewhere.md")
    end
  end

  def test_a_link_to_nothing_where_the_folder_goes_is_refused
    Dir.mktmpdir do |dir|
      link("gone/away", File.join(dir, "checkers"))

      assert_match(/checkers is a link/, refused("checkers", dir: dir))
      assert_equal %w[checkers], Dir.children(dir)
    end
  end

  def test_a_name_too_long_for_a_file_is_refused
    Dir.mktmpdir do |dir|
      assert_match(/at most 100/, refused("a" * 300, dir: dir))
      assert_match(/cannot write.*bbbb/, refused("checkers", "--in", "b" * 300, dir: dir))
      assert_empty Dir.children(dir)
    end
  end

  # A drive letter with no drive: no folder above the one named exists, not even the first. Only
  # Windows has such a path. The command is stopped here if it does not end by itself.
  if Gem.win_platform?
    def test_a_folder_on_a_drive_that_is_not_there_is_refused
      drive = ("D".."Z").to_a.reverse.find { |letter| !Dir.exist?("#{letter}:/") }
      Dir.mktmpdir do |dir|
        out = Open3.popen2e(RUBY, BIN, "new", "checkers", "--in", "#{drive}:/games", chdir: dir) do |_, output, command|
          ended = command.join(SECONDS_TO_REFUSE)
          Process.kill(:KILL, command.pid) unless ended
          assert ended, "vblank new did not end"
          refute command.value.success?
          output.read
        end

        refute_match BACKTRACE, out
        assert_includes out, "there is no #{drive}:/"
      end
    end
  end

  # What it prints is typed into a shell. A backslash before a space is how macOS and Linux read one
  # word; PowerShell and cmd on Windows read double quotes and no such backslash.
  def test_the_next_steps_quote_a_folder_with_a_space_for_this_systems_shell
    project("checkers", "--in", "my games", folder: "my games") do |_folder, out, _dir|
      typed = Gem.win_platform? ? '"my games"' : 'my\ games'
      assert_includes out, "  cd #{typed}\n"
    end
  end

  # Each character a shell reads as more than a letter of a name, with the line each system's shell
  # reads as that one folder: PowerShell's on Windows, and a macOS or Linux shell's.
  FOLDERS_TO_QUOTE = [
    ["a,b", '"a,b"', "a,b"],
    ["a$b", "'a$b'", 'a\$b'],
    ["a`b", "'a`b'", 'a\`b'],
    ["it's $b", "'it''s $b'", %q(it\'s\ \$b)]
  ].freeze

  def test_the_next_steps_quote_each_character_a_shell_reads
    FOLDERS_TO_QUOTE.each do |folder, on_windows, elsewhere|
      project("checkers", "--in", folder, folder: folder) do |_written, out, _dir|
        assert_includes out, "  cd #{Gem.win_platform? ? on_windows : elsewhere}\n", folder
      end
    end
  end

  def test_the_next_steps_of_one_file_quote_it_the_same_way
    project("checkers", "--single-file", "--in", "my games", folder: "my games") do |_folder, out, _dir|
      typed = Gem.win_platform? ? '"my games/checkers.rb"' : 'my\ games/checkers.rb'
      assert_includes out, "  vblank run #{typed}\n  vblank build #{typed}"
    end
  end

  # With no folder named, each file's path would start at the top of the disk.
  def test_in_with_no_folder_is_refused
    Dir.mktmpdir do |dir|
      [["checkers", "--in", ""], ["checkers", "--single-file", "--in", ""]].each do |args|
        assert_match(/--in needs a folder/, refused(*args, dir: dir))
      end
      assert_empty Dir.children(dir)
    end
  end

  def test_writing_in_this_folder_says_so
    project("checkers", "--in", ".", folder: ".") do |_folder, out, _dir|
      assert_match(/Wrote the project in this folder\. Next:/, out)
      refute_match(/Wrote \.\.| cd /, out)
    end
  end

  def test_all_beside_another_console_is_refused_in_words
    Dir.mktmpdir do |dir|
      out = refused("checkers", "--consoles", "gba,all", dir: dir)

      assert_match(/"all" is every console.*alone/, out)
      refute_match(/no console named/, out)
      assert_empty Dir.children(dir)
    end
  end

  # A game titled OLD builds old.sfc, so a copy of an earlier build takes another name.
  def test_a_kept_copy_of_a_build_never_has_the_name_of_a_build
    %w[old OLD old-adventures].each do |name|
      project(name, "--consoles", "snes", folder: name) do |folder, _out, _dir|
        notes = COMMAND_PAGES.map { |file| File.read(File.join(folder, file)) }.join
        copies = notes.scan(/cp ([\w.\/-]+) ([\w.\/-]+)/)

        refute_empty copies, name
        copies.each { |from, to| refute from.casecmp?(to), "#{name}: cp #{from} #{to}" }
        refute_match(/(--beside|compare) build\/old\.sfc/i, notes, name)
      end
    end
  end

  # A reader runs the lines in order, so a line above the one that reads a copy makes it.
  def test_each_copy_of_an_earlier_build_is_made_before_it_is_read
    %w[gba ps1 dos].each do |console|
      project("checkers", "--consoles", console) do |folder, _out, _dir|
        COMMAND_PAGES.each do |file|
          text = File.read(File.join(folder, file))
          made = text =~ /cp build\/checkers\.\w+ build\/old\./
          read = text =~ /(--beside|compare) build\/old\./

          assert made && read && made < read, "#{file} for #{console}"
        end
      end
    end
  end

  # Everything a build writes is in build/ and what VBlank keeps is in .cache/, so a console
  # added later changes the game and nothing else the project ignores.
  def test_the_project_is_ready_for_a_console_added_later
    project("checkers") do |folder, _out, _dir|
      ignored = File.readlines(File.join(folder, ".gitignore"), chomp: true).reject { it.start_with?("#") || it.empty? }
      assert_equal %w[/build/ /.cache/], ignored
      readme = File.read(File.join(folder, "README.md"))
      assert_match(/two consoles or more.*need `--console NAME`/m, readme)
    end
  end

  def test_the_project_checks_each_console_of_the_game
    %w[gbc gba].each do |console|
      project("checkers", "--consoles", console) do |folder, _out, _dir|
        written = %w[Rakefile README.md AGENTS.md].to_h { |file| [file, File.read(File.join(folder, file))] }

        assert_includes written["Rakefile"], "VBlank::Testing::ConsolesTask", console
        %w[README.md AGENTS.md].each { |file| assert_includes written[file], "rake test:consoles", file }
      end
    end
  end

  def test_the_notes_for_an_ai_check_one_console_where_the_game_has_several
    { "gbc,ps1" => true, "gbc" => false }.each do |consoles, several|
      project("checkers", "--consoles", consoles) do |folder, _out, _dir|
        notes = File.read(File.join(folder, "AGENTS.md"))
        assert_equal several, notes.include?("CONSOLE=gbc bundle exec rake test:consoles"), consoles
      end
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

  # An AI with no notes on the look makes a flat game that happens to run on a PlayStation, so its
  # notes send it to the part of the page that says what one looks like.
  def test_the_notes_of_a_playstation_game_send_an_ai_to_what_one_looks_like
    project("checkers", "--consoles", "ps1") do |folder, _out, _dir|
      notes = File.read(File.join(folder, "AGENTS.md"))

      assert_includes notes, '"What a PlayStation game looks like" in `.claude/dsl/playstation.md`'
      assert_match(/3D scene.*camera/m, notes)
      refute_match(/draws? no 3D|far slower/, notes)
    end
    page = File.read(VBlank.root.join(".claude/dsl/playstation.md"))
    assert_match(/^## What a PlayStation game looks like$/, page)
  end

  # Given several consoles, an AI made the PlayStation's version alone 3D, where the person wanted
  # one look on all of them.
  def test_the_notes_of_a_game_for_the_playstation_and_others_ask_before_3d
    project("checkers", "--consoles", "gba,ps1") do |folder, _out, _dir|
      said = File.read(File.join(folder, "AGENTS.md"))

      refute_match(/The PlayStation game is a 3D scene/, said)
      assert_match(/look the same on each of its consoles/, said)
      assert_match(/ask the person before\s+you write any of it/, said)
      assert_match(/"Isometric".*do not ask for 3D/, said)
    end
  end

  def test_the_notes_of_a_game_with_no_playstation_say_nothing_of_a_3d_scene
    (VBlank::Console.kits.map(&:name) - %i[ps1]).each do |console|
      project("checkers", "--consoles", console.to_s) do |folder, _out, _dir|
        refute_match(/3D|camera|looks like/, File.read(File.join(folder, "AGENTS.md")), console.to_s)
      end
    end
  end

  # A game for the PlayStation and a console that draws no place has a flat screen to make too.
  def test_the_notes_name_the_consoles_of_the_game_that_draw_no_3d
    project("checkers", "--consoles", "gba,gbc,ps1,dos") do |folder, _out, _dir|
      notes = File.read(File.join(folder, "AGENTS.md"))

      said = notes.gsub(/\s+/, " ")
      assert_match(/Game Boy Color and DOS draw no 3D/, said)
      assert_match(/3D on the Game Boy Advance is far slower.*budgets are the PlayStation's alone/, said)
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

  # An AI that is not told of these writes them again in the game: a PNG writer, and a width for
  # each letter.
  def test_the_notes_name_what_writes_a_png_and_what_measures_words
    project("checkers") do |folder, _out, _dir|
      notes = File.read(File.join(folder, "AGENTS.md"))

      assert_includes notes, "`VBlank::Graphics::PNG.write`"
      assert_includes notes, "`text_width"
    end
  end

  # The notes of a person and of an AI send them on to the guides, which the installed gem holds.
  def test_the_notes_point_to_the_guides_in_the_gem
    project("checkers") do |folder, _out, _dir|
      %w[README.md AGENTS.md].each do |notes|
        said = File.read(File.join(folder, notes))
        assert_includes said, "guides/developing-a-game.md", notes
        assert_includes said, "bundle show vblank", notes
        said.scan(%r{guides/[\w-]+\.md}).each { |page| assert_path_exists VBlank.root.join(page).to_s }
      end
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
