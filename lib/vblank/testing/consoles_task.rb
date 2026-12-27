# frozen_string_literal: true

require "json"
require "rake"
require "rake/tasklib"
require "tmpdir"
require_relative "../console/description"
require_relative "../console/kit" # which names its parts and loads none of them
require_relative "lowering"
require_relative "test_task"

module VBlank
  module Testing
    # `rake test:consoles`: a game's own tests, their plays checked on each console's own build.
    # In the game's Rakefile:
    #
    #   require "vblank/testing/consoles_task"
    #
    #   VBlank::Testing::ConsolesTask.new do |t|
    #     t.consoles = %i[gba gbc]                       # the consoles the game is for
    #     t.test_files = FileList["test/**/test_*.rb"]   # the default
    #   end
    #
    # RakeTasks defines it too. Each `play` of a test is run on the model built as the console, and
    # the same presses then play that console's cartridge in its emulator, compared on every pass
    # (ConsolePlay). CONSOLE=gbc checks one console.
    #
    # The consoles are the ones the Rakefile names, and any other that a played game names. The run
    # ends with what it checked on each console, and what it did not and why.
    # It fails where a test fails, and where nothing was checked on a console.
    #
    # A console's run is rake's own test task (TestTask), so TEST= and TESTOPTS= are taken as for
    # any run, and its tests are spread over processes.
    class ConsolesTask < Rake::TaskLib
      # The console's run of the tests, with a heading that says it is one.
      class ConsoleTestTask < TestTask
        attr_accessor :checked_console

        private

        def print_heading(_run)
          rule = "=" * 92
          $stdout.puts "", rule, " #{Console.for(checked_console).title}: each `play` checked on its own build", rule
          $stdout.flush
        end
      end

      # The test files; the folders they require from; the folders one lowering or console owns,
      # as RakeTasks takes them; and the consoles the game is for.
      attr_accessor :test_files, :libs, :lowering_folders, :console_folders, :consoles

      def initialize
        super
        @test_files = Rake::FileList["test/**/test_*.rb"]
        @libs = %w[lib test]
        @lowering_folders = {}
        @console_folders = {}
        @consoles = nil
        yield self if block_given?
        @consoles = Console.refuse_unknown_consoles!(consoles, setting: "t.consoles")
        define_tasks
      end

      private

      def define_tasks
        Console::KITS.each_key { |console| define_console_run(console) }
        namespace :test do
          desc "Check the tests' plays on each console's own build (CONSOLE= for one console)"
          task(:consoles) { check_consoles }
        end
      end

      def define_console_run(console)
        ConsoleTestTask.new("test:consoles:#{console}") do |t|
          t.checked_console = console
          t.description = nil
          t.libs = libs
          t.spread_over_processes = true
          t.test_files = Lowering.files_for(:gba, console: console, files: test_files,
                                                  folders: lowering_folders, console_folders: console_folders)
        end
      end

      def check_consoles
        chosen = chosen_consoles
        reports = run_consoles(chosen.dup, add_games: !Lowering.named_console(ENV))
        unnamed = Lowering.named_console(ENV) ? [] : games_consoles(reports.values) - consoles
        print_counts(chosen | unnamed, reports, unnamed)
        refuse_unproved_run!(reports)
      end

      # The run of each console in +queue+, and, where +add_games+, of each other console that a
      # played game names. Gives each run's report by console.
      def run_consoles(queue, add_games:)
        reports = {}
        until queue.empty?
          console = queue.shift
          reports[console] = run_console(console)
          next unless add_games

          queue.concat(games_consoles([reports[console]]) - reports.keys - queue)
        end
        reports
      end

      def games_consoles(reports) = reports.compact.flat_map { |report| report["games_consoles"].map(&:to_sym) }.uniq

      # Fails where a test failed on a console, and where no test of a console's run was checked,
      # since that run proves nothing about the console.
      def refuse_unproved_run!(reports)
        failed = reports.reject { |_console, report| report&.fetch("passed") }.keys
        empty = reports.select { |_console, report| report && (report["checked"] + report["failed"]).zero? }.keys
        words = []
        words << "Failed on: #{failed.map { |console| Console.for(console).title }.join(', ')}." unless failed.empty?
        unless empty.empty?
          words << "Nothing was checked on the #{titles_in_words(empty)}, so this run proves nothing there. A " \
                   "test is checked when it has a `play`, and the game names the console."
        end
        abort words.join("\n") unless words.empty?
      end

      def chosen_consoles
        named = Lowering.named_console(ENV) or return consoles
        [named]
      end

      def titles_in_words(chosen) = chosen.map { |console| Console.for(console).title }.join(" and the ")

      # One console's run: its counts, and whether it passed; nil where it wrote no counts.
      def run_console(console)
        Dir.mktmpdir("vblank-consoles") do |folder|
          path = File.join(folder, "counts.json")
          passed = with_settings(Lowering::CHECKED_CONSOLE_SETTING => console.to_s,
                                 Lowering::CONSOLE_REPORT_SETTING => path,
                                 Lowering::CONSOLE_SETTING => nil) { invoke_run(console) }
          JSON.parse(File.read(path)).merge("passed" => passed) if File.file?(path)
        end
      end

      def invoke_run(console)
        Rake::Task["test:consoles:#{console}"].reenable
        Rake::Task["test:consoles:#{console}"].invoke
        true
      rescue RuntimeError # a test task whose tests failed reports it by raising
        false
      end

      def with_settings(settings)
        before = settings.keys.to_h { |name| [name, ENV.fetch(name, nil)] }
        settings.each { |name, value| ENV[name] = value }
        yield
      ensure
        before&.each { |name, value| ENV[name] = value }
      end

      def print_counts(chosen, reports, unnamed)
        $stdout.puts "", "Checked on each console"
        chosen.each { |console| print_console_counts(console, reports) }
        unnamed.each do |console|
          $stdout.puts "The game names the #{Console.for(console).title}, and t.consoles does not. To fix this, " \
                       "add :#{console} to t.consoles."
        end
        $stdout.flush
      end

      def print_console_counts(console, reports)
        kit = Console.for(console)
        title = kit.title
        report = reports[console] or return $stdout.puts("  #{title}: the run did not finish.")

        $stdout.puts "  #{title}: #{checked_words(report['checked'], kit)}, #{report['not_checked'].values.sum} " \
                     "not checked, #{report['failed']} failed."
        missing = kit.uncompared_in_checked_run
        $stdout.puts "    Not compared yet on the #{title}: #{missing}." if missing
        report["not_checked"].sort_by { |reason, count| [-count, reason] }.each do |reason, count|
          $stdout.puts format("  %5d  %s", count, reason.delete_prefix("Not checked on the #{title}: "))
        end
        report["pictures"].sort.each do |name, count|
          $stdout.puts format("  %5d  picture :%s not compared with an approved picture", count, name)
        end
        unshown = report["plays_without_picture"]
        $stdout.puts format("  %5d  picture not compared: add `wait frames: 1` to the play", unshown) if unshown.positive?
      end

      def tests_words(count) = count == 1 ? "1 test" : "#{count} tests"

      # How many tests passed their check, and on what, where the console's run does not compare
      # all a test can read.
      def checked_words(count, kit)
        words = "#{tests_words(count)} checked"
        compared = kit.compared_in_checked_run or return words
        "#{words} on #{count == 1 ? 'its' : 'their'} #{compared}"
      end
    end
  end
end
