# frozen_string_literal: true

require "pathname"
require_relative "../testing/approved_pictures"
require_relative "../testing/project_folder"
require_relative "../testing/waiting_picture"

module VBlank
  class CLI < Thor
    # `vblank approve`: shows a person each new or changed picture that a test run left waiting
    # (Testing::WaitingPicture), and keeps the ones they say yes to (Testing::ApprovedPictures).
    #
    # It is for a person alone, since a test that an AI can approve for itself checks nothing: it
    # asks at a terminal, with no option that answers for them, and not in a shell that an AI tool
    # started, where the tool could make a terminal of its own.
    class Approve
      # What the tools that run an AI set in the environment of the shells they start.
      AI_SHELL_MARKS = %w[CLAUDECODE AI_AGENT CURSOR_AGENT GEMINI_CLI CODEX_SANDBOX].freeze

      # Where the pictures shown are written, apart from the tests' folders, which a test run
      # writes into while a question is open.
      SHOWN_FOLDER = "build/approve"

      # The files a game is made of, by ending. A picture taken before one of them changed can
      # be old.
      SOURCE_ENDINGS = %w[rb png bmp gif jpg jpeg wav mid ase aseprite json csv yml yaml txt ttf bdf].freeze

      # The gray between two pictures of different sizes, and under the shorter one.
      GAP_COLOR = 0x4210
      GAP_WIDTH = 4

      # Asked once, as this file loads: a Ractor cannot ask.
      WINDOWS = Gem.win_platform?

      # One waiting file and the bytes read from it, which are what its question is about. Two
      # files of one screen can pack it differently.
      Source = Data.define(:waiting, :bytes)

      # One screen waiting under a name, from the test or the tests that took it.
      Choice = Data.define(:picture, :sources) do
        def bytes = sources.first.bytes

        def tests = sources.map { |source| source.waiting.test }.uniq
      end

      # Opens the picture at +path+, from +root+, in the program this computer shows pictures
      # with. The path is one VBlank made, of letters no shell reads apart.
      def self.open_picture(path, root)
        command = if WINDOWS
                    ["cmd", "/c", "start", "", path.tr("/", "\\")]
                  elsif RbConfig::CONFIG["host_os"].include?("darwin")
                    ["open", path]
                  else
                    ["xdg-open", path]
                  end
        Process.detach(Process.spawn(*command, chdir: root, out: File::NULL, err: File::NULL))
      rescue SystemCallError
        nil # the path is on the screen, for the person to open
      end

      # +root+ is the project's folder, or a folder inside it.
      # +keep_pictures_in+, a folder as a person wrote it, sets where the project keeps its
      # approved pictures, and then nothing is asked.
      def initialize(root: ".", input: $stdin, out: $stdout, env: ENV, viewer: nil, keep_pictures_in: nil)
        @keep_pictures_in = keep_pictures_in
        project = Testing::ProjectFolder.holding(root) if File.directory?(root)
        # Where it moved up to the project, the paths it prints are whole.
        @moved_to_project = !project.nil? && !File.identical?(project, root)
        @root = @moved_to_project ? project : root
        @input = input
        @out = out
        @env = env
        @viewer = viewer || ->(path) { Approve.open_picture(path, @root) }
        @store = Testing::ApprovedPictures.new(File.join(@root, Testing::ApprovedPictures::FOLDER))
        @project = Testing::ProjectFolder.new(@root)
      end

      def run
        refuse_ai_shell!
        refuse_no_terminal! unless @keep_pictures_in
        raise Thor::Error, "There is no folder #{@root}." unless File.directory?(@root)

        refuse_file_for_pictures_folder!
        return set_pictures_folder if @keep_pictures_in

        approved, refused = ask_about_each(waiting_by_picture)
        @out.puts "Approved #{approved}, not approved #{refused}." if approved + refused > 0
        report_unnamed_pictures
      rescue Interrupt
        @out.puts "\nStopped. Nothing more was approved."
      rescue SystemCallError => e
        raise Thor::Error, "`vblank approve` could not read or write a file: #{visible(e.message)}"
      end

      private

      def set_pictures_folder
        setting = pictures_folder_setting(@keep_pictures_in)
        copied = @store.keep_pictures_in(setting)
        print_where_pictures_are(setting)
        @out.puts "They were copied: the ones in the old folder are still there." if copied
      rescue Testing::ApprovedPictures::OtherPictureThere => e
        raise Thor::Error, "#{visible(shown_path(e.path))} already holds a different picture. Nothing changed. " \
                           "Give another folder, or remove that file if it is old."
      rescue Testing::ApprovedPictures::PictureNotHere => e
        raise Thor::Error, "The approved picture #{visible(shown_path(e.path))} is not on this computer, or it " \
                           "is not the one a person approved. Nothing changed. Run this on a computer that has " \
                           "the approved pictures."
      end

      def print_where_pictures_are(setting)
        own = "#{Testing::ApprovedPictures::FOLDER}/"
        unless setting
          return @out.puts("The approved pictures are now kept in #{own}. Commit #{own}, the pictures too.")
        end

        @out.puts "The approved pictures are now kept in #{visible(setting)}. Commit " \
                  "#{own}#{Testing::ApprovedPictures::LIST_FILE}, which names it."
        return if Testing::ApprovedPictures.whole_path?(setting)

        @out.puts "That folder is in the project. If the pictures must not be committed, add it to .gitignore."
      end

      # The folder as the list keeps it, so that it means the same in every clone: from the
      # project where it is inside it, and from the home folder where it is in that. A folder
      # outside the project holds more than one game, so this one's goes in a folder of the
      # project's name below it. Nil for test/pictures/.
      def pictures_folder_setting(given)
        project = File.expand_path(@root)
        folder = expand_pictures_folder(given, project)
        pictures = File.join(project, Testing::ApprovedPictures::FOLDER)
        return if folder == pictures || File.identical?(folder, pictures)

        inside = path_below(folder, project)
        if inside
          refuse_project_for_pictures!(given) if inside.empty?
          return inside == Testing::ApprovedPictures::FOLDER ? nil : inside
        end

        own = File.basename(project)
        folder = File.join(folder, own) unless File.basename(folder) == own
        refuse_project_for_pictures!(given) if path_below(folder, project)
        from_home = path_below(folder, @env["HOME"] || Dir.home)
        from_home ? "~/#{from_home}" : folder
      end

      def expand_pictures_folder(given, project)
        File.expand_path(given, project)
      rescue ArgumentError # `~name` of a user this computer does not have
        raise Thor::Error, "There is no home folder for #{visible(given)}. Give a path from the project's folder, " \
                           "a whole path, or one that starts with ~."
      end

      def refuse_project_for_pictures!(given)
        raise Thor::Error, "#{visible(given)} would put the pictures in the project's own folder, or make the " \
                           "project's folder their folder. Give another folder."
      end

      # +path+ from the folder +base+ ("" for +base+ itself), or nil where it is not in it. The
      # folders are compared as files, so that a link or other capitals name the same one.
      def path_below(path, base)
        existing = Pathname.new(path).ascend.find(&:exist?) or return
        real = existing.realpath.join(Pathname.new(path).relative_path_from(existing))
        above = real.ascend.find { |at| File.identical?(at.to_s, base) } or return
        real == above ? "" : real.relative_path_from(above).to_s
      end

      def refuse_ai_shell!
        return unless AI_SHELL_MARKS.any? { |mark| !@env[mark].to_s.empty? }

        raise Thor::Error, "This shell is an AI tool's. Open a terminal of your own, and run `vblank approve` there."
      end

      def refuse_no_terminal!
        return if @input.tty? && @out.tty?

        mintty = WINDOWS && @env["MSYSTEM"]
        raise Thor::Error, "`vblank approve` asks a person about each picture, so it needs a terminal. Open a " \
                           "terminal and run `vblank approve` there, with no pipe." \
                           "#{' In Git Bash, use PowerShell or Windows Terminal in its place.' if mintty}"
      end

      def refuse_file_for_pictures_folder!
        folder = Testing::ApprovedPictures::FOLDER
        taken = ["test", folder].find do |part|
          path = File.join(@root, part)
          File.exist?(path) && !File.directory?(path)
        end
        return unless taken

        raise Thor::Error, "#{taken} is a file. `vblank approve` keeps the approved pictures in the folder " \
                           "#{folder}/. Move the file, then run `vblank approve` again."
      end

      # The waiting pictures, by [console, name], in that order.
      def waiting_by_picture
        Testing::WaitingPicture.all_under(@root).group_by { |picture| [picture.console, picture.name] }.sort.to_h
      end

      # Asks about each picture, and gives how many were approved and how many were not.
      def ask_about_each(waiting)
        answers = []
        waiting.each_key.with_index(1) do |(console, name), number|
          answers << ask_about(console, name, "Picture #{number} of #{waiting.size}")
          break if answers.last == :stopped
        end
        @out.puts "Stopped. Nothing more was approved." if answers.last == :stopped
        if answers.compact.empty?
          @out.puts "No picture waits. Run the tests first: they leave each new or changed picture for this."
        end
        [answers.count(:approved), answers.count(:refused)]
      end

      # One picture, asked again for as long as it changes under the question. Gives :approved,
      # :refused, :stopped, or nil where there was nothing to ask.
      def ask_about(console, name, count)
        loop do
          kept = @store.look_up(console, name)
          choices = read_choices(console, name, kept)
          return if choices.empty?

          show(console, name, count, kept, choices)
          picked = ask_which(console, name, choices.size)
          return picked if picked == :stopped || picked == :refused

          choice = choices.fetch(picked)
          unless unchanged?(choice)
            @out.puts "The waiting picture changed while the question was open. Here it is again."
            next
          end
          approve(console, name, choice, choices)
          return :approved
        end
      end

      # The screens that wait under one name and are not the approved one, the newest first: one
      # for each screen, however many tests took it.
      def read_choices(console, name, kept)
        approved = decode_picture(kept.bytes) if kept.state == :approved
        pictures = Testing::WaitingPicture.all_under(@root)
                                          .select { |one| one.console == console && one.name == name }
        choices = []
        pictures.each do |waiting|
          bytes = read_waiting(waiting)
          picture = bytes && decode_picture(bytes)
          next print_unreadable(waiting) unless picture
          next waiting.remove if approved == picture
          next waiting.remove if kept.state == :missing && @store.approved_screen?(console, name, bytes)

          source = Source.new(waiting: waiting, bytes: bytes)
          same = choices.index { |choice| choice.picture == picture }
          if same
            choices[same] = choices[same].with(sources: [*choices[same].sources, source])
          else
            choices << Choice.new(picture: picture, sources: [source])
          end
        end
        choices
      end

      # One file that cannot be read must not stop the others.
      def read_waiting(waiting)
        File.binread(waiting.path)
      rescue SystemCallError
        nil
      end

      def decode_picture(bytes)
        Graphics::PNG.decode(bytes)
      rescue Graphics::PNG::Unreadable
        nil
      end

      def print_unreadable(waiting)
        @out.puts "#{visible(shown_path(waiting.path))} cannot be read. Run the tests again to take it again."
      end

      def show(console, name, count, kept, choices)
        @out.puts
        approved = decode_picture(kept.bytes) if kept.state == :approved
        elsewhere = kept.state == :none ? @store.consoles(name) - [console] : []
        @out.puts "#{count}: #{name} (#{console}), #{change_description(console, kept, approved, elsewhere, choices)}"
        if %i[unapproved missing].include?(kept.state)
          @out.puts "  #{unapproved_line(kept, shown_path(@store.path(console, name)))}"
        end
        if choices.size > 1
          @out.puts "  #{choices.size} tests took this picture, and their screens differ. Each needs a name of its own."
        end
        choices.each.with_index(1) do |choice, at|
          path = write_shown(console, name, choices.size > 1 ? ".#{at}" : "", approved, choice.picture)
          @out.puts "  #{at}" if choices.size > 1
          print_sources(choice)
          print_other_tests(kept, choice)
          @out.puts "  Look    #{@moved_to_project ? File.join(@root, path) : path}"
          @viewer.call(path)
        end
        print_what_is_shown(approved, choices) if approved
      end

      def unapproved_line(kept, path)
        return "#{path} is a picture that no person approved." unless kept.state == :missing
        return "#{path} is not there." unless @store.custom_pictures_folder

        "The approved picture is not on this computer, so the difference cannot be shown. It was looked for " \
          "at #{path}."
      end

      def print_what_is_shown(approved, choices)
        what = if choices.all? { |choice| same_size?(approved, choice.picture) }
                 "the approved one, the new one and the difference"
               else
                 "the approved one and the new one"
               end
        @out.puts "  The picture shows #{what}, left to right."
      end

      def same_size?(one, other) = one.width == other.width && one.height == other.height

      def change_description(console, kept, approved, elsewhere, choices)
        # A picture kept somewhere else and not on this computer is still the approved one.
        return "changed" if kept.state == :missing && @store.custom_pictures_folder

        unless approved
          return "new" if elsewhere.empty?

          return "approved for #{elsewhere.join(' and ')}, not yet for #{console}"
        end

        picture = choices.first.picture
        return "changed" if choices.size > 1

        unless same_size?(approved, picture)
          return "changed: it was #{approved.width} by #{approved.height}, and is #{picture.width} by #{picture.height}"
        end

        differing = differing_places(approved, picture).size
        "changed: #{differing} of #{picture.pixels.size} pixels #{differing == 1 ? 'differs' : 'differ'}"
      end

      def print_sources(choice)
        choice.sources.map(&:waiting).each do |waiting|
          @out.puts "  Test    #{visible(waiting.test)}"
          @out.puts "  #{visible(waiting.after)}" if waiting.after
          @out.puts "  Taken   #{waiting.taken_at.strftime('%Y-%m-%d %H:%M')}"
          unless @project.holds_test?(waiting.test)
            @out.puts "  Careful: this test is not in the project's files. If you renamed or removed it, this " \
                      "picture is old."
          end
          newer = game_file_newer_than(waiting.taken_at)
          if newer
            @out.puts "  Careful: #{visible(newer)} changed after this picture was taken, so it can be old. " \
                      "Run the tests again first."
          end
        end
      end

      # The tests whose screen the approved picture is, where the screen asked about is another
      # test's: one name for two screens.
      def print_other_tests(kept, choice)
        return if kept.tests.intersect?(choice.tests)

        kept.tests.select { |test| @project.holds_test?(test) }.each do |test|
          @out.puts "  Also    #{visible(test)} uses this name too, and the approved picture is from it. If both " \
                    "screens are right, give each a name of its own."
        end
      end

      # +text+ from a file, with what a terminal would obey written out: it must not hide or
      # redraw what the person reads.
      def visible(text)
        text.scrub.gsub(/[\p{Cc}\p{Cf}]/) { |char| char == "\e" ? "\\e" : format("\\u%04X", char.ord) }
      end

      # The newest of the game's files where it is newer than +time+, or nil.
      def game_file_newer_than(time)
        # A game's own pictures folder in the project holds screens, not the game.
        set = @store.custom_pictures_folder
        files = @project.files(SOURCE_ENDINGS)
        files = files.reject { |file| file.start_with?("#{set}/") } if set
        newest = files.max_by { |file| File.mtime(File.join(@root, file)) }
        newest if newest && File.mtime(File.join(@root, newest)) > time
      end

      def differing_places(approved, picture)
        picture.pixels.each_index.reject { |at| picture.pixels[at] == approved.pixels[at] }
      end

      # Writes what the person looks at for one screen, and gives its path from the project's
      # folder: the new screen alone, or beside the approved one with the difference.
      def write_shown(console, name, number, approved, picture)
        path = "#{SHOWN_FOLDER}/#{name}.#{console}#{number}.png"
        file = File.join(@root, path)
        FileUtils.mkdir_p(File.dirname(file))
        if !approved
          write_twice_as_large(file, picture)
        elsif same_size?(approved, picture)
          Playthroughs::Comparison::ScreenPair.new(first: approved.pixels, second: picture.pixels,
                                                   differing: differing_places(approved, picture),
                                                   width: picture.width).write_side_by_side(file)
        else
          write_twice_as_large(file, two_side_by_side(approved, picture))
        end
        path
      end

      # Two pictures of different sizes in one, which has no difference to show.
      def two_side_by_side(left, right)
        height = [left.height, right.height].max
        rows = (0...height).flat_map do |y|
          picture_row(left, y) + Array.new(GAP_WIDTH, GAP_COLOR) + picture_row(right, y)
        end
        Graphics::PNG::Decoded.new(width: left.width + GAP_WIDTH + right.width, height: height, pixels: rows)
      end

      def picture_row(picture, y)
        y < picture.height ? picture.pixels[y * picture.width, picture.width] : Array.new(picture.width, GAP_COLOR)
      end

      # A screen at its own size is a postage stamp on a monitor.
      def write_twice_as_large(file, picture)
        rows = picture.pixels.each_slice(picture.width).flat_map do |row|
          [row.flat_map { |color| [color, color] }] * 2
        end
        Graphics::PNG.write(file, width: picture.width * 2, height: rows.size, pixels: rows.flatten)
      end

      # The person's answer: the place of the screen chosen among +count+, :refused, or :stopped
      # where there are no more answers.
      def ask_which(console, name, count)
        choices = count == 1 ? "y/n" : "#{(1..count).to_a.join('/')}/n"
        question = count == 1 ? "Approve #{name} for #{console}?" : "Approve which one for #{name} on #{console}?"
        loop do
          discard_typed_ahead
          @out.print "#{question} [#{choices}] "
          line = @input.gets or return :stopped
          answer = line.strip.downcase
          return :refused if %w[n no].include?(answer)
          return 0 if count == 1 && %w[y yes].include?(answer)
          return answer.to_i - 1 if count > 1 && (1..count).map(&:to_s).include?(answer)
        end
      end

      # A key pressed before a question was on the screen is not an answer to it. The library
      # that does it is loaded here, at a real terminal alone.
      def discard_typed_ahead
        return unless @input.is_a?(IO)

        require "io/console"
        @input.iflush
      rescue SystemCallError
        nil
      end

      # Whether every waiting file of +choice+ still holds the bytes that were read from it.
      def unchanged?(choice)
        choice.sources.all? do |source|
          File.file?(source.waiting.path) && File.binread(source.waiting.path) == source.bytes
        end
      end

      def approve(console, name, choice, choices)
        begin
          @store.approve(console, name, choice.bytes, date: Time.now.strftime("%Y-%m-%d"), tests: choice.tests)
        rescue SystemCallError => e
          raise Thor::Error, "The picture could not be saved: #{visible(e.message)}. Nothing changed. Make sure " \
                             "that #{pictures_folders} and the files in it can be written, then " \
                             "run `vblank approve` again."
        end
        choices.each { |one| one.sources.each { |source| source.waiting.remove } }
        @out.puts "Approved: #{shown_path(@store.path(console, name))}"
        (choices - [choice]).flat_map(&:tests).each do |test|
          @out.puts "#{visible(test)} takes another screen under this name, and fails until it has a name of its own."
        end
      end

      def pictures_folders
        folder = "#{Testing::ApprovedPictures::FOLDER}/"
        set = @store.custom_pictures_folder
        set ? "#{folder}, #{visible(set)}" : folder
      end

      # Approved pictures no test file writes the name of, as after a check was renamed or
      # removed. They are only listed: a name a test works out as it runs is not found here.
      def report_unnamed_pictures
        # Read as bytes: a file of a project need not be UTF-8.
        tests = Dir.glob("test/**/*.rb", base: @root).map { |file| File.join(@root, file) }
                   .select { |file| File.file?(file) }.map { |file| File.binread(file) }
        unnamed = @store.names.reject do |_, name|
          tests.any? { |text| text.match?(/:"?#{Regexp.escape(name.b)}"?(?![A-Za-z0-9_?!=])/n) }
        end
        return if unnamed.empty?

        @out.puts "\nNo test file writes the names of these approved pictures. If a check was renamed or removed, " \
                  "delete the picture and its line in #{Testing::ApprovedPictures::FOLDER}/" \
                  "#{Testing::ApprovedPictures::LIST_FILE}:"
        unnamed.each { |console, name| @out.puts "  #{visible(shown_path(@store.path(console, name)))}" }
      end

      def shown_path(path) = @moved_to_project ? path : path.delete_prefix("#{@root}/").delete_prefix("./")
    end
  end
end
