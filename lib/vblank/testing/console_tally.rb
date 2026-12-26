# frozen_string_literal: true

require "json"

module VBlank
  module Testing
    # What one console's run of `rake test:consoles` checked, written at the end of the run for the
    # task to add up (ConsolesTask): the tests whose plays its cartridge agreed with, the tests not
    # checked and why, the pictures not compared with an approved one, and the plays whose picture
    # was not compared at all.
    class ConsoleTally < Minitest::AbstractReporter
      # Prepended into Minitest::Test. A test that passed with no play checked on the console was
      # not checked there, so it is skipped as NotCheckedOnConsole, which can never pass.
      module SkipsUncheckedTests
        def run(...)
          result = super
          ConsoleTally.mark(self, result)
          result
        end
      end

      def self.mark(test, result)
        plays = test.respond_to?(:console_plays_checked) ? test.console_plays_checked : 0
        pictures = test.respond_to?(:console_pictures_not_compared) ? test.console_pictures_not_compared : []
        result.metadata[:console_pictures_not_compared] = pictures unless pictures.empty?
        unshown = test.respond_to?(:console_plays_without_picture) ? test.console_plays_without_picture : 0
        result.metadata[:console_plays_without_picture] = unshown unless unshown.zero?
        consoles = test.respond_to?(:console_games_consoles) ? test.console_games_consoles : []
        result.metadata[:console_games_consoles] = consoles unless consoles.empty?
        return unless result.passed? && plays.zero?

        skip = NotCheckedOnConsole.exception("this test has no `play`.")
        file, line = test.method(test.name).source_location
        skip.set_backtrace(["#{file}:#{line}"])
        result.failures << skip
      end

      # Loads what plays +console+'s cartridge before a test does, and stops the run with one
      # message where it is missing: a console that cannot be checked fails.
      def self.load_console!(console)
        Diagnostics::Emulator.available? # what every suite loads, ahead of a test's Ractor
        load_emulator(console)
        CartridgeCheckedPlayer.for(console) if Console.for(console).is_a?(Console::CheckedKit)
      rescue LoadError, StandardError => e
        raise unless emulator_unusable?(e)

        abort "The tests cannot be checked on the #{Console.described(console).title}. #{e.message}"
      end

      # Whether +error+ is an emulator that is not there (Diagnostics::Emulator::Missing, or a core
      # that is not built), or one built from other source than the checkout holds, which each
      # emulator gem raises as an OutOfDate of its own.
      def self.emulator_unusable?(error) = error.is_a?(LoadError) || error.class.name.to_s.end_with?("::OutOfDate")
      private_class_method :emulator_unusable?

      # The emulator +console+'s cartridge is played in: its code, and for the four that are played
      # through a core built from source, that core too.
      def self.load_emulator(console)
        case console
        when :gbc then Diagnostics::Emulator.load!
        when :snes then Diagnostics::Emulator.load_snes! && RubySNESEmulator::CoreLibrary.path
        when :genesis then Diagnostics::Emulator.load_genesis! && RubyGenesisEmulator::CoreLibrary.path
        when :ps1 then Diagnostics::Emulator.load_ps1! && RubyPS1Emulator::CoreLibrary.path
        when :dos then Diagnostics::Emulator.load_dos! && RubyDOSEmulator::CoreLibrary.path
        end
      end
      private_class_method :load_emulator

      def initialize(path)
        super()
        @path = path
        @checked = 0
        @failed = 0
        @not_checked = Hash.new(0)
        @pictures = Hash.new(0)
        @plays_without_picture = 0
        @games_consoles = [] # every console a game that was played names
      end

      def record(result)
        if result.skipped? then @not_checked[result.failure.message] += 1
        elsif result.passed? then @checked += 1
        else @failed += 1
        end
        return unless result.metadata?

        result.metadata.fetch(:console_pictures_not_compared, []).each { |name| @pictures[name.to_s] += 1 }
        @plays_without_picture += result.metadata.fetch(:console_plays_without_picture, 0)
        @games_consoles |= result.metadata.fetch(:console_games_consoles, [])
      end

      def report
        File.write(@path, JSON.generate(checked: @checked, failed: @failed, not_checked: @not_checked,
                                        pictures: @pictures, games_consoles: @games_consoles,
                                        plays_without_picture: @plays_without_picture))
      end
    end
  end
end

Minitest::Test.prepend(VBlank::Testing::ConsoleTally::SkipsUncheckedTests)
if ENV[VBlank::Testing::Lowering::CONSOLE_REPORT_SETTING]
  module Minitest
    def self.plugin_console_tally_init(_options)
      reporter << VBlank::Testing::ConsoleTally.new(ENV.fetch(VBlank::Testing::Lowering::CONSOLE_REPORT_SETTING))
    end
  end
  Minitest.extensions << "console_tally"
end
VBlank::Testing::ConsoleTally.load_console!(ENV.fetch(VBlank::Testing::Lowering::CHECKED_CONSOLE_SETTING).to_sym)
