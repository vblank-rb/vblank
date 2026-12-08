# frozen_string_literal: true

require "etc"
require "tempfile"

module VBlank
  module Cartridge
    # Builds for several consoles at once, one child process each, on a machine with more than one core.
    #
    # A game for two consoles is built twice, and the two builds share nothing: each reads the game from its
    # start. Run one after the other they take the sum of their times; run side by side, the longest. A child
    # process is used rather than a thread because the build holds state of its own that two builds in one
    # process would change under each other (see RubyCompiler.building_alone), and rather than a Ractor
    # because a game's block is a Proc that refers to the game file's own locals, which a Ractor cannot take.
    # The child starts as a copy of this process, with the game already loaded, so it needs nothing handed over.
    #
    # What a child says on standard output and standard error is kept and given back with its result, so the
    # caller can say it in the order of the consoles, as a build one after the other would.
    #
    # Setting VBLANK_PARALLEL to 0 turns this off, and a build then runs each console in this process.
    class ForkedBuilds
      # What one console's build gave: the +value+ its block returned, or the +error+ it raised, and the
      # text it wrote on +out+ and +err+.
      Result = Data.define(:console, :value, :error, :out, :err)

      # Is the setting that turns this off absent? Anything but 0, off and false leaves it on.
      def self.enabled? = !%w[0 off false].include?(ENV.fetch("VBLANK_PARALLEL", "1").downcase)

      # Can this machine run a child process from this one, at the same time as another?
      def self.available? = Process.respond_to?(:fork) && Etc.nprocessors > 1

      # Runs the block once for each of +consoles+, each in a child process of its own, and gives the Results in
      # the order of +consoles+. The block's value must be one Marshal can dump. An error the block raises is
      # given back as the Result's +error+, as it was raised where Marshal can dump it, else as a RuntimeError
      # with its message.
      def self.run(consoles, &block) = new(consoles, block).run

      def initialize(consoles, block)
        @consoles = consoles
        @block = block
      end

      def run
        $stdout.flush
        $stderr.flush
        children = @consoles.map { |console| start(console) }
        children.map { |child| finish(child) }
      end

      private

      Child = Data.define(:console, :pid, :out, :err, :result)

      def start(console)
        files = Array.new(3) { Tempfile.new("vblank-build") }
        pid = Process.fork do
          $stdout.reopen(files[0].path, "w")
          $stderr.reopen(files[1].path, "w")
          $stdout.sync = $stderr.sync = true
          File.binwrite(files[2].path, Marshal.dump(answer(console)))
          # Skips the at-exit work of the parent, which this copy does not own.
          Process.exit!(0)
        end
        Child.new(console: console, pid: pid, out: files[0], err: files[1], result: files[2])
      end

      # [value, error] for the block run for +console+: one of them nil.
      def answer(console)
        [@block.call(console), nil]
      rescue Exception => e # rubocop:disable Lint/RescueException -- every way a build ends is the parent's to report
        [nil, portable(e)]
      end

      # +error+ as a copy Marshal can carry to the parent.
      def portable(error)
        Marshal.dump(error)
        error
      rescue StandardError, TypeError
        RuntimeError.new("#{error.class}: #{error.message}")
      end

      def finish(child)
        Process.wait(child.pid)
        value, error = Marshal.load(File.binread(child.result.path)) if File.size?(child.result.path)
        error ||= RuntimeError.new("The build for #{child.console} stopped without an answer.") if value.nil? && !File.size?(child.result.path)
        Result.new(console: child.console, value: value, error: error, out: File.read(child.out.path), err: File.read(child.err.path))
      ensure
        [child.out, child.err, child.result].each(&:close!)
      end
    end
  end
end
