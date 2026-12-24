# frozen_string_literal: true

module VBlank
  module Messages
    # A program that VBlank runs and does not carry: what it is for, the version needed, how to
    # ask it its version, and how to get it on each system. A command asks for one before the
    # work that needs it, so it stops at once, in these words, where the program is not there,
    # does not run, or is the wrong version.
    #
    #--
    # Must stay loadable alone: zig.rb and node.rb, which a game's Rakefile loads, require it.
    #++
    OutsideProgram = Data.define(:name, :needed, :commands, :version_switch, :version_start, :oldest_major,
                                 :with_mise, :on_mac, :on_linux, :on_windows)

    class OutsideProgram
      # Raised where a program cannot be used. The message says what is wrong and how to get it.
      class Unusable < StandardError; end

      # A program looked for: the +path+ of the command found, the +version+ it gave, and what is
      # wrong with it, nil for nothing: :missing, :broken (it is there and does not run) or :wrong
      # (it is not a version that will do).
      Found = Data.define(:program, :path, :version, :fault) do
        def usable? = fault.nil?
        def missing? = fault == :missing

        # What is wrong, in a sentence.
        def complaint
          name = program.name
          case fault
          when :missing then "#{name} was not found."
          when :broken then "#{name} does not work: `#{command} #{program.version_switch}` failed."
          when :wrong then "The #{name} installed is #{version}."
          end
        end

        # The word that runs the command found, as a person types it.
        def command = File.basename(path, ".*")
      end

      # On Windows a program is a file with an ending (zig.exe). Read once as the file loads.
      ON_WINDOWS = Gem.win_platform?

      # Which system this is, for how to install: :windows, :mac or :linux. Read once too.
      SYSTEM = if ON_WINDOWS then :windows
               elsif RUBY_PLATFORM.include?("darwin") then :mac
               else :linux
               end

      # How long a program has to answer its version before it counts as one that does not run.
      VERSION_SECONDS = 20

      # The program in the folders of +search_path+ (a PATH's), asked its version. Where one of
      # +commands+ does not run, the next is tried: the program is :broken only where none runs.
      def find(search_path = ENV.fetch("PATH", ""), seconds: VERSION_SECONDS)
        broken = nil
        commands.each do |command|
          path = path_in(search_path, command) or next
          version = version_at(path, seconds)
          return Found.new(self, path, version, (:wrong unless needed_version?(version))) if version

          broken ||= Found.new(self, path, nil, :broken)
        end
        broken || Found.new(self, nil, nil, :missing)
      end

      # Like #find, where only a program that can be used will do: Unusable otherwise.
      def find!(search_path = ENV.fetch("PATH", ""))
        found = find(search_path)
        return found if found.usable?

        why = " To see why it fails, run `#{found.command} #{version_switch}`." if found.fault == :broken
        raise Unusable, "#{found.complaint} #{needed}#{why} #{how_to_get} Then run the command again."
      end

      # How to install it: with mise where it can, and on +system+ (:windows, :mac or :linux).
      def how_to_get(system = SYSTEM)
        on_system = case system
                    when :windows then "on Windows, run `#{on_windows}`."
                    when :mac then "on a Mac, run `#{on_mac}`."
                    when :linux then "on Linux, #{on_linux}."
                    end
        [("To install #{name} with mise, run `#{with_mise}` in the project's folder." if with_mise),
         "To install #{name} #{on_system}"].compact.join(" ")
      end

      # The path of +command+ in the folders of +search_path+, or nil.
      private def path_in(search_path, command)
        folders = search_path.split(File::PATH_SEPARATOR).reject(&:empty?)
        paths = folders.product(file_names(command)).map { |folder, file| File.join(folder, file) }
        paths.find { |path| File.file?(path) && File.executable?(path) }
      end

      # The file names the program +command+ can have. On Windows they end as PATHEXT lists
      # (.exe, .cmd and so on).
      private def file_names(command)
        return [command] unless ON_WINDOWS

        [command, *ENV.fetch("PATHEXT", ".EXE").split(";").map { |ending| command + ending.downcase }]
      end

      # The first line the program at +path+ prints of its version, or nil where it does not run
      # or has not answered in +seconds+, when the process started for it is stopped. What it
      # prints when it fails is not shown: it can name the wrong thing to do.
      private def version_at(path, seconds)
        IO.pipe do |reader, writer|
          pid = Process.spawn(path, version_switch, in: File::NULL, out: writer, err: File::NULL)
          writer.close
          printed = Thread.new { reader.read }
          ended = Process.detach(pid)
          if ended.join(seconds) && printed.join(seconds)
            printed.value.strip.lines.first&.strip if ended.value.success?
          else
            # A program it started can still hold the pipe open, so the read is stopped too.
            Process.kill(:KILL, pid) if ended.alive?
            ended.join
            printed.kill.join
            nil
          end
        end
      rescue SystemCallError
        nil
      end

      private def needed_version?(version)
        return version.start_with?(version_start) if version_start

        oldest_major.nil? || version.delete_prefix("v").to_i >= oldest_major
      end

      # Builds a game as C. It is the zig the C is written against: the SDL package the desktop
      # build fetches wants this one too, and zig changes enough between versions that "whatever
      # is installed" is not a promise anybody could keep.
      ZIG = Ractor.make_shareable(new(
                                    name: "zig", needed: "This needs zig 0.17, which builds the game as C.",
                                    commands: %w[zig], version_switch: "version", version_start: "0.17.",
                                    oldest_major: nil, with_mise: "mise use zig@0.17.0", on_mac: "brew install zig",
                                    on_linux: "get it from https://ziglang.org/download/",
                                    on_windows: "winget install zig.zig --version 0.17.1"
                                  ))

      # Plays a game as JavaScript without a browser. The runtime uses nothing newer than what
      # node 18 carries.
      NODE = Ractor.make_shareable(new(
                                     name: "node", needed: "This needs node 18 or later, which runs the game as JavaScript.",
                                     commands: %w[node], version_switch: "--version", version_start: nil,
                                     oldest_major: 18, with_mise: "mise use node@lts", on_mac: "brew install node",
                                     on_linux: "get it from https://nodejs.org/en/download/",
                                     on_windows: "winget install OpenJS.NodeJS.LTS"
                                   ))

      # Writes a film's video.
      FFMPEG = Ractor.make_shareable(new(
                                       name: "ffmpeg", needed: "This needs ffmpeg, which writes the video.",
                                       commands: %w[ffmpeg], version_switch: "-version", version_start: nil,
                                       oldest_major: nil, with_mise: nil, on_mac: "brew install ffmpeg",
                                       on_linux: "run `sudo apt install ffmpeg`",
                                       on_windows: "winget install Gyan.FFmpeg"
                                     ))

      # Reads pictures and draws a film's words. ImageMagick 7 is `magick`; 6, which Linux machines
      # still ship, is `convert`. Windows has a `convert.exe` of its own that changes a disk's
      # format, so only `magick` is looked for there.
      IMAGEMAGICK = Ractor.make_shareable(new(
                                            name: "ImageMagick", needed: "This needs ImageMagick, which reads pictures.",
                                            commands: ON_WINDOWS ? %w[magick] : %w[magick convert],
                                            version_switch: "-version", version_start: nil, oldest_major: nil,
                                            with_mise: nil, on_mac: "brew install imagemagick",
                                            on_linux: "run `sudo apt install imagemagick`",
                                            on_windows: "winget install ImageMagick.ImageMagick"
                                          ))
    end
  end
end
