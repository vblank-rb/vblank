# frozen_string_literal: true

require "fileutils"
require "zlib"
require "rbconfig"
require_relative "replay_command"

module VBlank
  module Testing
    # What a failed play (Testing::Play) adds to its failure, and the folder it writes: a picture of
    # the screen, the presses so far as a tape, the whole state of the game, and the save it powered
    # on with where it had one. A play that takes a picture no person has approved leaves it in the
    # same folder (WaitingPicture).
    class PlayReport
      FOLDER = "build/test"
      SCREEN_FILE = "screen.png"
      TAPE_FILE = "play.tape"
      STATE_FILE = "state.txt"
      START_SAVE_FILE = "start.sav"
      CONSOLE_SCREEN_FILE = "console.png"
      FILES = [SCREEN_FILE, TAPE_FILE, STATE_FILE, START_SAVE_FILE, CONSOLE_SCREEN_FILE].freeze

      # How many of the last steps and how many variables a failure shows. All are in the folder.
      STEPS_SHOWN = 30
      VARIABLES_SHOWN = 6

      # A line of a backtrace under one of these belongs to VBlank, a gem or Ruby, not to the test.
      LIBRARY = File.expand_path("../..", __dir__).freeze
      RUBY_HOME = RbConfig::TOPDIR.dup.freeze
      GEM_FOLDERS = Ractor.make_shareable(Gem.path.map { |path| "#{File.expand_path(path)}/" })

      # The longest path Windows takes, and what stands beside a test's name in the longest path of
      # its report. A name that would pass it is cut, and one is never longer than LONGEST_NAME.
      LONGEST_PATH = 259
      PATH_BESIDE_NAME = "/#{FOLDER}//play-999/#{SCREEN_FILE}".length
      LONGEST_NAME = 120
      NAME_CHECKSUM_LENGTH = 9 # a hyphen and eight digits

      # The file of Testing::Play, whose outermost frame is the test's own line that says `play`.
      PLAY_FILE = File.expand_path("play.rb", __dir__).freeze

      # Is +line+ of a backtrace one of VBlank's, a gem's or Ruby's, and not the test's?
      def self.library_line?(line)
        line.start_with?("#{LIBRARY}/", RUBY_HOME, "<internal:", *GEM_FOLDERS)
      end

      # +place+ is the play's place among the plays of its test, from 1, and +console+ the console
      # it is checked on, whose reports have folders of their own, or nil.
      def initialize(test_class:, test_name:, place:, console: nil)
        @test_class = test_class.to_s
        @test_name = test_name.to_s
        @place = place
        @console_ending = console ? "-#{console}" : ""
      end

      # The folder of this play, from the folder the tests run in: the test's own, and inside it one
      # for each play after the first.
      def folder = @place == 1 ? test_folder : "#{test_folder}/play-#{@place}"

      # The pictures that an earlier run of this test left waiting, each path with its bytes,
      # read before they are removed.
      def waiting_pictures_left(project = "")
        folders = [test_folder, "#{project}#{test_folder}"].uniq
        paths = folders.flat_map do |folder|
          patterns = ["*#{WaitingPicture::PICTURE_ENDING}", "play-*/*#{WaitingPicture::PICTURE_ENDING}"]
          Dir.glob(patterns, base: folder).map { |file| "#{folder}/#{file}" }
        end
        paths.select { |path| File.file?(path) }.to_h { |path| [path, File.binread(path)] }
      end

      # Removes what an earlier run of this test left, in the folders of every play of it, so that
      # a report or a waiting picture there is always of the last run. Only this test's own folder
      # is looked at, and a folder holding anything else is kept. +project+ is where the run
      # leaves its waiting pictures, "" for the folder the tests run in.
      def remove_earlier_reports(project = "")
        [test_folder, "#{project}#{test_folder}"].uniq.each { |folder| remove_reports_in(folder) }
      end

      # +error+ with the report under its words, or nil where the report cannot be put into it:
      # the report is then printed beside it, and the caller raises +error+ as it came. Nothing
      # that goes wrong here takes the place of the test's own error. +playing+ is the
      # ImmediatePlaying it stopped, of +game+, and +start+ the save it powered on with
      # (PlaySaves::Start), nil for none.
      def failure_of(error, playing, game, start = nil)
        report = report_of(error, playing, game, start)
        failure = error.exception("#{error.message.chomp}\n#{report}")
        failure.message.include?(report) ? failure : print_beside(report)
      rescue StandardError => e
        print_beside(report || "(The report of this play could not be made: #{e.class}: #{e.message})")
      end

      private

      def remove_reports_in(own)
        return unless File.directory?(own)

        later = Dir.children(own).grep(/\Aplay-\d+\z/).map { |child| "#{own}/#{child}" }
        [*later, own].each do |earlier|
          FILES.each { |file| FileUtils.rm_f(File.join(earlier, file)) }
          Dir.glob(WaitingPicture::FILE_PATTERNS, base: earlier).each { |file| FileUtils.rm_f(File.join(earlier, file)) }
          Dir.rmdir(earlier) if File.directory?(earlier) && Dir.empty?(earlier)
        end
      end

      def print_beside(report)
        $stderr.puts "The report of the failed play:", report
        nil
      end

      def test_folder = "#{FOLDER}/#{folder_name}#{@console_ending}"

      # The test's name as a folder's. Where letters had to be changed or cut, or where two names
      # could differ only in a capital, which Windows does not tell apart, a checksum of the true
      # name is on the end, so no two tests share a folder.
      def folder_name
        true_name = "#{@test_class}-#{@test_name}"
        safe = true_name.gsub(/[^A-Za-z0-9_-]+/, "_")
        room = [LONGEST_NAME, LONGEST_PATH - Dir.pwd.length - PATH_BESIDE_NAME].min - @console_ending.length
        return safe if safe == true_name && safe.length <= room && !@test_name.match?(/[A-Z]/)

        "#{safe[0, [room - NAME_CHECKSUM_LENGTH, 0].max]}-#{format('%08x', Zlib.crc32(true_name))}"
      end

      # The steps and the state need no folder, so they are in the report even where the folder
      # cannot be written.
      def report_of(error, playing, game, start)
        state = playing.game.game_state
        unwritten = write_files(playing, state, start)
        shown = variables_shown(playing.game, state)
        saved = "#{folder}/#{START_SAVE_FILE}" if start && !unwritten
        files = if unwritten
                  ["State   #{shown}".rstrip,
                   *(PlaySaves.report_lines(start, nil) if start),
                   "Files   The screen, the tape and the state could not be written: #{unwritten}"]
                else
                  ["State   #{shown}(all of it: #{folder}/#{STATE_FILE})",
                   "Screen  #{folder}/#{SCREEN_FILE}",
                   *(PlaySaves.report_lines(start, saved) if start),
                   ReplayCommand.new(game, "#{folder}/#{TAPE_FILE}", playing.program, save: saved).to_s]
                end
        ["at #{place_of(error, playing)}", "", *step_lines(playing.steps), *files].join("\n")
      end

      # Writes the play's files, and gives nil, or why they could not be written.
      def write_files(playing, state, start)
        FileUtils.mkdir_p(folder)
        start&.image&.write_sav("#{folder}/#{START_SAVE_FILE}")
        playing.game.screenshot("#{folder}/#{SCREEN_FILE}")
        playing.played.tape.write("#{folder}/#{TAPE_FILE}")
        File.write("#{folder}/#{STATE_FILE}", state_as_text(state))
        nil
      rescue SystemCallError, IOError => e
        "#{e.class}: #{e.message}"
      end

      # The test's lines the error went through, the innermost first, and where the playing stood.
      # An error the game stopped with has only the game's own lines, so it is placed by the line
      # that wrote the step it stopped in.
      def place_of(error, playing)
        lines = playing.game_stopped_by?(error) ? playing.steps.last.written_at : error.backtrace.to_a
        inside = lines.take(lines.rindex { |line| line.start_with?(PLAY_FILE) } || lines.size)
        own = inside.reject { |line| PlayReport.library_line?(line) }.filter_map { |line| line[/\A(.+?:\d+)(?::|\z)/, 1] }
        places = own.map { |line| line.delete_prefix("#{Dir.pwd}/") }.uniq.join(", from ")
        step = playing.steps.empty? ? "before any step" : "after step #{playing.steps.size}"
        [places, step, "frame #{playing.frames_played}"].reject(&:empty?).join(", ")
      end

      def step_lines(steps)
        return [] if steps.empty?

        shown = steps.last(STEPS_SHOWN)
        earlier = steps.size - shown.size
        width = shown.map { |step| step.words.size }.max
        rows = shown.each.with_index(earlier + 1).map do |step, number|
          "#{number.to_s.rjust(3)}  #{step.words.ljust(width)}  #{frames_of(step)}"
        end
        rows.unshift("     (#{earlier} steps before these)") if earlier.positive?
        rows.map.with_index { |row, index| "#{index.zero? ? 'Steps ' : '      '}#{row}" }
      end

      def frames_of(step)
        return "frame #{step.last_frame}" if step.last_frame <= step.first_frame

        "frames #{step.first_frame}-#{step.last_frame}"
      end

      # The variables the test asked the game for, in the order it first did, or where it asked for
      # none, the first of the game's own.
      def variables_shown(game, state)
        vars = state[:vars]
        names = game.names_asked & vars.keys
        names = vars.keys.reject { |name| name.start_with?("_") } if names.empty?
        return "" if names.empty?

        "#{names.first(VARIABLES_SHOWN).map { |name| "#{name} #{vars[name]}" }.join('   ')}   "
      end

      def state_as_text(state)
        lines = state[:vars].map { |name, value| "  #{name}: #{value}" }
        lists = state[:lists].map { |name, items| "  #{name}: #{items}" }
        pools = state[:pools].flat_map do |name, fields|
          fields.map { |field, values| "  #{name}.#{field}: #{values}" }
        end
        { "Variables" => lines, "Lists" => lists, "Pools" => pools }
          .reject { |_, of_kind| of_kind.empty? }
          .flat_map { |heading, of_kind| [heading, *of_kind] }.join("\n") << "\n"
      end
    end
  end
end
