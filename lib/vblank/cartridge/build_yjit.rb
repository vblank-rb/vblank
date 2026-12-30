# frozen_string_literal: true

module VBlank
  module Cartridge
    # YJIT, Ruby's compiler of hot methods to machine code, for a process that builds a game.
    #
    # `vblank build` turns it on, and so do the process that builds a game for `vblank run` and a
    # game file run by itself (Game#write_if_main). A script that calls `build_rom` calls
    # VBlank::Cartridge::BuildYJIT.enable before it. That does nothing where YJIT is on already, as
    # it is where the shell sets RUBY_YJIT_ENABLE=1: start such a script with `ruby --disable-yjit`.
    module BuildYJIT
      # How often a method is called before YJIT compiles it. Ruby's own number is 30, for a program
      # that runs for hours. A build runs for seconds, and compiling a method takes as long as
      # thousands of calls of it save. A large game builds in much the same time with any number
      # from a few thousand up to this one, and slower above it. This one is the highest of those,
      # as a small game loses by a lower one: it compiles methods it is almost done with. How it was
      # measured is in `docs/plain-ruby-compiler/watching-setup.md`.
      CALL_THRESHOLD = 30_000

      # Turns YJIT on for the rest of the process, for building. Does nothing where it is on already
      # or is to stay off (.can_enable?).
      def self.enable
        RubyVM::YJIT.enable(call_threshold: CALL_THRESHOLD) if can_enable?
      end

      # The words that give a Ruby started for building the same number, for its command line. None
      # where this Ruby has no YJIT, which stops at a word it does not know. They turn YJIT on as
      # well.
      def self.command_line_switches = defined?(RubyVM::YJIT) ? ["--yjit-call-threshold=#{CALL_THRESHOLD}"] : []

      # The words that start a Ruby with YJIT off whatever its environment asks for, so .enable in
      # it gives YJIT the number of a build. None where this Ruby has no YJIT.
      def self.off_at_start_switches = defined?(RubyVM::YJIT) ? ["--disable-yjit"] : []

      # Starts the `vblank` command again in this process's place, with +arguments+ and YJIT off,
      # where YJIT is on at Ruby's own number. A shell that sets RUBY_YJIT_ENABLE=1 starts every
      # Ruby so, a small game then takes twice as long to build, and the number cannot change once
      # YJIT is on. The command started again turns YJIT on itself.
      #
      # A number the person gave in RUBYOPT is theirs, and stays. Windows cannot put one process in
      # another's place, so there the command goes on as it was started.
      #
      # Switches given to Ruby itself are lost, as in `ruby -r ./extra.rb bin/vblank build`: Ruby
      # does not tell a program which it was started with. Those in RUBYOPT are kept.
      def self.restart_command(arguments)
        return unless defined?(RubyVM::YJIT) && RubyVM::YJIT.enabled? && !Gem.win_platform?
        return if ENV["RUBYOPT"].to_s.include?("--yjit-call-threshold")

        exec(RbConfig.ruby, *off_at_start_switches, $PROGRAM_NAME, *arguments)
      end

      # RUBYOPT with YJIT turned off in it, alone or in a list: `--disable-yjit`,
      # `--disable=gems,jit`.
      OFF_IN_RUBYOPT = /(?:\A|\s)--disable[-=\s](?:[\w-]+,)*(?:yjit|jit|all)(?=[,\s]|\z)/

      # Can YJIT be turned on here, and is it off now? It is left alone where Ruby has none, where
      # ZJIT, Ruby's other compiler, is on, where the person asked for none, to measure without it
      # (RUBY_YJIT_ENABLE is "0", or RUBYOPT turns it off), and in a Ractor other than the main one:
      # a suite playing its tests in Ractors keeps YJIT off on purpose, as several Ractors at once
      # make it many times slower (Testing::TestTask#yjit?).
      def self.can_enable?
        return false unless defined?(RubyVM::YJIT) && !RubyVM::YJIT.enabled?
        return false if defined?(RubyVM::ZJIT) && RubyVM::ZJIT.enabled?

        Ractor.main? && ENV["RUBY_YJIT_ENABLE"] != "0" && !OFF_IN_RUBYOPT.match?(ENV["RUBYOPT"].to_s)
      end
    end
  end
end
